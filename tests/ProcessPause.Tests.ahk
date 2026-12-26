#Requires AutoHotkey v2.0
#SingleInstance Off
#Include %A_ScriptDir%\..\Modules\processRecovery.ahk
#Include %A_ScriptDir%\..\Modules\processPauseNative.ahk

UA_Pause_TestAssert(ok, description) {
    if !ok
        throw Error("FAIL " description)
    FileAppend("PASS " description Chr(10), "*")
}

UA_Pause_RunTests() {
    handle := DllCall("GetCurrentProcess", "Ptr")
    pid := DllCall("GetCurrentProcessId", "UInt")
    target := Map("handle", handle, "pid", pid)
    UA_Pause_TestAssert(UA_Pause_Created(handle) > 0, "Stable process creation time")
    UA_Pause_TestAssert(UA_App_IsProtectedProcess("explorer.exe", 99999, pid), "Explorer protected")
    UA_Pause_TestAssert(!UA_Pause_PathEligible(A_WinDir "\System32\svchost.exe", "svchost.exe"), "System process blocked")
    UA_Pause_TestAssert(!UA_Pause_PathEligible("C:\Example\nvcontainer.exe", "nvcontainer.exe"), "GPU driver helper blocked")
    UA_Pause_TestAssert(!UA_Pause_SuspendAllowed("C:\Example\chrome.exe"), "Browser full suspend blocked")
    UA_Pause_TestAssert(UA_Pause_PathEligible("C:\Example\chrome.exe", "chrome.exe"), "Browser eligible for efficiency mode")
    UA_Pause_TestAssert(UA_Pause_SuspendEligible("C:\Example\simple-editor.exe"), "Unapproved desktop app can enter approval flow")
    UA_Pause_TestAssert(!UA_Pause_SuspendEligible("C:\Example\nvcontainer.exe"), "Driver helpers cannot enter approval flow")
    UA_Pause_TestAssert(!UA_Pause_SuspendEligible("C:\Example\Photoshop.exe"), "GPU intensive app cannot enter approval flow")
    account := UA_Pause_TokenIdentity(handle)
    UA_Pause_TestAssert(UA_Pause_SameAccount(account, UA_Pause_TokenIdentity(handle)), "Current Windows account matches itself")
    ownerAccepted := false
    try ownerAccepted := UA_Pause_ValidateOwner(handle)
    catch {
        if !account["elevated"]
            throw
    }
    UA_Pause_TestAssert(ownerAccepted = !account["elevated"], "Elevated target rejected; ordinary same-account target accepted")
    UA_Pause_TestAssert(!UA_Pause_SuspendAllowed("C:\Program Files\WindowsApps\example.exe"), "Packaged app full suspend blocked")
    mutex := UA_Pause_Claim(target)
    try {
        UA_Pause_TestAssert(UA_Pause_HasWatchdog(target), "Watchdog ownership detected")
        rejected := false
        try UA_Pause_Claim(target)
        catch
            rejected := true
        UA_Pause_TestAssert(rejected, "Duplicate watchdog refused")
    } finally {
        DllCall("ReleaseMutex", "Ptr", mutex)
        DllCall("CloseHandle", "Ptr", mutex)
    }
    UA_Pause_TestAssert(!UA_Pause_HasWatchdog(target), "Watchdog ownership released")
    ; Exercise only this disposable test process, never the user's applications.
    original := UA_Pause_EffSnapshot(handle)
    try {
        UA_Pause_EffApply(handle, original)
        applied := UA_Pause_EffSnapshot(handle)
        UA_Pause_TestAssert((applied["control"] & 1) && (applied["state"] & 1), "EcoQoS enabled")
    } finally
        UA_Pause_EffRestore(handle, original)
    restored := UA_Pause_EffSnapshot(handle)
    for field in ["priority", "control", "state"]
        UA_Pause_TestAssert(restored[field] = original[field], "Original " field " restored")
    worker := A_ScriptDir "\..\Modules\ProcessPauseWorker.ahk"
    child := UA_Pause_LaunchProcess(A_AhkPath, '"' A_AhkPath '" /ErrorStdOut /Validate "' worker '"')
    try {
        wait := DllCall("WaitForSingleObject", "Ptr", child, "UInt", 10000, "UInt")
        if wait != 0
            DllCall("TerminateProcess", "Ptr", child, "UInt", 1)
        UA_Pause_TestAssert(wait = 0, "Worker validation completed")
        code := 1
        UA_Pause_TestAssert(DllCall("GetExitCodeProcess", "Ptr", child, "UInt*", &code) && code = 0, "Worker syntax valid")
    } finally
        DllCall("CloseHandle", "Ptr", child)
}

try {
    UA_Pause_RunTests()
    ExitApp(0)
} catch as testError {
    FileAppend(testError.Message Chr(10), "**")
    ExitApp(1)
}
