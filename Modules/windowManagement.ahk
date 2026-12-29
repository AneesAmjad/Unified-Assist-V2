;=======================================================================
; WINDOW MANAGEMENT
; Mouse-button window switching, Explorer context sequence, and
; close-by-window-class. Hotkeys live in the host script.
;=======================================================================

UA_closeClass() {
    UA_cls := WinGetClass("A")
    UA_grp := StrReplace(UA_cls, " ", "_")
    GroupAdd(UA_grp, "ahk_class " UA_cls)
    WinClose("ahk_group " UA_grp)
}

; Native Windows monitor movement shortcuts. Sending the complete chord
; avoids manually held modifiers and lets Windows choose the destination display.
UA_WM_MoveWindowNextMonitor(*) {
    Send("#+{Right}")
}

UA_WM_MoveWindowPreviousMonitor(*) {
    Send("#+{Left}")
}

HK3_XButton2() {
    ; A single shortcut send always releases Alt; separate down/up calls
    ; can leave Alt logically held if another thread interrupts.
    Send("!{Tab}")
}

HK4_XButton1() {
    Send("#{Tab}")
return
}
HK5_XButton2() {
    global
    if WinExist("ahk_exe Illustrator.exe")
        WinActivate()
    else
        Run("wt")
return
}


; Silent variant for safe cleanup after chord/session teardown.
UA_WM_ClearStaleModifiers() {
    corrected := []
    for key in ["LWin", "RWin", "LAlt", "RAlt", "LCtrl", "RCtrl", "LShift", "RShift"] {
        if !GetKeyState(key, "P") && GetKeyState(key) {
            SendEvent("{Blind}{" key " up}")
            corrected.Push(key)
        }
    }
    return corrected
}

; On-demand recovery for a logical modifier that is not physically held.
; Do not run continuously: third-party applications may intentionally send
; their own modifier holds. The action is available from the shared catalog.
UA_WM_RepairModifiers(*) {
    corrected := UA_WM_ClearStaleModifiers()
    message := corrected.Length ? "Released stale modifiers: " UA_WM_Join(corrected) : "No stale modifiers detected."
    if corrected.Length
        UA_WM_LogInput(message)
    ToolTip(message)
    SetTimer(() => ToolTip(), -2800)
    return corrected.Length
}

UA_WM_Join(items) {
    result := ""
    for item in items
        result .= (result = "" ? "" : ", ") item
    return result
}

UA_WM_LogInput(message) {
    ; Only key names and diagnostic context are logged, never typed content.
    try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " | " message "`n",
        UA_GetConfigPath("InputDiagnostics.log"), "UTF-8")
}

; Schedule the display-only request after the launching gesture/menu has
; finished, so its own input does not instantly wake the display again.
UA_TurnOffMonitor() {
    SetTimer(UA_TurnOffMonitorNow, 0)
    SetTimer(UA_TurnOffMonitorNow, -1200)
    return true
}

; Keep the system awake with a power request while the display is off.
; PowerSetRequest is system-scoped and more reliable than a thread execution
; state when AHK timers/callbacks run on different pseudo-threads.
global UA_WM_DisplayOffRequest := 0
global UA_WM_DisplayOffReason := 0

UA_WM_DisplayOffHoldAwake() {
    global UA_WM_DisplayOffRequest, UA_WM_DisplayOffReason
    static exitHookRegistered := false
    if !exitHookRegistered {
        OnExit(UA_WM_DisplayOffOnExit)
        exitHookRegistered := true
    }
    if UA_WM_DisplayOffRequest
        return
    reason := Buffer(16 + A_PtrSize - 8, 0)
    text := Buffer((StrLen("Unified Assist: monitor intentionally off") + 1) * 2, 0)
    StrPut("Unified Assist: monitor intentionally off", text, "UTF-16")
    NumPut("UInt", 0, reason, 0) ; REASON_CONTEXT_VERSION
    NumPut("UInt", 1, reason, 4) ; POWER_REQUEST_CONTEXT_SIMPLE_STRING
    NumPut("Ptr", text.Ptr, reason, 8)
    request := DllCall("kernel32\PowerCreateRequest", "Ptr", reason, "Ptr")
    if !request || request = -1
        throw OSError()
    ; PowerRequestSystemRequired=1 prevents idle sleep without keeping the display lit.
    if !DllCall("kernel32\PowerSetRequest", "Ptr", request, "Int", 1, "Int") {
        err := A_LastError
        DllCall("kernel32\CloseHandle", "Ptr", request)
        throw OSError(err)
    }
    UA_WM_DisplayOffReason := text
    UA_WM_DisplayOffRequest := request
    SetTimer(UA_WM_DisplayOffWatchdog, 250)
}

UA_WM_DisplayOffWatchdog() {
    global UA_WM_DisplayOffRequest
    if !UA_WM_DisplayOffRequest {
        SetTimer(UA_WM_DisplayOffWatchdog, 0)
        return
    }
    if !UA_Idle_DisplayOffGuardActive(A_TimeIdlePhysical, A_TickCount)
        UA_WM_DisplayOffReleaseAwake()
}

UA_WM_DisplayOffReleaseAwake() {
    global UA_WM_DisplayOffRequest, UA_WM_DisplayOffReason
    SetTimer(UA_WM_DisplayOffWatchdog, 0)
    if UA_WM_DisplayOffRequest {
        request := UA_WM_DisplayOffRequest
        UA_WM_DisplayOffRequest := 0
        if !DllCall("kernel32\PowerClearRequest", "Ptr", request, "Int", 1, "Int")
            UA_Diag_Record("Window Management", "Clear display-off power request", OSError())
        if !DllCall("kernel32\CloseHandle", "Ptr", request, "Int")
            UA_Diag_Record("Window Management", "Close display-off power request", OSError())
        UA_WM_DisplayOffReason := 0
    }
    UA_Idle_ResumeAfterDisplayOff()
}

UA_WM_DisplayOffOnExit(*) {
    UA_WM_DisplayOffReleaseAwake()
}

UA_TurnOffMonitorNow() {
    ; Capture the physical-input timestamp after the launch gesture has
    ; completed. Synthetic idle-mouse nudges remain suppressed until input.
    UA_Idle_PauseForDisplayOff()
    ; Do not block the requested display-off operation if the optional
    ; idle-sleep prevention fails. Log the failure; Windows power policy
    ; may still put the system to sleep in that degraded case.
    try UA_WM_DisplayOffHoldAwake()
    catch as err
        UA_Diag_Record("Window Management", "Prevent system sleep during monitor-off", err)

    ; Send SC_MONITORPOWER to Explorer's Program Manager. lParam=2 means
    ; display off; it does not request system sleep or hibernation.
    target := WinExist("ahk_class Progman")
    if !target
        target := 0xFFFF
    if !DllCall("user32\PostMessageW", "Ptr", target, "UInt", 0x0112,
        "UPtr", 0xF170, "Ptr", 2, "Int") {
        UA_WM_DisplayOffReleaseAwake()
        ToolTip("Monitor-off request could not be sent.")
        SetTimer(() => ToolTip(), -3000)
        return false
    }
    return true
}


; The emergency hotkeys bypass launcher confirmation, but all other entry
; points use the same target validation and process operations.
UA_WM_RecoveryAction(key, hwnd := 0, expectedPid := 0, confirm := true, expectedExe := "") {
    ; Diagnostic tools remain available even during a recovery operation.
    if key = "resource_monitor"
        return UA_App_OpenResourceMonitor()
    token := UA_Diag_ExclusiveAcquire("process-recovery")
    if !IsObject(token) {
        UA_App_RecoveryNotice("Another recovery action is running.")
        return false
    }
    try {
        if key = "restart_explorer" {
            if confirm && MsgBox("Restart Windows Explorer? Open Explorer windows and file operations may be interrupted.",
                "Restart Explorer", "YesNo Icon! Default2") != "Yes"
                return false
            return UA_App_RestartExplorer()
        }
        if key != "force_close_app" && key != "resume_active_app"
            throw ValueError("Unknown recovery action: " key)
        ; No foreground activation or synchronous message to a hung window.
        if !hwnd
            throw Error("No original application window is available.")
        kill := key = "force_close_app"
        target := UA_App_OpenWindowProcess(hwnd, expectedPid, expectedExe, kill)
        try {
            if kill {
                if confirm && MsgBox("Force close " target["exe"] "? Unsaved changes will be lost.",
                    "Force Close Application", "YesNo Icon! Default2") != "Yes"
                    return false
                UA_App_TerminateProcess(target)
                UA_App_RecoveryNotice("Termination requested: " target["exe"])
            } else {
                UA_App_ResumeProcess(target)
                UA_App_RecoveryNotice("Resume command completed: " target["exe"])
            }
            return true
        } finally {
            UA_App_CloseProcessTarget(target)
        }
    } finally {
        UA_Diag_ExclusiveRelease("process-recovery", token)
    }
}

UA_WM_RecoveryHotkey(key, hotkey) {
    ; Suppress auto-repeat until the physical trigger is released, even if
    ; terminating the original app immediately changes foreground focus.
    static busy := false
    previousCritical := Critical("On")
    if busy {
        Critical(previousCritical)
        return false
    }
    busy := true
    Critical(previousCritical)
    try {
        hwnd := WinExist("A")
        pid := UA_App_WindowPid(hwnd)
        return UA_WM_RecoveryAction(key, hwnd, pid, false)
    } catch as err {
        UA_Diag_Record("Window Management", key, err)
        UA_App_RecoveryNotice(err.Message)
        return false
    } finally {
        trigger := RegExReplace(hotkey, "^[~*$<>^!+#]+")
        try KeyWait(trigger)
        busy := false
    }
}

UA_WM_InvokeRecovery(key, ctx) {
    ; Use the launcher's original context even when the application is
    ; suspended, or focus has moved to the launcher itself.
    hwnd := ctx.Get("hwnd", 0), pid := ctx.Get("pid", 0)
    if (key = "force_close_app" || key = "resume_active_app") && (!hwnd || !pid)
        return UA_Item_Notify("No original application window is available.")
    try return UA_WM_RecoveryAction(key, hwnd, pid, true, ctx.Get("exe", ""))
    catch as err {
        UA_Diag_Record("Window Management", key, err)
        return UA_Item_Notify(err.Message, 4000)
    }
}
