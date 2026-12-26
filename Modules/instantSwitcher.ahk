;=======================================================================
; INSTANT SWITCHING
; Win+Shift+wheel: cycle all eligible windows, including same-app windows.
; Win+Shift+Alt+wheel: cycle separate windows of the current application.
; Reuses Running Programs' visible-window filtering, without its GUI.
;=======================================================================

global UA_IS_Session := Map("Scope", "", "Windows", [], "Index", 0,
    "Pending", false, "Busy", false)

; Keep the wheel hotkey inexpensive. Coalesce rapid wheel events into the
; latest destination so intermediate focus changes cannot cause stuttering.
UA_IS_Wheel(scope, step, *) {
    global UA_IS_Session
    if !UA_ModuleEnabled("Instant Switching")
        return
    if scope != "apps" && scope != "current"
        return

    if UA_IS_Session["Scope"] != scope {
        ; Commit any queued move before taking a snapshot for the new scope.
        if UA_IS_Session["Pending"]
            UA_IS_Activate()
        UA_IS_Reset()
        if !UA_IS_Begin(scope)
            return
    }

    session := UA_IS_Session
    count := session["Windows"].Length
    if count < 2
        return

    if session["Index"] = 0
        session["Index"] := step > 0 ? 1 : count
    else
        session["Index"] := Mod(session["Index"] - 1 + step + count, count) + 1

    session["RequestedAt"] := A_TickCount
    if !session["Pending"] {
        session["Pending"] := true
        ; AHK timers have a short scheduling interval; batching wheel ticks
        ; avoids waiting for an activation after every physical scroll notch.
        SetTimer(UA_IS_Activate, -1)
    }
}

UA_IS_Begin(scope) {
    global UA_IS_Session
    ; Capture the foreground BEFORE enumerating windows: switching must not
    ; change the identity of the original application within this session.
    sourceHwnd := WinExist("A")
    sourceExe := ""
    windows := UA_RP_CollectWindows(false)
    ownPid := DllCall("GetCurrentProcessId", "UInt")

    for win in windows {
        if win["Hwnd"] = sourceHwnd {
            sourceExe := StrLower(win["Exe"])
            break
        }
    }
    if scope = "current" && sourceExe = ""
        return false

    targets := []
    for win in windows {
        hwnd := win["Hwnd"]
        exe := StrLower(win["Exe"])
        if exe = ""
            continue
        ; Internal Unified Assist dialogs must never become switch targets.
        try {
            if WinGetPID("ahk_id " hwnd) = ownPid
                continue
        } catch {
            continue
        }
        ; In all-windows mode each eligible HWND gets its own slot, even if
        ; several windows belong to the same executable. Current-app mode
        ; narrows that same snapshot to the foreground application's exe.
        if scope = "current" && exe != sourceExe
            continue
        targets.Push(win)
    }
    if targets.Length < 2
        return false

    index := 0
    for i, win in targets {
        if win["Hwnd"] = sourceHwnd {
            index := i
            break
        }
    }
    UA_IS_Session := Map("Scope", scope, "Windows", targets,
        "Index", index, "Pending", false, "Busy", false)
    SetTimer(UA_IS_CheckRelease, 35)
    return true
}

UA_IS_Activate(*) {
    global UA_IS_Session
    session := UA_IS_Session
    if session["Scope"] = "" || !session["Pending"] || session["Busy"]
        return
    session["Pending"] := false
    session["Busy"] := true
    try {
        count := session["Windows"].Length
        ; A window can close during a gesture. Skip it without rescanning
        ; or changing the cached order of the other applications.
        Loop count {
            win := session["Windows"][session["Index"]]
            hwnd := win["Hwnd"]
            try {
                if WinExist("ahk_id " hwnd)
                    && StrLower(WinGetProcessName("ahk_id " hwnd)) = StrLower(win["Exe"]) {
                    if !WinActive("ahk_id " hwnd) {
                        ; Do not inherit AHK's default post-window delay.
                        SetWinDelay(-1)
                        WinActivate("ahk_id " hwnd)
                    }
                    break
                }
            } catch as err {
                ; A foreground-access failure is not a reason to activate a
                ; different, unexpected application.
                UA_Diag_Record("Instant Switching", "Activate window", err)
                break
            }
            session["Index"] := Mod(session["Index"], count) + 1
        }
    } finally {
        UA_Diag_PerfRecord("Instant switch activation (ms)",
            A_TickCount - session.Get("RequestedAt", A_TickCount))
        session["Busy"] := false
        if session["Pending"]
            SetTimer(UA_IS_Activate, -1)
    }
}

; Query actual asynchronous key state. Wheel hotkeys install a mouse
; hook, not necessarily a keyboard hook; relying on logical modifier state
; can leave a session incorrectly active after a Win/Alt key is released.
UA_IS_KeyDown(vk) {
    return !!(DllCall("user32\GetAsyncKeyState", "Int", vk, "Short") & 0x8000)
}

UA_IS_ModifiersHeld(scope) {
    winHeld := UA_IS_KeyDown(0x5B) || UA_IS_KeyDown(0x5C)
    shiftHeld := UA_IS_KeyDown(0xA0) || UA_IS_KeyDown(0xA1)
    altHeld := UA_IS_KeyDown(0xA4) || UA_IS_KeyDown(0xA5)
    if !winHeld || !shiftHeld
        return false
    return scope = "current" ? altHeld : !altHeld
}

UA_IS_CheckRelease(*) {
    global UA_IS_Session
    if UA_IS_Session["Scope"] = ""
        return
    if UA_IS_ModifiersHeld(UA_IS_Session["Scope"])
        return
    ; A quick wheel-and-release still completes its last requested switch.
    if UA_IS_Session["Busy"]
        return
    if UA_IS_Session["Pending"]
        UA_IS_Activate()
    UA_IS_Reset()
}

UA_IS_Reset(*) {
    global UA_IS_Session
    SetTimer(UA_IS_CheckRelease, 0)
    SetTimer(UA_IS_Activate, 0)
    UA_IS_Session := Map("Scope", "", "Windows", [], "Index", 0,
        "Pending", false, "Busy", false)
}
