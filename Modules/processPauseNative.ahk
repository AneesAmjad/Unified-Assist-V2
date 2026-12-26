UA_Pause_Created(handle) {
    created := 0, exited := 0, kernel := 0, user := 0
    if !DllCall("kernel32\GetProcessTimes", "Ptr", handle, "Int64*", &created, "Int64*", &exited,
        "Int64*", &kernel, "Int64*", &user, "Int")
        throw OSError()
    return created
}

UA_Pause_Alive(handle) => DllCall("kernel32\WaitForSingleObject", "Ptr", handle, "UInt", 0, "UInt") = 258

UA_Pause_Validate(target) {
    UA_App_ValidateProcess(target)
    ownSession := 0, appSession := 0
    if !DllCall("kernel32\ProcessIdToSessionId", "UInt", DllCall("GetCurrentProcessId", "UInt"), "UInt*", &ownSession)
        || !DllCall("kernel32\ProcessIdToSessionId", "UInt", target["pid"], "UInt*", &appSession)
        || !ownSession || ownSession != appSession
        throw Error("Only interactive applications in the current session are supported.")
    if !UA_Pause_PathEligible(target["path"], target["exe"])
        throw Error("This is a protected system or helper application.")
    UA_Pause_ValidateOwner(target["handle"])
    return true
}

; An elevated manager may control ordinary applications belonging to its own
; account. Never use that elevation to pause another user's or elevated target.
UA_Pause_TokenIdentity(processHandle) {
    token := 0
    if !DllCall("advapi32\OpenProcessToken", "Ptr", processHandle, "UInt", 0x8, "Ptr*", &token, "Int")
        throw Error("Could not verify the process account. No pause attempted.")
    try {
        bytes := 0
        DllCall("advapi32\GetTokenInformation", "Ptr", token, "Int", 1, "Ptr", 0, "UInt", 0, "UInt*", &bytes, "Int")
        if bytes < A_PtrSize || bytes > 65536
            throw Error("Could not read the process account.")
        account := Buffer(bytes, 0)
        if !DllCall("advapi32\GetTokenInformation", "Ptr", token, "Int", 1, "Ptr", account.Ptr, "UInt", account.Size, "UInt*", &bytes, "Int")
            throw Error("Could not read the process account.")
        elevated := 0, bytes := 0
        if !DllCall("advapi32\GetTokenInformation", "Ptr", token, "Int", 20, "UInt*", &elevated, "UInt", 4, "UInt*", &bytes, "Int")
            throw Error("Could not verify the process elevation.")
        return Map("account", account, "elevated", !!elevated)
    } finally
        DllCall("CloseHandle", "Ptr", token)
}

UA_Pause_SameAccount(first, second) {
    return !!DllCall("advapi32\EqualSid", "Ptr", NumGet(first["account"], 0, "Ptr"),
        "Ptr", NumGet(second["account"], 0, "Ptr"), "Int")
}

UA_Pause_ValidateOwner(processHandle) {
    manager := UA_Pause_TokenIdentity(DllCall("GetCurrentProcess", "Ptr"))
    appToken := UA_Pause_TokenIdentity(processHandle)
    if !UA_Pause_SameAccount(manager, appToken)
        throw Error("Only applications belonging to your Windows account can be paused.")
    if appToken["elevated"]
        throw Error("Elevated target processes are not eligible for managed pausing.")
    return true
}

UA_Pause_PathEligible(appPath, appExe) {
    if StrLower(appPath) = StrLower(A_WinDir "\System32\notepad.exe")
        return true
    if InStr(StrLower(appPath), StrLower(A_WinDir "\"))
        || RegExMatch(appPath, "i)\\(?:system32|syswow64)\\")
        return false
    return !RegExMatch(appExe, "i)^(autohotkey.*|powershell|pwsh|cmd|wt|windowsterminal|msmpeng|nissrv|nvcontainer|nvidia.*|amd.*|atiesrxx|atieclxx|igfx.*|audiodg|spoolsv|dllhost|rundll32|taskhostw|wudfhost|msiexec|pssuspend.*)\.exe$")
}

; Compatibility policy and user approval are separate. An unapproved ordinary
; app can be selected and approved directly; a protected app cannot.
UA_Pause_SuspendEligible(appPath) {
    SplitPath(appPath, &appExe)
    if !UA_Pause_PathEligible(appPath, appExe)
        return false
    if InStr(StrLower(appPath), "\windowsapps\")
        return false
    return !RegExMatch(appExe, "i)^(chrome|msedge|vivaldi|firefox|brave|opera|illustrator|photoshop|premiere pro|adobe premiere pro|afterfx|after effects|blender|obs64|code|devenv|unsloth.*|llama.*|steam|discord)\.exe$")
}

UA_Pause_SuspendAllowed(appPath) {
    if !UA_Pause_SuspendEligible(appPath)
        return false
    if StrLower(appPath) = StrLower(A_WinDir "\System32\notepad.exe")
        return true
    listPath := UA_Pause_AllowlistPath()
    if !FileExist(listPath)
        return false
    if FileGetSize(listPath) > 65536
        throw Error("Suspend allowlist exceeds 64 KiB.")
    for line in StrSplit(FileRead(listPath, "UTF-8"), "`n", "`r") {
        approved := Trim(line)
        if approved != "" && SubStr(approved, 1, 1) != ";" && StrLower(approved) = StrLower(appPath)
            return true
    }
    return false
}

UA_Pause_Responsive(hwnd, pid) {
    reply := 0
    return UA_App_WindowPid(hwnd) = pid && !!DllCall("user32\SendMessageTimeoutW",
        "Ptr", hwnd, "UInt", 0, "Ptr", 0, "Ptr", 0, "UInt", 0x3, "UInt", 300,
        "Ptr*", &reply, "Ptr")
}

UA_Pause_EffSnapshot(handle) {
    priority := DllCall("kernel32\GetPriorityClass", "Ptr", handle, "UInt")
    if priority != 0x20 && priority != 0x40 && priority != 0x4000
        throw Error("Efficiency mode requires normal, below-normal or idle priority.")
    power := Buffer(12, 0)
    NumPut("UInt", 1, power, 0)
    if !DllCall("kernel32\GetProcessInformation", "Ptr", handle, "Int", 4,
        "Ptr", power.Ptr, "UInt", power.Size, "Int")
        throw Error("Windows cannot query the original power-throttling state. No changes were made.")
    return Map("priority", priority, "control", NumGet(power, 4, "UInt"), "state", NumGet(power, 8, "UInt"))
}

UA_Pause_Power(handle, control, state) {
    power := Buffer(12, 0)
    NumPut("UInt", 1, "UInt", control, "UInt", state, power)
    if !DllCall("kernel32\SetProcessInformation", "Ptr", handle, "Int", 4,
        "Ptr", power.Ptr, "UInt", power.Size, "Int")
        throw OSError()
}

UA_Pause_EffApply(handle, original) {
    if original["priority"] = 0x20 && !DllCall("kernel32\SetPriorityClass", "Ptr", handle, "UInt", 0x4000, "Int")
        throw OSError()
    UA_Pause_Power(handle, original["control"] | 1, original["state"] | 1)
}

UA_Pause_EffRestore(handle, original) {
    ; Attempt both restores, even if one fails.
    problem := ""
    try UA_Pause_Power(handle, original["control"], original["state"])
    catch as restoreError
        problem := restoreError.Message
    if !DllCall("kernel32\SetPriorityClass", "Ptr", handle, "UInt", original["priority"], "Int")
        problem .= " Priority restore failed."
    if problem != ""
        throw Error(problem)
}

; Launch without PID-based reopening. The caller owns the returned handle.
UA_Pause_LaunchProcess(executable, command) {
    cmdBuffer := Buffer(StrPut(command, "UTF-16") * 2, 0)
    StrPut(command, cmdBuffer, "UTF-16")
    startup := Buffer(A_PtrSize = 8 ? 104 : 68, 0)
    NumPut("UInt", startup.Size, startup)
    info := Buffer(A_PtrSize * 2 + 8, 0)
    if !DllCall("kernel32\CreateProcessW", "WStr", executable, "Ptr", cmdBuffer.Ptr,
        "Ptr", 0, "Ptr", 0, "Int", false, "UInt", 0x08000000, "Ptr", 0, "Ptr", 0,
        "Ptr", startup.Ptr, "Ptr", info.Ptr, "Int")
        throw OSError()
    child := NumGet(info, 0, "Ptr")
    DllCall("CloseHandle", "Ptr", NumGet(info, A_PtrSize, "Ptr"))
    return child
}

UA_Pause_Tool(target, resume) {
    if !UA_Pause_Alive(target["handle"])
        return
    tool := UA_App_PsSuspendPath()
    command := '"' tool '"' (resume ? " -r " : " ") target["pid"]
    child := UA_Pause_LaunchProcess(tool, command)
    try {
        if DllCall("WaitForSingleObject", "Ptr", child, "UInt", 8000, "UInt") != 0 {
            if !DllCall("TerminateProcess", "Ptr", child, "UInt", 1)
                || DllCall("WaitForSingleObject", "Ptr", child, "UInt", 3000, "UInt") != 0
                throw Error("PsSuspend is still running; manual recovery may be necessary.")
            throw Error("PsSuspend timed out. Recovery may be required.")
        }
        code := 0
        if !DllCall("GetExitCodeProcess", "Ptr", child, "UInt*", &code, "Int") || code != 0
            throw Error("PsSuspend failed (exit " code ").")
    } finally
        DllCall("CloseHandle", "Ptr", child)
}

UA_Pause_WorkDir() {
    guid := Buffer(16, 0)
    if DllCall("ole32\CoCreateGuid", "Ptr", guid.Ptr, "Int") != 0
        throw Error("Could not create a unique recovery session.")
    unique := ""
    Loop 16
        unique .= Format("{:02x}", NumGet(guid, A_Index - 1, "UChar"))
    dir := A_Temp "\UA-ProcessPause-" unique
    DirCreate(dir)
    return dir
}

UA_Pause_StatusWrite(dir, status, detail := "") {
    temp := dir "\state.tmp"
    if FileExist(temp)
        FileDelete(temp)
    FileAppend(status "`n" detail, temp, "UTF-8-RAW")
    FileMove(temp, dir "\state.txt", true)
}


UA_Pause_MutexName(target) => "Local\UnifiedAssist-ProcessPause-" target["pid"] "-" UA_Pause_Created(target["handle"])

UA_Pause_HasWatchdog(target) {
    mutex := DllCall("OpenMutexW", "UInt", 0x100000, "Int", false, "WStr", UA_Pause_MutexName(target), "Ptr")
    if !mutex
        return false
    DllCall("CloseHandle", "Ptr", mutex)
    return true
}

UA_Pause_Claim(target) {
    mutex := DllCall("CreateMutexW", "Ptr", 0, "Int", true, "WStr", UA_Pause_MutexName(target), "Ptr")
    lastError := A_LastError
    if !mutex
        throw OSError()
    if lastError = 183 {
        DllCall("CloseHandle", "Ptr", mutex)
        throw Error("Another watchdog is already managing this process.")
    }
    return mutex
}

UA_Pause_AllowlistPath() => A_MyDocuments "\UnifiedAssist\Tools\SuspendAllowlist.txt"

; Called only after an explicit first-use approval of the exact executable.
UA_Pause_ApproveSuspend(appPath) {
    if !UA_Pause_SuspendEligible(appPath) || InStr(appPath, Chr(10)) || InStr(appPath, Chr(13))
        throw Error("This application cannot be approved for suspension.")
    if UA_Pause_SuspendAllowed(appPath)
        return
    listPath := UA_Pause_AllowlistPath()
    SplitPath(listPath, , &listDir)
    if !DirExist(listDir)
        DirCreate(listDir)
    if FileExist(listPath) && FileGetSize(listPath) + (StrLen(appPath) * 4) + 8 > 65536
        throw Error("Suspend allowlist is full. Edit it from Program Manager.")
    FileAppend(Chr(10) appPath Chr(10), listPath, "UTF-8")
    if !UA_Pause_SuspendAllowed(appPath)
        throw Error("Could not save the approved executable.")
}
