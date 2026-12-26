; Shared on-demand process recovery. Keep an open process handle throughout
; confirmation and execution; never terminate a newly looked-up PID.
UA_App_WindowPid(hwnd) {
    pid := 0
    if hwnd
        DllCall("user32\GetWindowThreadProcessId", "Ptr", hwnd, "UInt*", &pid, "UInt")
    return pid
}

UA_App_IsProtectedProcess(exe, pid, selfPid) {
    static protected := Map("explorer.exe", true, "system", true, "registry", true,
        "idle", true, "smss.exe", true, "csrss.exe", true, "wininit.exe", true,
        "winlogon.exe", true, "services.exe", true, "lsass.exe", true,
        "lsaiso.exe", true, "svchost.exe", true, "dwm.exe", true, "fontdrvhost.exe", true,
        "sihost.exe", true, "ctfmon.exe", true, "conhost.exe", true, "openconsole.exe", true,
        "applicationframehost.exe", true, "runtimebroker.exe", true,
        "shellexperiencehost.exe", true, "startmenuexperiencehost.exe", true,
        "searchhost.exe", true, "searchapp.exe", true, "lockapp.exe", true,
        "taskmgr.exe", true, "resmon.exe", true, "securityhealthsystray.exe", true)
    return !pid || pid = 4 || pid = selfPid || protected.Has(StrLower(exe))
}

UA_App_OpenWindowProcess(hwnd, expectedPid := 0, expectedExe := "", terminate := false, shell := false, extraAccess := 0) {
    pid := UA_App_WindowPid(hwnd)
    if !pid || (expectedPid && pid != expectedPid)
        throw Error("The original application window is no longer available.")
    selfPid := DllCall("kernel32\GetCurrentProcessId", "UInt")
    if pid = selfPid
        throw Error("Unified Assist cannot terminate or resume itself.")
    ; QUERY_LIMITED_INFORMATION | SYNCHRONIZE; request TERMINATE only when needed.
    access := 0x101000 | (terminate ? 1 : 0) | extraAccess
    handle := DllCall("kernel32\OpenProcess", "UInt", access, "Int", false, "UInt", pid, "Ptr")
    if !handle
        throw OSError()
    try {
        if UA_App_WindowPid(hwnd) != pid
            throw Error("The original window changed.")
        chars := 32768
        pathBuffer := Buffer(chars * 2, 0)
        if !DllCall("kernel32\QueryFullProcessImageNameW", "Ptr", handle, "UInt", 0,
            "Ptr", pathBuffer.Ptr, "UInt*", &chars, "Int")
            throw OSError()
        path := StrGet(pathBuffer, chars, "UTF-16")
        SplitPath(path, &exe)
        if expectedExe != "" && StrLower(exe) != StrLower(expectedExe)
            throw Error("The selected process changed.")
        if shell {
            if hwnd != DllCall("user32\GetShellWindow", "Ptr")
                || StrLower(path) != StrLower(A_WinDir "\explorer.exe")
                throw Error("Only the current Windows desktop shell may be restarted.")
        } else if UA_App_IsProtectedProcess(exe, pid, selfPid)
            throw Error("Protected process: " exe)
        target := Map("handle", handle, "pid", pid, "hwnd", hwnd, "exe", exe, "path", path)
        UA_App_ValidateProcess(target)
        return target
    } catch as err {
        DllCall("kernel32\CloseHandle", "Ptr", handle)
        throw err
    }
}

UA_App_ValidateProcess(target) {
    handle := target["handle"]
    if !handle || UA_App_WindowPid(target["hwnd"]) != target["pid"]
        throw Error("The original application window is no longer available.")
    if DllCall("kernel32\WaitForSingleObject", "Ptr", handle, "UInt", 0, "UInt") != 258
        throw Error("The original process has already exited or cannot be queried.")
    isCriticalProcess := 0
    if !DllCall("kernel32\IsProcessCritical", "Ptr", handle, "Int*", &isCriticalProcess, "Int")
        throw OSError()
    if isCriticalProcess
        throw Error("Windows marks this process as critical.")
    return true
}

UA_App_CloseProcessTarget(target) {
    if target["handle"] {
        DllCall("kernel32\CloseHandle", "Ptr", target["handle"])
        target["handle"] := 0
    }
}

UA_App_TerminateProcess(target) {
    UA_App_ValidateProcess(target)
    if !DllCall("kernel32\TerminateProcess", "Ptr", target["handle"], "UInt", 1, "Int")
        throw OSError()
    return true
}

; Use the documented Microsoft Sysinternals utility, not undocumented
; NtResumeProcess or a loop that indiscriminately resumes individual threads.
; A user must explicitly install the trusted executable in this location.
UA_App_PsSuspendPath() {
    directory := A_MyDocuments "\UnifiedAssist\Tools\"
    for name in (A_Is64bitOS ? ["PsSuspend64.exe", "PsSuspend.exe"] : ["PsSuspend.exe"])
        if FileExist(directory name)
            return directory name
    throw Error("Install Microsoft Sysinternals PsSuspend in " directory
        " and run it once to accept its license. Alternatively use Resource Monitor.")
}

UA_App_ResumeProcess(target) {
    tool := UA_App_PsSuspendPath()
    UA_App_ValidateProcess(target)
    ; Retain the process handle while the helper uses the PID. Do not elevate,
    ; auto-accept a license, search the working directory, or download code.
    exitCode := RunWait('"' tool '" -r ' target["pid"], , "Hide")
    if exitCode != 0
        throw Error("PsSuspend resume failed (exit code " exitCode ").")
    return true
}

