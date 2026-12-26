; Shared native keyboard recorder. Only installs an InputHook while recording.
; Text entry remains available for mouse/wheel bindings and advanced AHK syntax.
global UA_KeyRecorder := 0

UA_KeyRecorder_IsOpen() {
    global UA_KeyRecorder
    return IsObject(UA_KeyRecorder)
}

UA_KeyRecorder_Modifier(vk) {
    if vk = 0x11 || vk = 0xA2 || vk = 0xA3
        return "^"
    if vk = 0x12 || vk = 0xA4 || vk = 0xA5
        return "!"
    if vk = 0x10 || vk = 0xA0 || vk = 0xA1
        return "+"
    if vk = 0x5B || vk = 0x5C
        return "#"
    return ""
}

UA_KeyRecorder_Modifiers(pressed) {
    result := ""
    for symbol in ["^", "!", "+", "#"] {
        for physicalKey, modifier in pressed {
            if modifier = symbol {
                result .= symbol
                break
            }
        }
    }
    return result
}

UA_KeyRecorder_KeyName(vk, sc) {
    if vk = 0x0D && sc = 0x11C
        return "NumpadEnter"
    if (vk >= 0x30 && vk <= 0x39) || (vk >= 0x41 && vk <= 0x5A)
        return StrLower(Chr(vk))
    vkName := Format("vk{:02X}", vk)
    scanName := Format("sc{:03X}", sc)
    keyName := GetKeyName(vkName scanName)
    ; Punctuation or localized names that cannot round-trip through our
    ; parser use VK notation; keep distinct numpad names where possible.
    if keyName = "" || RegExMatch(keyName, "[\s&~*$<>+^!#{}]")
        keyName := vkName
    try return UA_Settings_Parse(keyName)
    catch
        return UA_Settings_Parse(vkName)
}

UA_KeyRecorder_SendValue(key) {
    key := UA_Settings_Parse(key)
    baseKey := RegExReplace(key, "^[\^!+#]+")
    return SubStr(key, 1, StrLen(key) - StrLen(baseKey)) "{" StrLower(baseKey) "}"
}

UA_KeyRecorder_Show(owner, mode, initialValue, onAccept) {
    global UA_KeyRecorder
    if UA_KeyRecorder_IsOpen()
        return false
    if !InStr("|direct|leader|chord|send|", "|" mode "|")
        throw ValueError("Unknown keyboard recording mode.")
    UA_Chord_Stop()
    ownerHwnd := owner.Hwnd
    windowTitle := mode = "chord" ? "Record chord keys" : (mode = "send" ? "Record keys to send" : "Record keyboard shortcut")
    g := Gui("+Owner" ownerHwnd " +ToolWindow", windowTitle)
    Theme.ApplyWindow(g)
    g.SetFont("s10", "Segoe UI")
    g.MarginX := 14, g.MarginY := 14
    g.AddText("w440", mode = "chord" ? "Record 1-3 keys after the leader (e.g. T then S then P). No modifiers." : "Press a keyboard combination, including Ctrl, Alt, Shift or Win.")
    countChoice := 0
    if mode = "chord" {
        g.AddText("w440", "Sequence length")
        countChoice := g.AddDropDownList("w440 Choose2", ["1 key", "2 keys", "3 keys"])
        ; Preserve the length of a valid existing binding when re-recording.
        try {
            initialSequence := UA_Chord_Parse(initialValue)
            if initialSequence != ""
                countChoice.Choose(StrSplit(initialSequence, " ").Length)
        }
    }
    preview := g.AddEdit("w440 h36 ReadOnly", initialValue)
    status := g.AddText("w440 h54", "Click Record to begin. Invalid attempts reset automatically. Esc cancels.")
    startButton := g.AddButton("w124 h32", "Record")
    useButton := g.AddButton("x+8 w124 h32", "Use recording")
    cancelButton := g.AddButton("x+8 w124 h32", "Cancel")
    useButton.Enabled := false
    startButton.OnEvent("Click", UA_KeyRecorder_Start)
    useButton.OnEvent("Click", UA_KeyRecorder_Close.Bind(true))
    cancelButton.OnEvent("Click", UA_KeyRecorder_Close.Bind(false))
    g.OnEvent("Close", UA_KeyRecorder_Close.Bind(false))
    g.OnEvent("Escape", UA_KeyRecorder_Escape)
    UA_KeyRecorder := Map("gui", g, "owner", owner, "ownerHwnd", ownerHwnd,
        "mode", mode, "onAccept", onAccept, "preview", preview, "status", status,
        "start", startButton, "use", useButton, "count", countChoice, "hook", 0,
        "value", "", "pending", "", "pendingKey", "", "pressed", Map(),
        "steps", [], "last", 0, "needed", 1, "ownerDisabled", false,
        "down", Map(), "waitingRelease", false, "retryMessage", "", "baseKey", "", "combinedMods", "")
    try {
        if DllCall("IsWindowEnabled", "Ptr", ownerHwnd, "Int") {
            owner.Opt("+Disabled")
            UA_KeyRecorder["ownerDisabled"] := true
        }
        g.Show("AutoSize")
        Theme.ApplyControls(g)
        startButton.Focus()
    } catch as err {
        UA_KeyRecorder_Close(false)
        throw err
    }
    return true
}

UA_KeyRecorder_Start(*) {
    global UA_KeyRecorder
    if !UA_KeyRecorder_IsOpen()
        return
    session := UA_KeyRecorder
    if IsObject(session["hook"])
        return
    session["value"] := "", session["pending"] := "", session["pendingKey"] := ""
    session["pressed"] := Map(), session["steps"] := [], session["down"] := Map()
    session["waitingRelease"] := UA_Chord_ModifierDown()
    session["retryMessage"] := "Release held keys to begin."
    session["baseKey"] := "", session["combinedMods"] := ""
    session["needed"] := session["mode"] = "chord" ? session["count"].Value : 1
    session["last"] := A_TickCount
    session["preview"].Value := ""
    session["use"].Enabled := false
    session["start"].Enabled := false
    if IsObject(session["count"])
        session["count"].Enabled := false
    session["status"].Text := session["waitingRelease"] ? session["retryMessage"] : UA_KeyRecorder_Instructions(session)
    try {
        captureHook := InputHook("L0")
        captureHook.MinSendLevel := 1
        captureHook.KeyOpt("{All}", "NS")
        ; Keep modifier release and safety controls visible to Windows/AHK.
        ; F12 and ScrollLock remain available via manual entry where permitted.
        captureHook.KeyOpt("{LControl}{RControl}{LAlt}{RAlt}{LShift}{RShift}{LWin}{RWin}{ScrollLock}{F12}", "-S+V")
        captureHook.OnKeyDown := UA_KeyRecorder_Down
        captureHook.OnKeyUp := UA_KeyRecorder_Up
        captureHook.OnEnd := UA_KeyRecorder_HookEnded
        session["hook"] := captureHook
        captureHook.Start()
        SetTimer(UA_KeyRecorder_Tick, 40)
    } catch as err {
        UA_KeyRecorder_Stop("Could not start recording: " err.Message)
    }
}

UA_KeyRecorder_Matches(hook) {
    global UA_KeyRecorder
    return UA_KeyRecorder_IsOpen() && IsObject(UA_KeyRecorder["hook"])
        && ObjPtr(UA_KeyRecorder["hook"]) = ObjPtr(hook)
}

UA_KeyRecorder_Instructions(session) {
    return session["mode"] = "chord" ? "Press one letter/digit at a time, without modifiers. Esc cancels." : "Press one main key with any desired modifiers. Release all keys to finish. Esc cancels."
}

UA_KeyRecorder_UnionModifiers(previous, current) {
    combined := ""
    for symbol in ["^", "!", "+", "#"]
        if InStr(previous, symbol) || InStr(current, symbol)
            combined .= symbol
    return combined
}

UA_KeyRecorder_Preview(session) {
    if session["mode"] = "chord" {
        display := ""
        for step in session["steps"]
            display .= (display = "" ? "" : "  >  ") step
        if session["pending"] != ""
            display .= (display = "" ? "" : "  >  ") session["pending"]
        else if display != "" && session["steps"].Length < session["needed"]
            display .= " ..."
        session["preview"].Value := display
    } else {
        mods := session["baseKey"] = "" ? UA_KeyRecorder_Modifiers(session["pressed"]) : session["combinedMods"]
        session["preview"].Value := UA_Settings_Pretty(mods session["baseKey"])
    }
}

; Keep the same hook installed after invalid input. Drain all held keys before
; accepting another attempt so repeats and leftover modifier releases do not
; get recorded as a new combination.
UA_KeyRecorder_Retry(session, message) {
    session["pending"] := "", session["pendingKey"] := "", session["baseKey"] := "", session["combinedMods"] := ""
    session["steps"] := [], session["value"] := ""
    session["preview"].Value := ""
    session["use"].Enabled := false
    session["waitingRelease"] := true
    session["retryMessage"] := message
    session["last"] := A_TickCount
    session["status"].Text := message " Release all keys, then try again."
    UA_KeyRecorder_ReadyRetry(session)
}

UA_KeyRecorder_ReadyRetry(session) {
    if !session["waitingRelease"] || session["down"].Count || UA_Chord_ModifierDown()
        return false
    session["waitingRelease"] := false
    session["pressed"] := Map()
    session["last"] := A_TickCount
    session["status"].Text := session["retryMessage"] " Ready for another attempt."
    return true
}

UA_KeyRecorder_Down(hook, vk, sc) {
    global UA_KeyRecorder
    if !UA_KeyRecorder_Matches(hook)
        return
    session := UA_KeyRecorder
    if !WinActive("ahk_id " session["gui"].Hwnd) {
        UA_KeyRecorder_Stop("Recording cancelled: focus changed.")
        return
    }
    physicalKey := Format("{:02X}:{:03X}", vk, sc)
    if session["down"].Has(physicalKey)
        return
    modifier := UA_KeyRecorder_Modifier(vk)
    session["down"][physicalKey] := true
    if modifier != ""
        session["pressed"][physicalKey] := modifier
    mods := UA_KeyRecorder_Modifiers(session["pressed"])
    if vk = 0x1B && (mods = "" || session["mode"] = "chord" || session["waitingRelease"]) {
        UA_KeyRecorder_Stop("Recording cancelled.")
        return
    }
    if vk = 0x91 || vk = 0x7B {
        UA_KeyRecorder_Stop("Safety key: use manual entry for ScrollLock/F12 where permitted.")
        return
    }
    if session["waitingRelease"]
        return
    session["last"] := A_TickCount
    if modifier != "" {
        if session["mode"] = "chord" {
            UA_KeyRecorder_Retry(session, "Chord follow-ups use only letters/digits. Do not press the leader here.")
            return
        }
        if session["pendingKey"] != ""
            session["combinedMods"] := UA_KeyRecorder_UnionModifiers(session["combinedMods"], mods)
        else if session["steps"].Length {
            UA_KeyRecorder_Retry(session, "A modifier must overlap the main key, not follow its release.")
            return
        }
        UA_KeyRecorder_Preview(session)
        return
    }
    if session["steps"].Length >= session["needed"] {
        UA_KeyRecorder_Retry(session, "Only one main key is allowed in a shortcut.")
        return
    }
    if session["pendingKey"] != "" {
        UA_KeyRecorder_Retry(session, session["mode"] = "chord"
            ? "Release the first chord key before pressing the next."
            : "Use only one non-modifier key at a time.")
        return
    }
    if session["mode"] = "chord" {
        if mods != "" || !((vk >= 0x30 && vk <= 0x39) || (vk >= 0x41 && vk <= 0x5A)) {
            UA_KeyRecorder_Retry(session, "Chord keys must be unmodified letters A-Z or digits 0-9.")
            return
        }
        session["pending"] := Chr(vk)
    } else {
        try session["baseKey"] := UA_KeyRecorder_KeyName(vk, sc)
        catch as err {
            UA_KeyRecorder_Retry(session, err.Message)
            return
        }
        session["combinedMods"] := mods
    }
    session["pendingKey"] := physicalKey
    session["status"].Text := UA_KeyRecorder_Instructions(session)
    UA_KeyRecorder_Preview(session)
}

UA_KeyRecorder_Up(hook, vk, sc) {
    global UA_KeyRecorder
    if !UA_KeyRecorder_Matches(hook)
        return
    session := UA_KeyRecorder
    if !WinActive("ahk_id " session["gui"].Hwnd) {
        UA_KeyRecorder_Stop("Recording cancelled: focus changed.")
        return
    }
    physicalKey := Format("{:02X}:{:03X}", vk, sc)
    if session["down"].Has(physicalKey)
        session["down"].Delete(physicalKey)
    if session["pressed"].Has(physicalKey)
        session["pressed"].Delete(physicalKey)
    if session["waitingRelease"] {
        UA_KeyRecorder_ReadyRetry(session)
        return
    }
    if session["pendingKey"] = physicalKey {
        session["pendingKey"] := ""
        if session["mode"] != "chord" {
            try {
                session["pending"] := UA_Settings_Parse(session["combinedMods"] session["baseKey"])
                if session["mode"] = "leader"
                    UA_Chord_ValidateLeader(session["pending"])
            } catch as err {
                UA_KeyRecorder_Retry(session, err.Message)
                return
            }
        }
        session["steps"].Push(session["pending"])
        session["pending"] := ""
        session["last"] := A_TickCount
    }
    UA_KeyRecorder_Preview(session)
    if session["steps"].Length < session["needed"] || session["down"].Count
        return
    value := session["steps"][1]
    if session["mode"] = "chord" {
        for stepIndex, step in session["steps"]
            if stepIndex > 1
                value .= " " step
        value := UA_Chord_Parse(value)
    } else if session["mode"] = "send"
        value := UA_KeyRecorder_SendValue(value)
    else if session["mode"] != "chord"
        value := UA_Settings_Pretty(value)
    UA_KeyRecorder_Stop("Captured. Click Use recording to update the draft.", value)
}

UA_KeyRecorder_Tick() {
    global UA_KeyRecorder
    if !UA_KeyRecorder_IsOpen() || !IsObject(UA_KeyRecorder["hook"]) {
        SetTimer(UA_KeyRecorder_Tick, 0)
        return
    }
    session := UA_KeyRecorder
    if !WinActive("ahk_id " session["gui"].Hwnd)
        UA_KeyRecorder_Stop("Recording cancelled: focus changed.")
    else if A_IsSuspended
        UA_KeyRecorder_Stop("Recording cancelled: Unified Assist is suspended.")
    else if A_TickCount - session["last"] >= 10000
        UA_KeyRecorder_Stop("Recording timed out. Click Record to try again.")
    else if session["waitingRelease"]
        UA_KeyRecorder_ReadyRetry(session)
}

UA_KeyRecorder_HookEnded(hook) {
    if UA_KeyRecorder_Matches(hook)
        UA_KeyRecorder_Stop("Recording stopped.")
}

UA_KeyRecorder_Stop(message := "", value := "") {
    global UA_KeyRecorder
    SetTimer(UA_KeyRecorder_Tick, 0)
    if !UA_KeyRecorder_IsOpen()
        return
    session := UA_KeyRecorder
    captureHook := session["hook"]
    session["hook"] := 0
    if IsObject(captureHook) && captureHook.InProgress
        captureHook.Stop()
    session["value"] := value
    session["preview"].Value := value
    session["status"].Text := message
    session["start"].Enabled := true
    session["use"].Enabled := value != ""
    if IsObject(session["count"])
        session["count"].Enabled := true
}

UA_KeyRecorder_Escape(*) {
    global UA_KeyRecorder
    if !UA_KeyRecorder_IsOpen()
        return
    if IsObject(UA_KeyRecorder["hook"])
        UA_KeyRecorder_Stop("Recording cancelled.")
    else
        UA_KeyRecorder_Close(false)
}

UA_KeyRecorder_CancelOwner(ownerHwnd) {
    global UA_KeyRecorder
    if UA_KeyRecorder_IsOpen() && UA_KeyRecorder["ownerHwnd"] = ownerHwnd
        UA_KeyRecorder_Close(false)
}

UA_KeyRecorder_Close(accept := false, *) {
    global UA_KeyRecorder
    if !UA_KeyRecorder_IsOpen()
        return
    session := UA_KeyRecorder
    if accept && (session["value"] = "" || IsObject(session["hook"]))
        return
    acceptedValue := session["value"]
    hadFocus := WinActive("ahk_id " session["gui"].Hwnd)
    UA_KeyRecorder_Stop()
    UA_KeyRecorder := 0
    try session["gui"].Destroy()
    if DllCall("IsWindow", "Ptr", session["ownerHwnd"], "Int") {
        if session["ownerDisabled"]
            session["owner"].Opt("-Disabled")
        if hadFocus
            WinActivate("ahk_id " session["ownerHwnd"])
        if accept {
            try session["onAccept"].Call(acceptedValue)
            catch as err {
                UA_Diag_Record("Settings", "Accept recorded shortcut", err)
                MsgBox("Could not apply the recording: " err.Message, "Shortcut recording", "Icon!")
            }
        }
    }
}
