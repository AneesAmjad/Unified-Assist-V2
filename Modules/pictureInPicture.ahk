; Picture in Picture: native browser PiP full-screen toggle and contextual sizing.
; Hotkeys live in the shared shortcut registry (MButton / F in the PiP context,
; plus an optional global shortcut and action palette entries).

class UA_PiP_State {
    static Config := Map()
    static Loaded := false
    static LoadError := ""
    static Saved := Map()            ; HWND -> saved geometry + identity while expanded
    static ExitRegistered := false
    static OptionsGui := 0
    static Controls := Map()
}

UA_PiP_DefaultConfig() {
    return Map(
        "browsers", "chrome.exe; vivaldi.exe; msedge.exe; firefox.exe; brave.exe",
        "autoResize", true,
        "largePercent", 36,
        "smallPercent", 18,
        "margin", 16,
        "largeApps", "Code.exe"
    )
}

UA_PiP_NormalizeExes(value, fieldName, allowEmpty := false) {
    result := "", seen := Map()
    for item in StrSplit(StrReplace(StrReplace(String(value), ",", ";"), Chr(10), ";"), ";") {
        exe := Trim(item, " " Chr(9) Chr(13))
        if exe = ""
            continue
        if !RegExMatch(exe, "i)^[^\\/:*?<>|\x22\x00-\x1F]+\.exe$")
            throw ValueError(fieldName ": enter executable names ending in .exe, separated by semicolons.")
        key := StrLower(exe)
        if !seen.Has(key) {
            seen[key] := true
            result .= (result = "" ? "" : "; ") exe
        }
    }
    if result = "" && !allowEmpty
        throw ValueError(fieldName " must include at least one executable name.")
    return result
}

UA_PiP_ValidateConfig(options) {
    if !(options is Map)
        throw ValueError("Picture in Picture options must be an object.")
    cfg := UA_PiP_DefaultConfig()
    for field, value in options
        if cfg.Has(field)
            cfg[field] := value
    for field in ["largePercent", "smallPercent"] {
        value := Trim(String(cfg[field]))
        if !IsNumber(value)
            throw ValueError(field " must be a number.")
        num := Number(value)
        if Mod(num, 1) || num < 5 || num > 80
            throw ValueError(field " must be a whole number between 5 and 80.")
        cfg[field] := Integer(num)
    }
    if cfg["largePercent"] < cfg["smallPercent"]
        throw ValueError("Large PiP size must be at least the small PiP size.")
    margin := Trim(String(cfg["margin"]))
    if !IsNumber(margin)
        throw ValueError("margin must be a number.")
    marginNum := Number(margin)
    if Mod(marginNum, 1) || marginNum < 0 || marginNum > 200
        throw ValueError("margin must be a whole number between 0 and 200.")
    cfg["margin"] := Integer(marginNum)
    autoResize := cfg["autoResize"]
    if autoResize is String
        autoResize := !(StrLower(Trim(autoResize)) = "0" || StrLower(Trim(autoResize)) = "false")
    cfg["autoResize"] := !!autoResize
    cfg["browsers"] := UA_PiP_NormalizeExes(cfg["browsers"], "Browsers", false)
    cfg["largeApps"] := UA_PiP_NormalizeExes(cfg["largeApps"], "Large apps", true)
    return cfg
}

UA_PiP_BrowserList(list) {
    exes := [], seen := Map()
    for item in StrSplit(String(list), ";") {
        exe := Trim(item, " " Chr(9) Chr(13))
        if exe = ""
            continue
        key := StrLower(exe)
        if !seen.Has(key) {
            seen[key] := true
            exes.Push(exe)
        }
    }
    return exes
}

UA_PiP_ExeInList(exe, list) {
    if exe = ""
        return false
    for item in StrSplit(String(list), ";")
        if Trim(item) != "" && StrLower(Trim(item)) = StrLower(exe)
            return true
    return false
}

UA_PiP_IsPiPTitle(title) {
    return !!RegExMatch(title, "i)Picture[- ]in[- ]Picture")
}

; Pure geometry helper shared with the regression tests.
UA_PiP_ComputeRect(workLeft, workTop, workRight, workBottom, percent, margin) {
    workW := workRight - workLeft, workH := workBottom - workTop
    if workW <= 0 || workH <= 0
        return Map("x", workLeft, "y", workTop, "w", 1, "h", 1)
    margin := Max(0, Integer(margin))
    w := Round(workW * percent / 100)
    h := Round(w * 9 / 16)
    maxW := Max(1, workW - margin * 2)
    maxH := Max(1, workH - margin * 2)
    if w > maxW {
        w := maxW
        h := Round(w * 9 / 16)
    }
    if h > maxH {
        h := maxH
        w := Round(h * 16 / 9)
    }
    w := Max(1, w), h := Max(1, h)
    x := Max(workLeft, workRight - w - margin)
    y := Max(workTop, workBottom - h - margin)
    return Map("x", x, "y", y, "w", w, "h", h)
}

UA_PiP_LoadConfig() {
    if UA_PiP_State.Loaded
        return UA_PiP_State.Config
    UA_PiP_State.Loaded := true
    UA_PiP_State.Config := UA_PiP_DefaultConfig()
    try {
        path := UA_GetConfigPath("PictureInPicture.json")
        if FileExist(path) {
            saved := Json.parse(FileRead(path, "UTF-8"), false, true)
            UA_PiP_State.Config := UA_PiP_ValidateConfig(saved)
        }
    } catch as err {
        UA_PiP_State.LoadError := err.Message
        UA_PiP_State.Config := UA_PiP_DefaultConfig()
        UA_Diag_Record("Picture in Picture", "Load options", err)
    }
    return UA_PiP_State.Config
}

UA_PiP_Config() {
    if !UA_PiP_State.Loaded
        UA_PiP_LoadConfig()
    return UA_PiP_State.Config
}

UA_PiP_Init() {
    UA_PiP_LoadConfig()
    if UA_ModuleEnabled("Picture in Picture")
        UA_PiP_Enable()
}

UA_PiP_Enable(*) {
    UA_PiP_Config()
    if !UA_PiP_State.ExitRegistered {
        OnExit(UA_PiP_OnExit)
        UA_PiP_State.ExitRegistered := true
    }
    SetTimer(UA_PiP_Sync, 1500)
    return true
}

UA_PiP_Disable(*) {
    SetTimer(UA_PiP_Sync, 0)
    UA_PiP_RestoreAll()
}

UA_PiP_OnExit(*) {
    SetTimer(UA_PiP_Sync, 0)
    UA_PiP_RestoreAll()
}

UA_PiP_Root(hwnd) {
    if !hwnd
        return 0
    root := DllCall("user32\GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")
    return root ? root : hwnd
}

UA_PiP_RootAtCursor() {
    point := Buffer(8, 0)
    if !DllCall("user32\GetCursorPos", "Ptr", point, "Int")
        return 0
    hwnd := DllCall("user32\WindowFromPoint", "Int64", NumGet(point, 0, "Int64"), "Ptr")
    return hwnd ? UA_PiP_Root(hwnd) : 0
}

UA_PiP_IsPiP(hwnd, cfg := 0) {
    if !hwnd || !DllCall("user32\IsWindow", "Ptr", hwnd, "Int")
        return false
    root := UA_PiP_Root(hwnd)
    if !DllCall("user32\IsWindowVisible", "Ptr", root, "Int")
        return false
    try title := WinGetTitle("ahk_id " root)
    catch
        return false
    if !UA_PiP_IsPiPTitle(title)
        return false
    cloaked := 0
    try DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", root, "UInt", 14, "Int*", &cloaked, "UInt", 4)
    if cloaked
        return false
    try exe := WinGetProcessName("ahk_id " root)
    catch
        return false
    if !IsObject(cfg)
        cfg := UA_PiP_Config()
    return UA_PiP_ExeInList(exe, cfg["browsers"])
}

UA_PiP_FindAll(cfg := 0) {
    if !IsObject(cfg)
        cfg := UA_PiP_Config()
    found := [], seen := Map()
    for exe in UA_PiP_BrowserList(cfg["browsers"]) {
        if !ProcessExist(exe)
            continue
        for hwnd in WinGetList("ahk_exe " exe) {
            if seen.Has(hwnd)
                continue
            seen[hwnd] := true
            if UA_PiP_IsPiP(hwnd, cfg)
                found.Push(hwnd)
        }
    }
    return found
}

UA_PiP_TargetAtCursor(cfg := 0) {
    root := UA_PiP_RootAtCursor()
    return root && UA_PiP_IsPiP(root, cfg) ? root : 0
}

; Shared shortcut scope: only true while the pointer is over a browser PiP window.
UA_PiP_ScopeActive() {
    if !UA_ModuleEnabled("Picture in Picture")
        return false
    return !!UA_PiP_TargetAtCursor()
}

UA_PiP_WorkAreaAt(x, y) {
    count := MonitorGetCount()
    Loop count {
        MonitorGet(A_Index, &left, &top, &right, &bottom)
        if (x >= left && x < right && y >= top && y < bottom) {
            MonitorGetWorkArea(A_Index, &wl, &wt, &wr, &wb)
            return Map("left", wl, "top", wt, "right", wr, "bottom", wb)
        }
    }
    MonitorGetWorkArea(MonitorGetPrimary(), &wl, &wt, &wr, &wb)
    return Map("left", wl, "top", wt, "right", wr, "bottom", wb)
}

UA_PiP_Notice(message) {
    ToolTip(message)
    SetTimer(() => ToolTip(), -2000)
}

UA_PiP_Toggle(preferredHwnd := 0, notify := false) {
    if !UA_ModuleEnabled("Picture in Picture") {
        if notify
            UA_PiP_Notice("Picture in Picture is disabled. Enable it from Tray > Modules.")
        return false
    }
    cfg := UA_PiP_Config()
    target := UA_PiP_TargetAtCursor(cfg)
    if !target && preferredHwnd && UA_PiP_IsPiP(preferredHwnd, cfg)
        target := UA_PiP_Root(preferredHwnd)
    if !target {
        active := WinExist("A")
        if active && UA_PiP_IsPiP(active, cfg)
            target := active
    }
    if !target {
        for hwnd in UA_PiP_FindAll(cfg) {
            target := hwnd
            break
        }
    }
    if !target {
        if notify
            UA_PiP_Notice("No Picture-in-Picture window found.")
        return false
    }
    return UA_PiP_ToggleWindow(target)
}

UA_PiP_ToggleFromHover(*) {
    if !UA_ModuleEnabled("Picture in Picture")
        return false
    target := UA_PiP_TargetAtCursor(UA_PiP_Config())
    if !target
        return false
    return UA_PiP_ToggleWindow(target)
}

UA_PiP_ToggleWindow(target) {
    if !UA_ModuleEnabled("Picture in Picture")
        return false
    target := UA_PiP_Root(target)
    if !target
        return false
    if UA_PiP_State.Saved.Has(target)
        return UA_PiP_RestoreWindow(target)
    if !UA_PiP_IsPiP(target)
        return false
    try {
        WinGetPos(&x, &y, &w, &h, "ahk_id " target)
        pid := WinGetPID("ahk_id " target)
        topmost := (WinGetExStyle("ahk_id " target) & 0x8) ? true : false
        work := UA_PiP_WorkAreaAt(x + w // 2, y + h // 2)
        UA_PiP_State.Saved[target] := Map("x", x, "y", y, "w", w, "h", h,
            "topmost", topmost, "pid", pid)
        try {
            WinSetAlwaysOnTop(1, "ahk_id " target)
            WinMove(work["left"], work["top"], work["right"] - work["left"],
                work["bottom"] - work["top"], "ahk_id " target)
        } catch as moveErr {
            if UA_PiP_State.Saved.Has(target)
                UA_PiP_State.Saved.Delete(target)
            try WinSetAlwaysOnTop(topmost ? 1 : 0, "ahk_id " target)
            throw moveErr
        }
        return true
    } catch as err {
        if UA_PiP_State.Saved.Has(target)
            UA_PiP_State.Saved.Delete(target)
        UA_Diag_Record("Picture in Picture", "Expand PiP window", err)
        return false
    }
}

UA_PiP_RestoreWindow(target) {
    if !UA_PiP_State.Saved.Has(target)
        return false
    rect := UA_PiP_State.Saved[target]
    UA_PiP_State.Saved.Delete(target)
    try {
        if DllCall("user32\IsWindow", "Ptr", target, "Int") {
            valid := true
            try {
                if WinGetPID("ahk_id " target) != rect["pid"]
                    valid := false
            } catch {
                valid := false
            }
            if valid {
                WinMove(rect["x"], rect["y"], rect["w"], rect["h"], "ahk_id " target)
                WinSetAlwaysOnTop(rect["topmost"] ? 1 : 0, "ahk_id " target)
            }
        }
    } catch as err {
        UA_Diag_Record("Picture in Picture", "Restore PiP window", err)
    }
    return true
}

UA_PiP_RestoreAll() {
    targets := []
    for hwnd, rect in UA_PiP_State.Saved
        targets.Push(hwnd)
    for hwnd in targets
        UA_PiP_RestoreWindow(hwnd)
}

UA_PiP_PruneSaved() {
    stale := []
    for hwnd, rect in UA_PiP_State.Saved {
        valid := DllCall("user32\IsWindow", "Ptr", hwnd, "Int") ? true : false
        if valid {
            try {
                if WinGetPID("ahk_id " hwnd) != rect["pid"]
                    valid := false
            } catch {
                valid := false
            }
        }
        if !valid
            stale.Push(hwnd)
    }
    for hwnd in stale
        UA_PiP_State.Saved.Delete(hwnd)
}

UA_PiP_Sync() {
    if !UA_ModuleEnabled("Picture in Picture") {
        SetTimer(UA_PiP_Sync, 0)
        return
    }
    UA_PiP_PruneSaved()
    cfg := UA_PiP_Config()
    if !cfg["autoResize"]
        return
    if GetKeyState("LButton", "P") || GetKeyState("MButton", "P") || GetKeyState("RButton", "P")
        return
    pips := UA_PiP_FindAll(cfg)
    if !pips.Length
        return
    activeExe := ""
    try activeExe := WinGetProcessName("A")
    large := UA_PiP_ExeInList(activeExe, cfg["largeApps"])
    percent := large ? cfg["largePercent"] : cfg["smallPercent"]
    for hwnd in pips {
        if UA_PiP_State.Saved.Has(hwnd)
            continue
        try {
            if DllCall("user32\IsIconic", "Ptr", hwnd, "Int")
                continue
            WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
            work := UA_PiP_WorkAreaAt(x + w // 2, y + h // 2)
            rect := UA_PiP_ComputeRect(work["left"], work["top"], work["right"],
                work["bottom"], percent, cfg["margin"])
            if (x = rect["x"] && y = rect["y"] && w = rect["w"] && h = rect["h"])
                continue
            WinMove(rect["x"], rect["y"], rect["w"], rect["h"], "ahk_id " hwnd)
        } catch as err {
            UA_Diag_Record("Picture in Picture", "Auto-size PiP window", err)
        }
    }
}

UA_PiP_ShowOptions(*) {
    if IsObject(UA_PiP_State.OptionsGui) {
        UA_PiP_State.OptionsGui.Show()
        return
    }
    cfg := UA_PiP_Config()
    g := Gui(, "Picture in Picture options")
    Theme.ApplyWindow(g)
    g.MarginX := 14, g.MarginY := 12
    g.SetFont("s10 c" Theme.Get("TextPrimary"))
    g.Add("Text", "xm w600", "Middle mouse or F toggles full screen while the pointer is over a browser Picture-in-Picture window. Change shortcuts in Unified Assist Settings.")
    c := UA_PiP_State.Controls := Map()
    c["autoResize"] := g.Add("Checkbox", "xm y+12 w600 " (cfg["autoResize"] ? "Checked" : ""),
        "Automatically position and resize PiP windows")
    g.Add("Text", "xm y+14 w190", "Small size (% of work width)")
    g.Add("Text", "x+10 w190", "Large size (% of work width)")
    g.Add("Text", "x+10 w190", "Edge margin (px)")
    c["smallPercent"] := g.Add("Edit", "xm y+5 w190 Number")
    c["largePercent"] := g.Add("Edit", "x+10 w190 Number")
    c["margin"] := g.Add("Edit", "x+10 w190 Number")
    g.Add("Text", "xm y+12 w600", "Use the larger size while one of these applications is active (executable names, semicolons)")
    c["largeApps"] := g.Add("Edit", "xm y+5 w600 h48 Multi")
    g.Add("Text", "xm y+10 w600", "Browser processes that can host PiP windows (executable names, semicolons)")
    c["browsers"] := g.Add("Edit", "xm y+5 w600 h48 Multi")
    g.Add("Button", "xm y+12 w145 h30", "Save options").OnEvent("Click", UA_PiP_SaveOptions)
    g.Add("Button", "x+10 w145 h30", "Restore defaults").OnEvent("Click", UA_PiP_ResetOptions)
    g.Add("Button", "x+10 w110 h30", "Close").OnEvent("Click", UA_PiP_CloseOptions)
    c["status"] := g.Add("Text", "xm y+8 w600 h40 c" Theme.Get("TextSecondary"), "")
    g.OnEvent("Close", UA_PiP_CloseOptions)
    g.OnEvent("Escape", UA_PiP_CloseOptions)
    UA_PiP_State.OptionsGui := g
    UA_PiP_FillOptions(cfg)
    if UA_PiP_State.LoadError != ""
        c["status"].Value := "Settings could not be read: " UA_PiP_State.LoadError ". Saving replaces the invalid file."
    g.Show("AutoSize")
    Theme.ApplyControls(g)
}

UA_PiP_FillOptions(cfg) {
    c := UA_PiP_State.Controls
    c["autoResize"].Value := cfg["autoResize"] ? 1 : 0
    c["smallPercent"].Value := String(cfg["smallPercent"])
    c["largePercent"].Value := String(cfg["largePercent"])
    c["margin"].Value := String(cfg["margin"])
    c["largeApps"].Value := cfg["largeApps"]
    c["browsers"].Value := cfg["browsers"]
}

UA_PiP_SaveOptions(*) {
    c := UA_PiP_State.Controls
    draft := Map(
        "browsers", c["browsers"].Value,
        "autoResize", c["autoResize"].Value,
        "largePercent", c["largePercent"].Value,
        "smallPercent", c["smallPercent"].Value,
        "margin", c["margin"].Value,
        "largeApps", c["largeApps"].Value
    )
    try {
        cfg := UA_PiP_ValidateConfig(draft)
        if UA_PiP_State.LoadError != "" && MsgBox("Replace the invalid Picture in Picture options file?",
            "Picture in Picture", "YesNo Icon?") != "Yes"
            return
        UA_Config_Write(UA_GetConfigPath("PictureInPicture.json"), cfg)
        UA_PiP_State.Config := cfg
        UA_PiP_State.Loaded := true
        UA_PiP_State.LoadError := ""
        UA_PiP_FillOptions(cfg)
        c["status"].Value := "Saved. Changes apply immediately."
    } catch as err {
        c["status"].Value := err.Message
    }
}

UA_PiP_ResetOptions(*) {
    UA_PiP_FillOptions(UA_PiP_DefaultConfig())
    UA_PiP_State.Controls["status"].Value := "Defaults loaded. Save options to apply."
}

UA_PiP_CloseOptions(*) {
    g := UA_PiP_State.OptionsGui
    UA_PiP_State.OptionsGui := 0
    UA_PiP_State.Controls := Map()
    if IsObject(g)
        g.Destroy()
}
