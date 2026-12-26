#Requires AutoHotkey v2.0
#NoTrayIcon
#SingleInstance Off

; One-shot Explorer verb bridge. The persistent Unified Assist instance owns
; Shelf, Clipboard Queue, diagnostics and all file-operation implementations.
if A_Args.Length != 2
    ExitApp(2)

action := A_Args[1]
path := A_Args[2]
if !FileExist(path) && !(RegExMatch(action, "^link-(inspect|open|copy|repair)$") && DllCall("Kernel32\GetFileAttributesW", "wstr", path, "uint") != 0xFFFFFFFF)
    ExitApp(2)
if !((action = "shelf") || (action = "queue-copy") || (action = "queue-move")
    || (action = "simplify") || (action = "unpack") || (action = "tree")
    || (action = "paste-queue") || (action = "paste-as-file") || (action = "git-sync")
    || (action = "create-move") || (action = "move-existing")
    || (action = "link-pick") || (action = "link-paste") || (action = "link-inspect") || RegExMatch(action, "^link-(open|copy|repair|hardnames)$") || (action = "advanced-transfer")
    || RegExMatch(action, "^(copy-file-info|folder-templates|compare-folders|advanced-file-selection|file-properties|folder-sizes|empty-folders|duplicate-files|file-checksum|copy-file-content|split-file|join-file)$")
    || RegExMatch(action, "^triage_ai(?:_preset_(?:[0-9a-f]{4}){1,50})?$")
    || (action = "copy-names") || RegExMatch(action, "^rename-(all|clean|simplify|translate|replace|csv)$"))
    ExitApp(2)

mainScript := A_ScriptDir "\Unified-Assist-v2.ahk"
if !FileExist(mainScript) {
    MsgBox("Unified-Assist-v2.ahk is missing. Reinstall the Explorer commands after moving the script.",
        "Unified Assist Explorer menu", 48)
    ExitApp(2)
}

DetectHiddenWindows(true)
target := mainScript " ahk_class AutoHotkey"
hwnd := WinExist(target)
if !hwnd {
    try Run(Chr(34) A_AhkPath Chr(34) " " Chr(34) mainScript Chr(34))
    catch as err {
        MsgBox("Could not start Unified Assist: " err.Message, "Explorer menu", 48)
        ExitApp(1)
    }
    hwnd := WinWait(target, , 8)
    if !hwnd {
        MsgBox("Unified Assist did not start. Please launch it manually and try again.",
            "Explorer menu", 48)
        ExitApp(1)
    }
}

payload := action Chr(10) path
data := Buffer((StrLen(payload) + 1) * 2, 0)
StrPut(payload, data, "UTF-16")
copy := Buffer(3 * A_PtrSize, 0)
NumPut("UPtr", 0x55414543, copy, 0)
NumPut("UInt", data.Size, copy, A_PtrSize)
NumPut("Ptr", data.Ptr, copy, 2 * A_PtrSize)

; The main instance might have opened its hidden window before its
; OnMessage handler was registered. Retry briefly without re-running actions.
Loop 20 {
    try {
        response := SendMessage(0x004A, A_ScriptHwnd, copy.Ptr, , "ahk_id " hwnd, , , , 1000)
        if response = 1
            ExitApp(0)
    }
    Sleep(250)
}
MsgBox("Unified Assist did not accept the Explorer command. Check that it is running.",
    "Explorer menu", 48)
ExitApp(1)
