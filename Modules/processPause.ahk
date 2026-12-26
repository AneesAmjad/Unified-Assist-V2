; Shared process pause controller. Only the watchdog changes a process during
; normal operation. The manager retains handles for identity and emergency recovery.
class UA_Pause {
    static Entries := Map()
}

UA_Pause_Read(entry) {
    try {
        contents := FileRead(entry["dir"] "\state.txt", "UTF-8")
        return StrSplit(contents, "`n", "`r", 2)
    }
    return ["Unknown", ""]
}

; The exact worker's exit code takes precedence over potentially stale status.
UA_Pause_FinalState(entry) {
    if entry.Get("manualRestored", false)
        return "Restored"
    worker := entry["worker"]
    if UA_Pause_Alive(worker)
        return ""
    code := 0
    if DllCall("GetExitCodeProcess", "Ptr", worker, "UInt*", &code, "Int") {
        if code = 0
            return "Restored"
        if code = 10
            return "Not applied"
    }
    return "Recovery required"
}

UA_Pause_Status(pid) {
    entry := UA_Pause.Entries.Get(pid, 0)
    return IsObject(entry) && UA_Pause_Alive(entry["target"]["handle"]) ? entry["status"] : "Not managed"
}

UA_Pause_Start(win, mode) {
    if UA_Pause.Entries.Has(win["Pid"])
        throw Error("This application already has a managed pause or recovery session.")
    if A_IsCompiled
        throw Error("The independent pause watchdog requires the AutoHotkey script installation.")
    if mode != "suspend" && mode != "efficiency"
        throw Error("Unknown pause mode.")
    target := UA_App_OpenWindowProcess(win["Hwnd"], win["Pid"], win["Exe"], false, false,
        mode = "efficiency" ? 0x200 : 0)
    dir := "", workerHandle := 0, transferred := false
    try {
        UA_Pause_Validate(target)
        if UA_Pause_HasWatchdog(target)
            throw Error("Another watchdog is restoring or managing this process. Try again after it finishes.")
        if !UA_Pause_Responsive(target["hwnd"], target["pid"])
            throw Error("The application is not responsive. No pause was attempted.")
        original := Map("priority", 0, "control", 0, "state", 0), needsApproval := false
        if mode = "suspend" {
            if !UA_Pause_SuspendEligible(target["path"])
                throw Error("Full suspension is restricted for this application. Try Efficiency mode.")
            UA_App_PsSuspendPath()
            needsApproval := !UA_Pause_SuspendAllowed(target["path"])
        } else
            original := UA_Pause_EffSnapshot(target["handle"])
        if needsApproval {
            message := "Approve and suspend this executable?`n`n" target["path"]
                . "`n`nOnly approve simple desktop apps with saved work. Suspension can interrupt shared resources or background operations."
                . "`nApproval is saved to the allowlist. Automatic resume is attempted after 5 minutes."
        } else
            message := (mode = "suspend" ? "Temporarily suspend " : "Enable Efficiency mode for ") target["exe"]
                . "? Save your work first.`n" (mode = "suspend" ? "Automatically attempts resume after 5 minutes." : "Automatically attempts restore after 30 minutes.")
        if MsgBox(message, "Program Manager", "YesNo Icon! Default2") != "Yes"
            return false
        if !UA_ModuleEnabled("Running Programs")
            throw Error("Program Manager was disabled.")
        UA_Pause_Validate(target)
        if needsApproval
            UA_Pause_ApproveSuspend(target["path"])
        dir := UA_Pause_WorkDir()
        UA_Pause_StatusWrite(dir, "Starting")
        parentPid := DllCall("GetCurrentProcessId", "UInt")
        parentCreated := UA_Pause_Created(DllCall("GetCurrentProcess", "Ptr"))
        targetCreated := UA_Pause_Created(target["handle"])
        workerPath := A_ScriptDir "\Modules\ProcessPauseWorker.ahk"
        if !FileExist(workerPath)
            throw Error("The independent pause watchdog is missing.")
        command := '"' A_AhkPath '" /ErrorStdOut "' workerPath '" "' dir '" ' mode " "
            . parentPid " " parentCreated " " target["pid"] " " targetCreated " " target["hwnd"] " "
            . original["priority"] " " original["control"] " " original["state"]
        workerHandle := UA_Pause_LaunchProcess(A_AhkPath, command)
        UA_Pause.Entries[target["pid"]] := Map("target", target, "dir", dir, "mode", mode,
            "original", original, "worker", workerHandle, "status", "Starting", "window", win)
        transferred := true
        SetTimer(UA_Pause_Poll, 500)
        return true
    } finally {
        if !transferred {
            UA_App_CloseProcessTarget(target)
            if workerHandle {
                try FileAppend("resume", dir "\resume", "UTF-8-RAW")
                DllCall("CloseHandle", "Ptr", workerHandle)
            } else if dir != ""
                try DirDelete(dir, true)
        }
    }
}

UA_Pause_Request(pid) {
    entry := UA_Pause.Entries.Get(pid, 0)
    if !IsObject(entry)
        return false
    if !UA_Pause_Alive(entry["target"]["handle"])
        return true
    if entry["worker"] && UA_Pause_Alive(entry["worker"]) {
        if !FileExist(entry["dir"] "\resume")
            FileAppend("resume", entry["dir"] "\resume", "UTF-8-RAW")
        entry["status"] := "Restoring"
        return true
    }
    ; A worker that has already restored must not be resumed a second time.
    state := UA_Pause_FinalState(entry)
    if state = "Restored" || state = "Not applied" {
        UA_Pause_Poll()
        return state = "Restored"
    }
    if UA_Pause_HasWatchdog(entry["target"])
        throw Error("A watchdog still owns this process. Do not resume it externally.")
    ; Unexpected watchdog death or explicit recovery failure. Never target a
    ; fresh PID: the original process object is still held open.
    if entry.Get("recovering", false)
        return false
    entry["recovering"] := true
    try {
        if entry["mode"] = "efficiency"
            UA_Pause_EffRestore(entry["target"]["handle"], entry["original"])
        else {
            if MsgBox("The watchdog is unavailable. Attempt emergency resume of the original process?",
                "Program Manager", "YesNo Icon! Default2") != "Yes"
                return false
            if UA_Pause_Alive(entry["target"]["handle"]) && UA_Pause_Responsive(entry["target"]["hwnd"], pid)
                throw Error("The window responds already. Do not issue an additional resume command. Check Resource Monitor.")
            UA_Pause_Tool(entry["target"], true)
        }
        entry["manualRestored"] := true
        try UA_Pause_StatusWrite(entry["dir"], "Restored")
        return true
    } finally {
        entry["recovering"] := false
        UA_Pause_Poll()
    }
}

UA_Pause_Poll(*) {
    changed := false, finished := []
    for appPid, entry in UA_Pause.Entries {
        if entry.Get("recovering", false)
            continue
        readState := UA_Pause_Read(entry), status := readState[1]
        alive := UA_Pause_Alive(entry["target"]["handle"])
        workerAlive := entry["worker"] && UA_Pause_Alive(entry["worker"])
        if !workerAlive
            status := UA_Pause_FinalState(entry)
        if !workerAlive && (!alive || status = "Restored" || status = "Not applied" || status = "Exited") {
            if alive && status = "Restored" && !UA_Pause_Responsive(entry["target"]["hwnd"], appPid)
                UA_App_RecoveryNotice("Restore completed; application responsiveness could not be confirmed.")
            else if status = "Not applied"
                UA_App_RecoveryNotice(readState.Length > 1 && readState[2] != "" ? readState[2] : "Pause was not applied.")
            finished.Push(appPid), changed := true
            continue
        }
        if !workerAlive
            status := "Recovery required"
        else if FileExist(entry["dir"] "\resume") && status != "Recovery required" && status != "Restored"
            status := "Restoring"
        if entry["status"] != status {
            entry["status"] := status, changed := true
            if status = "Recovery required"
                UA_App_RecoveryNotice("Recovery required for " entry["target"]["exe"] ". Use Resume.")
        }
    }
    for appPid in finished {
        entry := UA_Pause.Entries[appPid]
        stillRunning := entry["worker"] && UA_Pause_Alive(entry["worker"])
        if entry["worker"]
            DllCall("CloseHandle", "Ptr", entry["worker"])
        UA_App_CloseProcessTarget(entry["target"])
        ; The worker may still be exiting; never delete its active directory.
        if !stillRunning
            try DirDelete(entry["dir"], true)
        UA_Pause.Entries.Delete(appPid)
    }
    if !UA_Pause.Entries.Count
        SetTimer(UA_Pause_Poll, 0)
    if changed && UA_RP_IsLive()
        UA_RP_RefreshList("Full")
}

UA_Pause_ResumeAll(*) {
    token := UA_Diag_ExclusiveAcquire("process-recovery")
    if !IsObject(token)
        return false
    try {
        for appPid, entry in UA_Pause.Entries.Clone() {
            try UA_Pause_Request(appPid)
            catch as pauseError
                UA_App_RecoveryNotice(pauseError.Message)
        }
        if UA_RP_IsLive()
            UA_RP_RefreshList("Full")
        return true
    } finally
        UA_Diag_ExclusiveRelease("process-recovery", token)
}

UA_Pause_SignalAll(*) {
    ; No dialogs or blocking on exit/power transitions. Watchdogs also monitor
    ; the parent process handle independently, including abnormal termination.
    for appPid, entry in UA_Pause.Entries {
        try {
            if !FileExist(entry["dir"] "\resume")
                FileAppend("resume", entry["dir"] "\resume", "UTF-8-RAW")
        }
    }
    return 0
}

UA_Pause_OnPower(wParam, *) {
    if wParam = 4 || wParam = 7 || wParam = 18
        UA_Pause_SignalAll()
}

UA_Pause_Active(hwnd := 0) {
    if !UA_ModuleEnabled("Running Programs")
        return false
    token := UA_Diag_ExclusiveAcquire("process-recovery")
    if !IsObject(token)
        return false
    if !hwnd
        hwnd := WinExist("A")
    try {
        return UA_Pause_Start(Map("Hwnd", hwnd, "Pid", UA_App_WindowPid(hwnd),
            "Exe", WinGetProcessName("ahk_id " hwnd), "Title", WinGetTitle("ahk_id " hwnd)), "suspend")
    } catch as pauseError {
        UA_App_RecoveryNotice(pauseError.Message)
        return false
    } finally
        UA_Diag_ExclusiveRelease("process-recovery", token)
}
