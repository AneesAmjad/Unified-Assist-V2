#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include %A_ScriptDir%\processRecovery.ahk
#Include %A_ScriptDir%\processPauseNative.ahk

; Separate process: survives normal reload and abnormal parent termination.
; No persistent process IDs, arbitrary commands, child-tree operations or elevation.
UA_Pause_WorkerMain(args) {
    if args.Length != 10 || !RegExMatch(args[1], "i)\\UA-ProcessPause-[0-9a-f]{32}$")
        return 2
    dir := args[1], mode := args[2]
    parent := 0, target := 0, mutex := 0, applied := false, restored := false
    original := Map("priority", Integer(args[8]), "control", Integer(args[9]), "state", Integer(args[10]))
    try {
        if mode != "suspend" && mode != "efficiency"
            throw Error("Unknown watchdog mode.")
        parent := DllCall("OpenProcess", "UInt", 0x101000, "Int", false, "UInt", Integer(args[3]), "Ptr")
        if !parent || UA_Pause_Created(parent) != Integer(args[4]) || !UA_Pause_Alive(parent)
            throw Error("Original Unified Assist process is gone.")
        target := UA_App_OpenWindowProcess(Integer(args[7]), Integer(args[5]), "", false, false,
            mode = "efficiency" ? 0x200 : 0)
        if UA_Pause_Created(target["handle"]) != Integer(args[6])
            throw Error("Original application identity changed.")
        UA_Pause_Validate(target)
        mutex := UA_Pause_Claim(target)
        if FileExist(dir "\resume") || !UA_Pause_Alive(parent)
            throw Error("Pause cancelled before applying.")
        if !UA_Pause_Responsive(target["hwnd"], target["pid"])
            throw Error("Application is not responding.")
        if mode = "suspend" {
            if !UA_Pause_SuspendAllowed(target["path"])
                throw Error("Full suspension is not approved for this application.")
            UA_App_PsSuspendPath()
        } else {
            current := UA_Pause_EffSnapshot(target["handle"])
            for field in ["priority", "control", "state"]
                if current[field] != original[field]
                    throw Error("Application settings changed before applying Efficiency mode.")
        }
        UA_Pause_StatusWrite(dir, "Applying")
        ; Set before the operation to recover from a partially successful call.
        applied := true
        if mode = "suspend"
            UA_Pause_Tool(target, false)
        else
            UA_Pause_EffApply(target["handle"], original)
        UA_Pause_StatusWrite(dir, mode = "suspend" ? "Suspended" : "Efficiency mode")
        started := A_NowUTC
        lease := mode = "suspend" ? 300 : 1800
        while UA_Pause_Alive(parent) && UA_Pause_Alive(target["handle"])
            && !FileExist(dir "\resume") && DateDiff(A_NowUTC, started, "Seconds") < lease
            Sleep(250)
    } catch as workerError {
        if !applied {
            try UA_Pause_StatusWrite(dir, "Not applied", workerError.Message)
            return 10
        }
        ; A failed or partial application still goes through recovery below.
    } finally {
        if applied && IsObject(target) {
            try {
                if UA_Pause_Alive(target["handle"]) {
                    ; Status reporting must never prevent the actual restore.
                    try UA_Pause_StatusWrite(dir, "Restoring")
                    if mode = "suspend"
                        UA_Pause_Tool(target, true)
                    else
                        UA_Pause_EffRestore(target["handle"], original)
                    restored := true
                    try UA_Pause_StatusWrite(dir, "Restored")
                } else {
                    restored := true
                    try UA_Pause_StatusWrite(dir, "Exited")
                }
            } catch as restoreError {
                try UA_Pause_StatusWrite(dir, "Recovery required", restoreError.Message)
                if !parent || !UA_Pause_Alive(parent)
                    MsgBox("Unified Assist could not restore " target["exe"] ". Use Resource Monitor to resume it if suspended, or Task Manager to restore its priority. " restoreError.Message,
                        "Application recovery required", "Icon!")
            }
        }
        if mutex {
            DllCall("ReleaseMutex", "Ptr", mutex)
            DllCall("CloseHandle", "Ptr", mutex)
        }
        if IsObject(target)
            UA_App_CloseProcessTarget(target)
        if parent
            DllCall("CloseHandle", "Ptr", parent)
    }
    return restored ? 0 : 20
}

ExitApp(UA_Pause_WorkerMain(A_Args))
