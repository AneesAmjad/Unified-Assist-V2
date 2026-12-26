; Optional gentle mouse nudges after physical inactivity. No clicks or keys.
global UA_Idle_Config := Map("active", false, "idleSeconds", 60, "intervalSeconds", 30, "distance", 1)
global UA_Idle_Ready := false
global UA_Idle_Error := ""
global UA_Idle_LastPulse := 0
global UA_Idle_Gui := 0
global UA_Idle_Controls := Map()
; Last physical-input timestamp when the display was deliberately turned off.
; Synthetic cursor nudges must not reactivate the display.
global UA_Idle_DisplayOffInputStamp := -1

UA_Idle_Validate(config) {
    if !(config is Map)
        throw Error("Invalid idle mouse settings.")
    for key, bounds in Map("idleSeconds", [1, 3600], "intervalSeconds", [5, 3600], "distance", [1, 10]) {
        value := config.Get(key, "")
        if !IsInteger(value) || value < bounds[1] || value > bounds[2]
            throw Error(key " must be an integer from " bounds[1] " to " bounds[2] ".")
    }
    return Map("active", !!config.Get("active", false), "idleSeconds", config["idleSeconds"] + 0,
        "intervalSeconds", config["intervalSeconds"] + 0, "distance", config["distance"] + 0)
}

UA_Idle_Init(*) {
    global UA_Idle_Ready, UA_Idle_Config, UA_Idle_Error
    if !UA_Idle_Ready {
        UA_Idle_Ready := true
        path := UA_GetConfigPath("IdleMouse.json")
        if FileExist(path) {
            try UA_Idle_Config := UA_Idle_Validate(Json.parse(FileRead(path, "UTF-8"), false, true))
            catch as err {
                UA_Idle_Error := err.Message
                UA_Diag_Record("Idle Mouse", "Load settings", err)
            }
        }
        ; Physical idle measurements require both native AHK input hooks.
        InstallKeybdHook(), InstallMouseHook()
    }
    UA_Idle_Enable()
}

UA_Idle_Enable(*) {
    if !UA_Idle_Ready {
        UA_Idle_Init()
        return
    }
    SetTimer(UA_Idle_Tick, UA_ModuleEnabled("Idle Mouse") ? 1000 : 0)
}

UA_Idle_Disable(*) {
    global UA_Idle_LastPulse
    SetTimer(UA_Idle_Tick, 0), UA_Idle_LastPulse := 0
    UA_Idle_Refresh()
}

UA_Idle_Save(config) {
    global UA_Idle_Config, UA_Idle_Error, UA_Idle_LastPulse
    if UA_Idle_Error != ""
        throw Error("Fix IdleMouse.json before saving: " UA_Idle_Error)
    normalized := UA_Idle_Validate(config)
    path := UA_GetConfigPath("IdleMouse.json"), temporary := path ".tmp"
    try {
        if FileExist(temporary)
            FileDelete(temporary)
        FileAppend(Json.stringify(normalized), temporary, "UTF-8")
        FileMove(temporary, path, true)
        UA_Idle_Config := normalized, UA_Idle_LastPulse := 0
    } catch as err {
        try FileDelete(temporary)
        throw err
    }
    UA_Idle_Refresh()
}

UA_Idle_Toggle(*) {
    global UA_Idle_Config
    if !UA_ModuleEnabled("Idle Mouse")
        return false
    UA_Idle_Init()
    config := UA_Idle_Config.Clone(), config["active"] := !config["active"]
    UA_Idle_Save(config)
    TrayTip(config["active"] ? "Idle mouse movement enabled." : "Idle mouse movement stopped.", "Unified Assist")
    return config["active"]
}

UA_Idle_DefaultDesktop() {
    desktop := DllCall("OpenInputDesktop", "UInt", 0, "Int", false, "UInt", 1, "Ptr")
    if !desktop
        return false
    try {
        name := Buffer(512, 0), needed := 0
        return DllCall("GetUserObjectInformationW", "Ptr", desktop, "Int", 2, "Ptr", name,
            "UInt", name.Size, "UInt*", &needed) && StrLower(StrGet(name, "UTF-16")) = "default"
    } finally DllCall("CloseDesktop", "Ptr", desktop)
}

; Use A_TimeIdlePhysical, which ignores synthetic SendInput movement, so
; the user can wake the monitor normally while our idle automation stays quiet.
UA_Idle_PauseForDisplayOff() {
    global UA_Idle_DisplayOffInputStamp, UA_Idle_LastPulse
    UA_Idle_DisplayOffInputStamp := A_TickCount - A_TimeIdlePhysical
    UA_Idle_LastPulse := 0
}

UA_Idle_ResumeAfterDisplayOff() {
    global UA_Idle_DisplayOffInputStamp
    UA_Idle_DisplayOffInputStamp := -1
}

UA_Idle_DisplayOffGuardActive(physicalIdleMs, now) {
    global UA_Idle_DisplayOffInputStamp
    if UA_Idle_DisplayOffInputStamp < 0
        return false
    ; The physical last-input instant advances only on a real event.
    ; A 100-ms tolerance accounts for clock/sample granularity.
    if now - physicalIdleMs > UA_Idle_DisplayOffInputStamp + 100 {
        UA_Idle_DisplayOffInputStamp := -1
        return false
    }
    return true
}

UA_Idle_ShouldPulse(idleMs, now, locked := false) {
    global UA_Idle_Config, UA_Idle_LastPulse, UA_Idle_Error
    return UA_ModuleEnabled("Idle Mouse") && UA_Idle_Error = "" && UA_Idle_Config["active"] && !locked && !A_IsSuspended
        && !UA_Idle_DisplayOffGuardActive(idleMs, now)
        && idleMs >= UA_Idle_Config["idleSeconds"] * 1000
        && (!UA_Idle_LastPulse || now - UA_Idle_LastPulse >= UA_Idle_Config["intervalSeconds"] * 1000)
}

UA_Idle_Packet(x, y, distance, left, top, width, height) {
    stride := A_PtrSize = 8 ? 40 : 28, offset := A_PtrSize = 8 ? 8 : 4
    extra := A_PtrSize = 8 ? 32 : 24
    inputs := Buffer(stride * 2, 0)
    loop 2 {
        start := (A_Index - 1) * stride
        NumPut("UInt", 0, inputs, start) ; INPUT_MOUSE
        targetX := x + (A_Index = 1 ? distance : 0)
        normalizedX := Min(65535, Max(0, Floor((targetX - left + 0.5) * 65536 / width)))
        normalizedY := Min(65535, Max(0, Floor((y - top + 0.5) * 65536 / height)))
        NumPut("Int", normalizedX, "Int", normalizedY, inputs, start + offset)
        NumPut("UInt", 0xE001, inputs, start + offset + 12) ; ABSOLUTE | VIRTUALDESK | NOCOALESCE | MOVE
        NumPut("UPtr", 0xFFC3D44D, inputs, start + extra) ; AHK SendLevel(0)
    }
    return Map("buffer", inputs, "stride", stride)
}

UA_Idle_Pulse() {
    global UA_Idle_Config
    point := Buffer(8, 0)
    if !DllCall("GetCursorPos", "Ptr", point)
        return false
    x := NumGet(point, 0, "Int"), y := NumGet(point, 4, "Int")
    distance := UA_Idle_Direction(x, y) * UA_Idle_Config["distance"]
    ; One serial input batch nudges inward and back, preserving user type-ahead.
    packet := UA_Idle_Packet(x, y, distance, SysGet(76), SysGet(77), SysGet(78), SysGet(79))
    return DllCall("SendInput", "UInt", 2, "Ptr", packet["buffer"], "Int", packet["stride"], "UInt") = 2
}

UA_Idle_Direction(x, y) {
    ; Use the actual monitor under the cursor, not the virtual desktop midpoint.
    ; This prevents nudging into a gap/edge and drifting on the return movement.
    loop MonitorGetCount() {
        MonitorGet(A_Index, &left, &top, &right, &bottom)
        if x >= left && x < right && y >= top && y < bottom
            return x >= (left + right) // 2 ? -1 : 1
    }
    return -1
}

UA_Idle_Tick() {
    global UA_Idle_LastPulse, UA_Idle_Config
    if A_TimeIdlePhysical < UA_Idle_Config["idleSeconds"] * 1000
        UA_Idle_LastPulse := 0
    if UA_Idle_ShouldPulse(A_TimeIdlePhysical, A_TickCount, UA_IL_IsLocked()) && UA_Idle_DefaultDesktop() {
        for button in ["LButton", "RButton", "MButton", "XButton1", "XButton2", "Ctrl", "Alt", "Shift", "LWin", "RWin"]
            if GetKeyState(button, "P")
                return
        if UA_Idle_Pulse()
            UA_Idle_LastPulse := A_TickCount
    }
    UA_Idle_Refresh()
}

UA_Idle_Show(*) {
    global UA_Idle_Gui, UA_Idle_Controls, UA_Idle_Config
    UA_Idle_Init(), UA_Idle_Close()
    g := UA_Idle_Gui := Gui(, "Idle Mouse")
    Theme.ApplyWindow(g), UA_Idle_Controls := Map()
    g.Add("Text", "xm w470 h42", "Gently moves the mouse and returns it after physical inactivity. Resumes waiting when you type or move the mouse. No clicks or keystrokes.")
    UA_Idle_Controls["Active"] := g.Add("CheckBox", "xm y+12", "Enable idle mouse movement (remember after restart)")
    UA_Idle_Controls["Active"].Value := UA_Idle_Config["active"]
    style := " c" Theme.Get("TextPrimary") " Background" Theme.Get("Input")
    for field in [["idleSeconds", "Start after idle (seconds)"], ["intervalSeconds", "Repeat every (seconds)"], ["distance", "Nudge distance (1-10 pixels)"]] {
        key := field[1]
        g.Add("Text", "xm y+10 w290 h26", field[2])
        UA_Idle_Controls[key] := g.Add("Edit", "x+12 w130 h26" style, UA_Idle_Config[key])
    }
    g.Add("Button", "xm y+14 w150 h32", "Save options").OnEvent("Click", UA_Idle_SaveEditor)
    g.Add("Button", "x+10 w150 h32", "Close").OnEvent("Click", UA_Idle_Close)
    UA_Idle_Controls["Status"] := g.Add("Text", "xm y+12 w470 h44")
    g.OnEvent("Close", UA_Idle_Close), g.OnEvent("Escape", UA_Idle_Close)
    UA_Idle_Refresh(), Theme.ApplyControls(g), g.Show()
}

UA_Idle_SaveEditor(*) {
    global UA_Idle_Controls
    try {
        UA_Idle_Save(Map("active", UA_Idle_Controls["Active"].Value, "idleSeconds", UA_Idle_Controls["idleSeconds"].Value,
            "intervalSeconds", UA_Idle_Controls["intervalSeconds"].Value, "distance", UA_Idle_Controls["distance"].Value))
    } catch as err
        UA_Idle_Controls["Status"].Value := err.Message
}

UA_Idle_Refresh() {
    global UA_Idle_Controls, UA_Idle_Config, UA_Idle_Error
    if !UA_Idle_Controls.Has("Status")
        return
    state := !UA_ModuleEnabled("Idle Mouse") ? "Module disabled" : !UA_Idle_Config["active"] ? "Off" : UA_IL_IsLocked() ? "Paused while input is locked" : "On — waiting for physical inactivity"
    UA_Idle_Controls["Status"].Value := UA_Idle_Error != "" ? UA_Idle_Error : state "`nSettings: Documents\UnifiedAssist\IdleMouse.json"
}

UA_Idle_Close(*) {
    global UA_Idle_Gui, UA_Idle_Controls
    if IsObject(UA_Idle_Gui)
        UA_Idle_Gui.Destroy()
    UA_Idle_Gui := 0, UA_Idle_Controls := Map()
}
