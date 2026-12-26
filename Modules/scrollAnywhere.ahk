; Scroll Anywhere: right-button drag, optional native horizontal wheel events.
; A gesture has one locked axis, one target window, and independent momentum.
class UA_SA_State {
    static Config := Map()
    static Gui := 0
    static Controls := Map()
    static HeldKey := ""
    static KeyArmed := false
    static Active := false
    static Dragging := false
    static Target := 0
    static Foreground := 0
    static Axis := "vertical"
    static Velocity := 0.0
    static Fraction := 0.0
    static LoadError := ""
}

UA_SA_Defaults() {
    return Map("verticalSpeed", 0.10, "horizontalSpeed", 0.10, "threshold", 12,
        "momentum", true, "deceleration", 0.35, "minVelocity", 0.8,
        "reverseVertical", false, "reverseHorizontal", false, "horizontalMode", "Vertical only",
        "switchKey", "Tab", "horizontalApps", "excel.exe; Adobe Premiere Pro.exe",
        "excludedApps", "chrome.exe; firefox.exe; vivaldi.exe")
}

UA_SA_Init() {
    UA_SA_State.Config := UA_SA_Defaults()
    try {
        saPath := UA_GetConfigPath("ScrollAnywhere.json")
        if FileExist(saPath) {
            saSaved := Json.parse(FileRead(saPath, "UTF-8"), false, true)
            if !(saSaved is Map)
                throw ValueError("Invalid Scroll Anywhere settings.")
            saDefaults := UA_SA_Defaults()
            for saField, saValue in saSaved
                if saDefaults.Has(saField)
                    saDefaults[saField] := saValue
            UA_SA_State.Config := UA_SA_Validate(saDefaults)
        }
    } catch as err {
        UA_SA_State.LoadError := err.Message
        UA_Diag_Record("Scroll Anywhere", "Load options", err)
    }
}

UA_SA_Validate(saOptions) {
    saResult := UA_SA_Defaults()
    for saField, saRange in Map("verticalSpeed", [0.01, 1], "horizontalSpeed", [0.01, 1],
        "threshold", [2, 100], "deceleration", [0.05, 10], "minVelocity", [0.1, 30]) {
        saValue := Trim(saOptions[saField])
        if !IsNumber(saValue) || Number(saValue) < saRange[1] || Number(saValue) > saRange[2]
            throw ValueError(saField " must be between " saRange[1] " and " saRange[2] ".")
        if saField = "threshold" && Mod(Number(saValue), 1)
            throw ValueError("Drag threshold must be a whole number.")
        saResult[saField] := Number(saValue)
    }
    for saField in ["momentum", "reverseVertical", "reverseHorizontal"]
        saResult[saField] := !!saOptions[saField]
    saMode := saOptions["horizontalMode"], saKey := saOptions["switchKey"]
    if !InStr("|Vertical only|Per-app automatic|Hold key|Combined|", "|" saMode "|") || saMode = ""
        throw ValueError("Choose a horizontal scrolling mode.")
    if saKey != "Tab" && saKey != "SC029"
        throw ValueError("Choose Tab or the grave/accent key.")
    saResult["horizontalMode"] := saMode, saResult["switchKey"] := saKey
    for saField in ["horizontalApps", "excludedApps"] {
        saResult[saField] := UA_SA_NormalizeApps(saOptions[saField])
    }
    return saResult
}

UA_SA_NormalizeApps(saText) {
    saResult := "", saSeen := Map()
    for saItem in StrSplit(StrReplace(StrReplace(saText, ",", ";"), Chr(10), ";"), ";") {
        saExe := Trim(saItem, " " Chr(9) Chr(13))
        if saExe = ""
            continue
        if !RegExMatch(saExe, "i)^[^\\/:*?<>|\x22\x00-\x1F]+\.exe$")
            throw ValueError("Enter executable names, not paths: " saExe)
        saLower := StrLower(saExe)
        if !saSeen.Has(saLower) {
            saSeen[saLower] := true
            saResult .= (saResult = "" ? "" : "; ") saExe
        }
    }
    return saResult
}

UA_SA_InApps(saExe, saList) {
    for saItem in StrSplit(saList, ";")
        if saExe != "" && StrLower(Trim(saItem)) = StrLower(saExe)
            return true
    return false
}

UA_SA_MouseWindow() {
    MouseGetPos(, , &saHwnd)
    return saHwnd
}

UA_SA_Exe(saHwnd) {
    if saHwnd {
        try return WinGetProcessName("ahk_id " saHwnd)
    }
    return ""
}

UA_SA_Eligible() {
    if !UA_ModuleEnabled("Scroll Anywhere") || !UA_SA_State.Config.Count
        return false
    if UA_Pie_IsVisible()
        return true
    if UA_QN_MouseOverNote()
        return false
    saExcluded := UA_SA_State.Config["excludedApps"]
    return !UA_SA_InApps(UA_SA_Exe(WinExist("A")), saExcluded)
        && !UA_SA_InApps(UA_SA_Exe(UA_SA_MouseWindow()), saExcluded)
}

UA_SA_ModifierDown() {
    return GetKeyState("Ctrl", "P") || GetKeyState("Shift", "P")
        || GetKeyState("Alt", "P") || GetKeyState("LWin", "P") || GetKeyState("RWin", "P")
}

UA_SA_TargetValid() {
    return UA_ModuleEnabled("Scroll Anywhere") && UA_SA_State.Target
        && WinExist("ahk_id " UA_SA_State.Target)
        && UA_SA_MouseWindow() = UA_SA_State.Target
        && WinExist("A") = UA_SA_State.Foreground
        && !UA_Pie_IsVisible() && !UA_QN_MouseOverNote()
}

UA_SA_Automatic(saMode, saExe, saOptions) {
    return (saMode = "Per-app automatic" || saMode = "Combined")
        && UA_SA_InApps(saExe, saOptions["horizontalApps"])
}

UA_SA_HoldEnabled(saMode) => saMode = "Hold key" || saMode = "Combined"

; A switch key is intercepted only once a drag has actually begun.
; Keep swallowing its repeats and paired release even if the mouse is
; released first. A key held before dragging is not captured.
UA_SA_CaptureSwitch(saKey) {
    if UA_SA_State.HeldKey = saKey
        return true
    return UA_SA_State.Active && UA_SA_State.Dragging
        && UA_SA_State.Config["switchKey"] = saKey
        && UA_SA_HoldEnabled(UA_SA_State.Config["horizontalMode"])
        && UA_SA_State.KeyArmed && !UA_SA_ModifierDown() && UA_SA_TargetValid()
}

UA_SA_KeyDown(saKey) {
    UA_SA_State.HeldKey := saKey
}

UA_SA_KeyUp(saKey) {
    if UA_SA_State.HeldKey = saKey
        UA_SA_State.HeldKey := ""
}

#HotIf UA_SA_Eligible()
$RButton::UA_SA_Drag()
#HotIf UA_SA_CaptureSwitch("Tab")
$*Tab::UA_SA_KeyDown("Tab")
#HotIf UA_SA_State.HeldKey = "Tab"
$*Tab Up::UA_SA_KeyUp("Tab")
#HotIf UA_SA_CaptureSwitch("SC029")
$*SC029::UA_SA_KeyDown("SC029")
#HotIf UA_SA_State.HeldKey = "SC029"
$*SC029 Up::UA_SA_KeyUp("SC029")
#HotIf

UA_SA_Drag() {
    if UA_Pie_IsVisible() {
        UA_Pie_Hide()
        return
    }
    if UA_SA_State.Active
        return
    UA_SA_StopInertia()
    saOptions := UA_SA_State.Config
    saMode := saOptions["horizontalMode"]
    saOldCoord := A_CoordModeMouse
    CoordMode("Mouse", "Screen")
    MouseGetPos(&saStartX, &saStartY, &saTarget)
    UA_SA_State.Target := saTarget, UA_SA_State.Foreground := WinExist("A")
    saPrevX := saStartX, saPrevY := saStartY
    saAuto := UA_SA_Automatic(saMode, UA_SA_Exe(saTarget), saOptions)
    saBaseAxis := "vertical", saCancelled := false
    UA_SA_State.Active := true, UA_SA_State.Dragging := false
    UA_SA_State.KeyArmed := false
    if UA_SA_State.HeldKey != "" && !GetKeyState(UA_SA_State.HeldKey, "P")
        UA_SA_State.HeldKey := ""
    UA_SA_State.Axis := "vertical"
    try {
        while GetKeyState("RButton", "P") {
            if !UA_SA_TargetValid() {
                saCancelled := true
                break
            }
            MouseGetPos(&saX, &saY)
            saDX := saX - saPrevX, saDY := saY - saPrevY
            if !UA_SA_State.Dragging {
                saTravelX := Abs(saX - saStartX), saTravelY := Abs(saY - saStartY)
                ; Preserve the original two-axis movement threshold; only the
                ; enabled horizontal modes can emit horizontal wheel events.
                if Max(saTravelX, saTravelY) >= saOptions["threshold"] {
                    UA_TS_DismissSuggestion()
                    UA_SA_State.Dragging := true
                    UA_SA_State.KeyArmed := !GetKeyState(saOptions["switchKey"], "P")
                    saBaseAxis := saAuto && saTravelX > saTravelY ? "horizontal" : "vertical"
                    UA_SA_State.Axis := saBaseAxis
                    saDX := 0, saDY := 0
                }
            }
            if UA_SA_State.Dragging {
                if !UA_SA_State.KeyArmed && !GetKeyState(saOptions["switchKey"], "P")
                    UA_SA_State.KeyArmed := true
                saAxis := UA_SA_HoldEnabled(saMode) && UA_SA_State.KeyArmed && UA_SA_State.HeldKey = saOptions["switchKey"]
                    ? "horizontal" : saBaseAxis
                if saAxis != UA_SA_State.Axis || UA_SA_ModifierDown() {
                    ; Never transfer residual vertical motion to horizontal,
                    ; and never send Ctrl/Shift/Alt/Win wheel combinations.
                    UA_SA_State.Axis := saAxis
                    UA_SA_State.Velocity := 0.0, UA_SA_State.Fraction := 0.0
                } else {
                    saDelta := saAxis = "horizontal" ? saDX : saDY
                    UA_SA_State.Velocity := saDelta * 0.3 + UA_SA_State.Velocity * 0.7
                    UA_SA_Emit(saDelta, saOptions)
                }
            }
            saPrevX := saX, saPrevY := saY
            Sleep(10)
        }
        if !saCancelled && UA_SA_TargetValid() {
            if UA_SA_State.Dragging {
                if saOptions["momentum"] && !UA_SA_ModifierDown()
                    && Abs(UA_SA_State.Velocity) > saOptions["minVelocity"]
                    SetTimer(UA_SA_Inertia, 15)
            } else
                Send("{RButton}")
        }
    } finally {
        UA_SA_State.Active := false, UA_SA_State.Dragging := false, UA_SA_State.KeyArmed := false
        CoordMode("Mouse", saOldCoord)
    }
}

UA_SA_Emit(saDelta, saOptions) {
    saHorizontal := UA_SA_State.Axis = "horizontal"
    saSpeed := saOptions[saHorizontal ? "horizontalSpeed" : "verticalSpeed"]
    saReverse := saOptions[saHorizontal ? "reverseHorizontal" : "reverseVertical"]
    UA_SA_State.Fraction += saDelta * saSpeed * (saReverse ? -1 : 1)
    saTicks := UA_SA_State.Fraction > 0 ? Floor(UA_SA_State.Fraction) : Ceil(UA_SA_State.Fraction)
    if !saTicks
        return
    UA_SA_State.Fraction -= saTicks
    ; Bound bursts when Windows reports an unusually large pointer delta.
    saCount := Min(Abs(saTicks), 20)
    saDirection := saHorizontal ? (saTicks > 0 ? "WheelRight" : "WheelLeft")
        : (saTicks > 0 ? "WheelDown" : "WheelUp")
    Click(saDirection " " saCount)
}

UA_SA_Inertia() {
    saOptions := UA_SA_State.Config
    if UA_SA_State.Active || !UA_SA_TargetValid() || UA_SA_ModifierDown()
        || GetKeyState("RButton", "P") || !saOptions["momentum"]
        return UA_SA_StopInertia()
    saVelocity := UA_SA_State.Velocity, saDecel := saOptions["deceleration"]
    if Abs(saVelocity) <= saDecel
        return UA_SA_StopInertia()
    UA_SA_State.Velocity := saVelocity + (saVelocity > 0 ? -saDecel : saDecel)
    UA_SA_Emit(UA_SA_State.Velocity, saOptions)
}

UA_SA_StopInertia() {
    SetTimer(UA_SA_Inertia, 0)
    UA_SA_State.Velocity := 0.0, UA_SA_State.Fraction := 0.0
}

UA_ScrollAnywhere_Disable(*) {
    UA_SA_StopInertia()
    ; If a drag is active, invalidate its target so the loop exits safely.
    UA_SA_State.Target := 0
}

UA_SA_Show(*) {
    if IsObject(UA_SA_State.Gui) {
        UA_SA_State.Gui.Show()
        return
    }
    g := UA_SA_State.Gui := Gui(, "Scroll Anywhere")
    Theme.ApplyWindow(g)
    g.MarginX := 14, g.MarginY := 12
    g.SetFont("s10 c" Theme.Get("TextPrimary"))
    g.Add("Text", "xm w610", "Hold the right mouse button and drag. A short click opens the normal context menu.")
    g.Add("Text", "xm y+14 w610", "Scrolling")
    c := UA_SA_State.Controls := Map()
    g.Add("Text", "xm y+8 w195", "Vertical speed")
    g.Add("Text", "x+10 w195", "Horizontal speed")
    g.Add("Text", "x+10 w195", "Drag threshold (px)")
    c["verticalSpeed"] := g.Add("Edit", "xm y+5 w195")
    c["horizontalSpeed"] := g.Add("Edit", "x+10 w195")
    c["threshold"] := g.Add("Edit", "x+10 w195 Number")
    c["reverseVertical"] := g.Add("Checkbox", "xm y+10 w285", "Reverse vertical scrolling")
    c["reverseHorizontal"] := g.Add("Checkbox", "x+10 w285", "Reverse horizontal scrolling")
    c["momentum"] := g.Add("Checkbox", "xm y+14 w610", "Enable momentum scrolling")
    g.Add("Text", "xm y+8 w300", "Momentum deceleration")
    g.Add("Text", "x+10 w300", "Minimum release velocity")
    c["deceleration"] := g.Add("Edit", "xm y+5 w300")
    c["minVelocity"] := g.Add("Edit", "x+10 w300")
    g.Add("Text", "xm y+14 w610", "Horizontal scrolling")
    c["horizontalMode"] := g.Add("DropDownList", "xm y+5 w300", ["Vertical only", "Per-app automatic", "Hold key", "Combined"])
    c["switchKey"] := g.Add("DropDownList", "x+10 w300", ["Tab", "Grave / accent key (SC029)"])
    c["horizontalMode"].OnEvent("Change", UA_SA_UpdateControls)
    c["hint"] := g.Add("Text", "xm y+7 w610 h38 c" Theme.Get("TextSecondary"), "")
    g.Add("Text", "xm y+8 w610", "Applications with automatic horizontal scrolling (executable names)")
    c["horizontalApps"] := g.Add("Edit", "xm y+5 w610 h54 Multi")
    g.Add("Text", "xm y+10 w610", "Excluded applications (executable names; separated by semicolons or new lines)")
    c["excludedApps"] := g.Add("Edit", "xm y+5 w610 h54 Multi")
    g.Add("Button", "xm y+12 w145 h30", "Save options").OnEvent("Click", UA_SA_Save)
    g.Add("Button", "x+10 w145 h30", "Restore defaults").OnEvent("Click", UA_SA_Reset)
    g.Add("Button", "x+10 w110 h30", "Close").OnEvent("Click", UA_SA_Close)
    c["status"] := g.Add("Text", "xm y+8 w610 h38 c" Theme.Get("TextSecondary"), "")
    g.OnEvent("Close", UA_SA_Close), g.OnEvent("Escape", UA_SA_Close)
    UA_SA_Fill(UA_SA_State.Config)
    if UA_SA_State.LoadError != ""
        c["status"].Value := "Settings could not be read: " UA_SA_State.LoadError ". Saving replaces the invalid file."
    g.Show("AutoSize")
    Theme.ApplyControls(g)
}

UA_SA_Fill(saOptions) {
    c := UA_SA_State.Controls
    ; Format decimal inputs for display rather than exposing floating-point artifacts.
    for saField in ["verticalSpeed", "horizontalSpeed", "deceleration", "minVelocity"]
        c[saField].Value := Format("{:.2f}", saOptions[saField])
    for saField in ["threshold", "reverseVertical", "reverseHorizontal", "momentum", "horizontalApps", "excludedApps"]
        c[saField].Value := saOptions[saField]
    c["horizontalMode"].Choose(saOptions["horizontalMode"])
    c["switchKey"].Choose(saOptions["switchKey"] = "Tab" ? 1 : 2)
    UA_SA_UpdateControls()
}

UA_SA_UpdateControls(*) {
    c := UA_SA_State.Controls, saMode := c["horizontalMode"].Text
    c["switchKey"].Enabled := UA_SA_HoldEnabled(saMode)
    c["horizontalApps"].Enabled := saMode = "Per-app automatic" || saMode = "Combined"
    c["horizontalSpeed"].Enabled := saMode != "Vertical only"
    c["reverseHorizontal"].Enabled := saMode != "Vertical only"
    c["hint"].Value := saMode = "Vertical only" ? "Horizontal scrolling is off."
        : saMode = "Per-app automatic" ? "In listed apps, the initial dominant drag direction locks the axis."
        : saMode = "Hold key" ? "Start a drag, then hold the switch key and move left/right. Release it to return to vertical."
        : "Listed apps use automatic axis lock. Hold the switch key during a drag to force horizontal scrolling."
}

UA_SA_Save(*) {
    c := UA_SA_State.Controls, saDraft := Map()
    try {
        for saField in ["verticalSpeed", "horizontalSpeed", "threshold", "deceleration", "minVelocity",
            "reverseVertical", "reverseHorizontal", "momentum", "horizontalApps", "excludedApps"]
            saDraft[saField] := c[saField].Value
        saDraft["horizontalMode"] := c["horizontalMode"].Text
        saDraft["switchKey"] := c["switchKey"].Value = 1 ? "Tab" : "SC029"
        saOptions := UA_SA_Validate(saDraft)
        if UA_SA_State.LoadError != "" && MsgBox("Replace the invalid Scroll Anywhere settings file?", "Scroll Anywhere", "YesNo Icon?") != "Yes"
            return
        UA_Config_Write(UA_GetConfigPath("ScrollAnywhere.json"), saOptions)
        UA_ScrollAnywhere_Disable()
        UA_SA_State.Config := saOptions, UA_SA_State.LoadError := ""
        UA_SA_Fill(saOptions)
        c["status"].Value := "Saved. Changes apply to the next drag."
    } catch as err {
        c["status"].Value := err.Message
    }
}

UA_SA_Reset(*) {
    UA_SA_Fill(UA_SA_Defaults())
    UA_SA_State.Controls["status"].Value := "Defaults loaded. Save options to apply."
}

UA_SA_Close(*) {
    g := UA_SA_State.Gui
    UA_SA_State.Gui := 0, UA_SA_State.Controls := Map()
    if IsObject(g)
        g.Destroy()
}
