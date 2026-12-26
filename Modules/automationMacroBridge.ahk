#Requires AutoHotkey v2.0
#NoTrayIcon
#SingleInstance Off
; Native Task Scheduler invokes this bridge. It only requests approval from
; the existing master and waits for its terminal result. No UI injection here.
if !(A_Args.Length = 1 || A_Args.Length = 3) || !RegExMatch(A_Args[1], "^UnifiedAssist\.Automation\.\d{14}\.\d{6}$")
    ExitApp(2)
global MB_Step := 0, MB_Parent := 0
if A_Args.Length = 3 {
    if !RegExMatch(A_Args[2], "^(?:[1-9]|[12]\d|3[012])$") || !RegExMatch(A_Args[3], "^\d+$")
        ExitApp(2)
    MB_Step := Integer(A_Args[2])
    MB_Parent := DllCall("OpenProcess", "UInt", 0x100000, "Int", false, "UInt", Integer(A_Args[3]), "Ptr")
    if !MB_Parent
        ExitApp(3)
}
taskDir := EnvGet("LOCALAPPDATA") "\UnifiedAssist\Automation\Tasks\" A_Args[1]
if !FileExist(taskDir "\task.json")
    ExitApp(2)
runId := A_Now "-" Random(100000,999999)
requestDir := taskDir "\Requests\" runId
if DirExist(requestDir)
    ExitApp(3)
DirCreate(requestDir)
global MB_Dir := requestDir, MB_TaskDir := taskDir, MB_RunId := runId, MB_Started := FormatTime(, "yyyy-MM-dd HH:mm:ss")
OnExit(MB_Cleanup)
FileAppend(String(DllCall("GetCurrentProcessId", "UInt")), requestDir "\pid.txt", "UTF-8")
SplitPath(A_ScriptDir,, &masterDir)
masterScript := masterDir "\Unified-Assist-v2.ahk"
DetectHiddenWindows(true)
hwnd := WinExist(masterScript " ahk_class AutoHotkey")
if !hwnd
    MB_Finish(3)
payload := A_Args[1] "|" runId (MB_Step ? "|" MB_Step : "")
data := Buffer((StrLen(payload) + 1) * 2, 0)
StrPut(payload, data, "UTF-16")
copy := Buffer(3 * A_PtrSize, 0)
NumPut("UPtr", 0x55414155, copy, 0)
NumPut("UInt", data.Size, copy, A_PtrSize)
NumPut("Ptr", data.Ptr, copy, 2 * A_PtrSize)
try response := SendMessage(0x004A, A_ScriptHwnd, copy.Ptr,, "ahk_id " hwnd,,,, 2000)
catch
    MB_Finish(3)
if response != 1
    MB_Finish(3)
deadline := A_TickCount + (MB_Step ? 3600000 : 680000)
while A_TickCount < deadline {
    if FileExist(requestDir "\result.txt") {
        try {
            value := Trim(FileRead(requestDir "\result.txt", "UTF-8"))
            if RegExMatch(value, "^[0134]$")
                MB_Finish(Integer(value))
        }
    }
    if !WinExist("ahk_id " hwnd) || (MB_Parent && DllCall("WaitForSingleObject", "Ptr", MB_Parent, "UInt", 0, "UInt") != 0x102)
        MB_Finish(1)
    Sleep(250)
}
MB_Finish(1)

MB_Finish(code) {
    global MB_TaskDir, MB_RunId, MB_Started, MB_Step
    ; The command workflow owns history for its module steps.
    if MB_Step
        ExitApp(code)
    status := code = 0 ? "Completed" : code = 4 ? "Declined / expired" : code = 3 ? "Unavailable / busy" : "Failed / interrupted"
    try {
        history := MB_TaskDir "\History"
        if !DirExist(history)
            DirCreate(history)
        ; Same bounded, content-free history contract as the command worker.
        dq := Chr(34)
        entry := "{" dq "started" dq ":" dq MB_Started dq "," dq "status" dq ":" dq status dq
            . "," dq "step" dq ":1," dq "exitCode" dq ":" code "}"
        path := history "\" A_Now "-" MB_RunId ".json"
        FileAppend(entry, path ".tmp", "UTF-8")
        FileMove(path ".tmp", path, true)
        names := ""
        Loop Files, history "\*.json", "F"
            names .= A_LoopFileName Chr(10)
        for idx, name in StrSplit(Trim(Sort(names, "R"), Chr(10)), Chr(10))
            if idx > 50
                try FileDelete(history "\" name)
    }
    ExitApp(code)
}

MB_Cleanup(*) {
    global MB_Dir, MB_Parent
    if MB_Parent
        DllCall("CloseHandle", "Ptr", MB_Parent)
    if DirExist(MB_Dir)
        try DirDelete(MB_Dir, true)
    return 0
}
