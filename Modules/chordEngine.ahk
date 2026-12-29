; One-shot keyboard chords. The hook exists only during an active session.
global UA_Chord_Session := 0
global UA_Chord_Dispatching := false

UA_Chord_IdleTimeoutMs() => 10000

UA_Chord_Busy() {
    global UA_Chord_Session, UA_Chord_Dispatching, UA_Settings_Gui, UA_Settings_ActionEditorBusy
    if IsObject(UA_Chord_Session) || UA_Chord_Dispatching || UA_KeyRecorder_IsOpen() || UA_Settings_ActionEditorBusy
        return true
    if IsObject(UA_Settings_Gui) {
        hwnd := WinExist("A")
        return hwnd = UA_Settings_Gui.Hwnd || (hwnd && DllCall("GetAncestor", "Ptr", hwnd, "UInt", 3, "Ptr") = UA_Settings_Gui.Hwnd)
    }
    return false
}

; Called only at the leader, not on every keystroke. Existing scope guards
; are shared with direct shortcuts, including module enablement.
UA_Chord_Candidates() {
    global UA_Chord_Config
    matches := Map()
    for id, raw in UA_Chord_Config["chords"] {
        sequence := UA_Chord_Parse(raw)
        entry := UA_Chord_FindBinding(id)
        if sequence = "" || !IsObject(entry) || !UA_Settings_ScopeActive(entry)
            continue
        if !matches.Has(sequence) || UA_Chord_IsAppScope(entry["Scope"])
            matches[sequence] := entry
    }
    return matches
}

UA_Chord_Start(hotkeyName := "", *) {
    global UA_Chord_Session, UA_Chord_Dispatching
    if UA_Chord_Busy() || A_IsSuspended
        return
    hwnd := WinExist("A")
    if !hwnd
        return
    try {
        matches := UA_Chord_Candidates()
        if !matches.Count {
            UA_Item_Notify("No chords available in this application.")
            return
        }
        leader := UA_Chord_FindBinding("chord_leader")
        leaderVK := GetKeyVK(RegExReplace(leader["Registered"], "^[\^!+#]+"))
        hook := InputHook("L0")
        hook.MinSendLevel := 1
        hook.KeyOpt("{All}", "NS")
        ; Never swallow modifier release or the suspend/emergency-unlock
        ; controls. They must continue working even in a chord session.
        hook.KeyOpt("{LControl}{RControl}{LAlt}{RAlt}{LShift}{RShift}{LWin}{RWin}{ScrollLock}{F12}", "-S+V")
        hook.OnKeyDown := UA_Chord_KeyDown
        hook.OnKeyUp := UA_Chord_KeyUp
        hook.OnEnd := UA_Chord_HookEnded
        UA_Chord_Session := Map("hook", hook, "hwnd", hwnd, "pid", WinGetPID("ahk_id " hwnd),
            "matches", matches, "leaderVK", leaderVK, "prefix", "", "pending", 0,
            "last", A_TickCount, "shown", false, "waitingLeader", true)
        hook.Start()
        SetTimer(UA_Chord_Tick, 40)
    } catch as err {
        UA_Chord_Stop()
        UA_Diag_Record("Settings", "Start chord session", err)
    }
}

UA_Chord_ModifierDown() {
    for keyName in ["Ctrl", "Alt", "Shift", "LWin", "RWin"]
        if GetKeyState(keyName, "P")
            return true
    return false
}

UA_Chord_TargetActive(session) {
    hwnd := session["hwnd"]
    try return !A_IsSuspended && WinActive("ahk_id " hwnd) && WinGetPID("ahk_id " hwnd) = session["pid"]
    catch
        return false
}

UA_Chord_LeaderReleased(session) {
    if !session["waitingLeader"]
        return true
    if UA_Chord_ModifierDown()
        return false
    if session["leaderVK"] && GetKeyState(Format("vk{:02X}", session["leaderVK"]), "P")
        return false
    session["waitingLeader"] := false
    session["last"] := A_TickCount
    return true
}

UA_Chord_IsModifier(vk) => vk = 0x10 || vk = 0x11 || vk = 0x12 || vk = 0x5B || vk = 0x5C || (vk >= 0xA0 && vk <= 0xA5)

UA_Chord_KeyDown(hook, vk, sc) {
    global UA_Chord_Session
    session := UA_Chord_Session
    if !IsObject(session) || ObjPtr(session["hook"]) != ObjPtr(hook)
        return
    if !UA_Chord_TargetActive(session) || vk = 0x1B || vk = 0x91 || vk = 0x7B {
        UA_Chord_Stop()
        return
    }
    if UA_Chord_IsModifier(vk) {
        if !session["waitingLeader"]
            UA_Chord_Stop()
        return
    }
    if !UA_Chord_LeaderReleased(session) {
        if vk != session["leaderVK"]
            UA_Chord_Stop()
        return
    }
    if UA_Chord_ModifierDown() || !((vk >= 0x30 && vk <= 0x39) || (vk >= 0x41 && vk <= 0x5A)) {
        UA_Chord_Stop()
        return
    }
    ; Advance on release to prevent key-repeat from triggering a second step.
    if session["pending"] && session["pending"] != vk {
        UA_Chord_Stop()
        return
    }
    session["pending"] := vk
}

UA_Chord_KeyUp(hook, vk, sc) {
    global UA_Chord_Session
    session := UA_Chord_Session
    if !IsObject(session) || ObjPtr(session["hook"]) != ObjPtr(hook)
        return
    if !UA_Chord_TargetActive(session) {
        UA_Chord_Stop()
        return
    }
    UA_Chord_LeaderReleased(session)
    if session["pending"] != vk
        return
    session["pending"] := 0
    sequence := session["prefix"] = "" ? Chr(vk) : session["prefix"] " " Chr(vk)
    if session["matches"].Has(sequence) {
        entry := session["matches"][sequence]
        UA_Chord_Stop()
        UA_Chord_Execute(entry, session, sequence)
        return
    }
    for candidate in session["matches"] {
        if InStr(candidate, sequence " ") = 1 {
            session["prefix"] := sequence
            session["last"] := A_TickCount
            if session["shown"]
                UA_Chord_ShowGuide(session)
            return
        }
    }
    UA_Chord_Stop()
}

UA_Chord_Tick() {
    global UA_Chord_Session
    session := UA_Chord_Session
    if !IsObject(session)
        return
    if !UA_Chord_TargetActive(session) || A_TickCount - session["last"] >= UA_Chord_IdleTimeoutMs() {
        UA_Chord_Stop()
        return
    }
    for buttonName in ["LButton", "RButton", "MButton", "XButton1", "XButton2"] {
        if GetKeyState(buttonName, "P") {
            UA_Chord_Stop()
            return
        }
    }
    if UA_Chord_LeaderReleased(session) && !session["shown"] && A_TickCount - session["last"] >= 350
        UA_Chord_ShowGuide(session)
}

UA_Chord_Stop(*) {
    global UA_Chord_Session
    session := UA_Chord_Session
    UA_Chord_Session := 0
    SetTimer(UA_Chord_Tick, 0)
    if IsObject(session) {
        if session["hook"].InProgress
            session["hook"].Stop()
        UA_Chord_CloseGuide(session)
        UA_WM_ClearStaleModifiers()
    }
}

UA_Chord_HookEnded(hook) {
    global UA_Chord_Session
    if IsObject(UA_Chord_Session) && ObjPtr(UA_Chord_Session["hook"]) = ObjPtr(hook)
        UA_Chord_Stop()
}

UA_Chord_Execute(entry, session, sequence) {
    if !UA_Chord_TargetActive(session) || !UA_Settings_ScopeActive(entry)
        return
    ; Keep the original HWND/PID for custom actions instead of recapturing
    ; the foreground window after the hook has been stopped.
    if entry.Get("Custom", false) {
        try return UA_Chord_InvokeCustomTarget(entry["Id"], session["hwnd"], session["pid"])
        catch as err {
            UA_Diag_Record("Shortcuts", "Execute chord " sequence, err)
            return UA_Item_Notify("Chord failed: " err.Message)
        }
    }
    ; Existing internal callbacks keep their native diagnostics and operation
    ; guards. Do not globally block other shortcuts during long-running jobs.
    if UA_Chord_TargetActive(session)
        return UA_Diag_Hotkey(entry, sequence)
}

UA_Chord_InvokeCustom(id, *) {
    hwnd := WinExist("A")
    if !hwnd
        return false
    return UA_Chord_InvokeCustomTarget(id, hwnd, WinGetPID("ahk_id " hwnd))
}

UA_Chord_InvokeCustomTarget(id, hwnd, pid) {
    global UA_Chord_Config, UA_Chord_Dispatching
    if !UA_Chord_Config["custom"].Has(id) || !WinActive("ahk_id " hwnd)
        return false
    ctx := UA_Context_Capture("keyboard", hwnd)
    if ctx["pid"] != pid || !WinActive("ahk_id " hwnd)
        return false
    item := UA_Chord_Config["custom"][id]
    scope := UA_Chord_AppScope(item)
    if UA_Chord_Excluded(id, ctx["exe"])
        return false
    if UA_Chord_IsAppScope(scope) && StrLower(ctx["exe"]) != SubStr(scope, 6)
        return false
    ; Suppress recursive shortcut activation only while sending synthetic
    ; keystrokes. Launching apps or internal jobs must not block other hotkeys.
    if item["type"] != "shortcut" && item["type"] != "text"
        return UA_Item_Invoke(item, ctx, "Shortcuts")
    wasDispatching := UA_Chord_Dispatching
    UA_Chord_Dispatching := true
    priorSendLevel := A_SendLevel
    try {
        SendLevel(0)
        return UA_Item_Invoke(item, ctx, "Shortcuts")
    } finally {
        SendLevel(priorSendLevel)
        UA_Chord_Dispatching := wasDispatching
    }
}
