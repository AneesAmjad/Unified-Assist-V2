; Timer-based virtual-desktop hot corners for Unified Assist.
; Each corner's trigger is configured in Documents\UnifiedAssist\HotCorners.json or through
; Tray > Modules > Edit Hot Corners (applies instantly, no reload needed).

global UA_HC_ConfigFile := UA_GetConfigPath("HotCorners.json")
global UA_HC_Editor := 0
global UA_HC_EditorKeys := []
global UA_HC_EditorControls := Map()
global UA_HC_EditorItems := Map()

UA_HC_CornerList() {
    return ["TopLeft", "TopRight", "LeftMiddle", "RightMiddle", "BottomLeft", "BottomRight"]
}

UA_HC_DefaultSettings() {
    return Map(
        "pollInterval", 100,
        "zonePixels", 3,
        "dwellDelay", 650,
        "cooldown", 1200,
        "suppressFullscreen", true
    )
}

UA_HC_DefaultCorners() {
    return Map(
        "TopLeft",     Map("enabled", true, "action", "task_view"),
        "TopRight",    Map("enabled", true, "action", "quick_access_popup"),
        "LeftMiddle",  Map("enabled", false, "action", ""),
        "RightMiddle", Map("enabled", false, "action", ""),
        "BottomLeft",  Map("enabled", true, "action", "open_explorer"),
        "BottomRight", Map("enabled", false, "action", "")
    )
}

UA_HC_Init() {
    global UA_HC_Config, UA_HC_State
    UA_HC_LoadConfig()
    if (!IsSet(UA_HC_State) || !IsObject(UA_HC_State))
        UA_HC_State := Map("Current", "", "EnteredAt", 0, "Armed", true, "LastFire", 0, "LastX", "", "LastY", "")
    ; The module manager owns the on/off switch (Modules.ini) and may have
    ; applied a persisted disabled state before this init ran.
    if UA_ModuleEnabled("Hot Corners")
        UA_HC_Enable()
    else
        UA_HC_Disable()
}

; Safe to call before UA_HC_Init: makes sure UA_HC_Config exists.
UA_HC_EnsureConfig() {
    global UA_HC_Config
    if (!IsSet(UA_HC_Config) || !IsObject(UA_HC_Config))
        UA_HC_LoadConfig()
}

UA_HC_LoadConfig() {
    global UA_HC_Config, UA_HC_ConfigFile
    cfg := Map("Enabled", true, "settings", UA_HC_DefaultSettings(), "corners", UA_HC_DefaultCorners())
    if FileExist(UA_HC_ConfigFile) {
        try {
            parsed := Json.parse(FileRead(UA_HC_ConfigFile, "UTF-8"), false, true)
            if IsObject(parsed) {
                if IsObject(parsed.Get("settings", 0)) {
                    for key, value in parsed["settings"]
                        if cfg["settings"].Has(key)
                            cfg["settings"][key] := value
                }
                if IsObject(parsed.Get("corners", 0)) {
                    for corner, entry in parsed["corners"] {
                        if !cfg["corners"].Has(corner)
                            continue
                        if IsObject(entry) {
                            cfg["corners"][corner]["enabled"] := entry.Get("enabled", true) ? true : false
                            cfg["corners"][corner]["action"] := UA_HC_ValidAction(entry.Get("action", ""))
                            if entry.Has("item") {
                                try {
                                    UA_Items_Validate([entry["item"]])
                                    if !InStr("|ua_action|app_launch|app_switch|app_open|shortcut|send|run|command|", "|" entry["item"]["type"] "|")
                                        throw ValueError("Hot zones require executable items.")
                                    cfg["corners"][corner]["item"] := UA_Item_Clone(entry["item"])
                                }
                            }
                        } else {
                            cfg["corners"][corner]["enabled"] := true
                            cfg["corners"][corner]["action"] := UA_HC_ValidAction(String(entry))
                        }
                    }
                }
                ; Removed actions (such as Desktop Peek) must not remain armed.
                if UA_HC_DisableInvalidCorners(cfg["corners"]) {
                    try UA_HC_WriteConfig(cfg)
                    catch as migrationError
                        UA_Diag_Record("Hot Corners", "Persist migrated actions", migrationError)
                }
            }
        } catch as err {
            UA_Diag_Record("Hot Corners", "Load configuration", err, UA_HC_Init)
            ToolTip("Hot Corners config error, using defaults.`n" err.Message)
            SetTimer(() => ToolTip(), -3000)
        }
    } else {
        UA_HC_WriteConfig(cfg)
    }
    UA_HC_Config := cfg
    return cfg
}

; Disable legacy or unknown actions while preserving configured custom items.
UA_HC_DisableInvalidCorners(corners) {
    changed := 0
    for corner, entry in corners {
        if entry["enabled"] && entry["action"] = "" && !entry.Has("item") {
            entry["enabled"] := false
            changed++
        }
    }
    return changed
}

; Returns the key when it is a known action, otherwise "" (disabled).
UA_HC_ValidAction(key) {
    if (key = "")
        return ""
    for action in UA_GetActions()
        if (action.key = key)
            return key
    return ""
}

UA_HC_WriteConfig(cfg) {
    global UA_HC_ConfigFile
    out := Map()
    out["settings"] := cfg["settings"]
    corners := Map()
    for corner, entry in cfg["corners"] {
        value := Map("enabled", entry["enabled"], "action", entry["action"])
        if entry.Has("item")
            value["item"] := UA_Item_Clone(entry["item"])
        corners[corner] := value
    }
    out["corners"] := corners
    SplitPath(UA_HC_ConfigFile, , &dir)
    if !DirExist(dir)
        DirCreate(dir)
    temp := UA_HC_ConfigFile ".tmp"
    try FileDelete(temp)
    FileAppend(Json.stringify(out), temp, "UTF-8")
    FileMove(temp, UA_HC_ConfigFile, true)
}

UA_HC_Enable(*) {
    global UA_HC_Config
    UA_HC_EnsureConfig()
    UA_HC_Config["Enabled"] := true
    UA_HC_ApplySettings()
}

UA_HC_Disable(*) {
    global UA_HC_Config
    UA_HC_EnsureConfig()
    UA_HC_Config["Enabled"] := false
    UA_HC_ApplySettings()
}

UA_HC_Toggle(*) {
    global UA_HC_Config
    UA_HC_EnsureConfig()
    if UA_HC_Config["Enabled"]
        UA_HC_Disable()
    else
        UA_HC_Enable()
}

UA_HC_HasTrigger(corners) {
    for name, corner in corners
        if corner["enabled"] && (corner["action"] != "" || corner.Has("item"))
            return true
    return false
}

UA_HC_ApplySettings() {
    global UA_HC_Config, UA_HC_State
    SetTimer(UA_HC_Poll, 0)
    if UA_HC_Config["Enabled"] && UA_HC_HasTrigger(UA_HC_Config["corners"])
        SetTimer(UA_HC_Poll, UA_HC_Config["settings"]["pollInterval"])
    if (!IsSet(UA_HC_State) || !IsObject(UA_HC_State))
        UA_HC_State := Map("Current", "", "EnteredAt", 0, "Armed", true, "LastFire", 0, "LastX", "", "LastY", "")
    UA_HC_State["Current"] := ""
    UA_HC_State["EnteredAt"] := 0
    UA_HC_State["Armed"] := true
    UA_HC_State["LastFire"] := 0
    UA_HC_State["LastX"] := ""
    UA_HC_State["LastY"] := ""
}

UA_HC_Poll(*) {
    global UA_HC_Config, UA_HC_State

    if !UA_HC_Config["Enabled"]
        return

    CoordMode("Mouse", "Screen")
    MouseGetPos(&UA_x, &UA_y)
    if (UA_x = UA_HC_State["LastX"] && UA_y = UA_HC_State["LastY"]
        && (UA_HC_State["Current"] = "" || !UA_HC_State["Armed"]))
        return
    UA_HC_State["LastX"] := UA_x
    UA_HC_State["LastY"] := UA_y
    UA_monitor := UA_FL_MonitorFromPoint(UA_x, UA_y)
    UA_corner := UA_HC_GetCorner(UA_x, UA_y, UA_monitor)
    UA_zone := UA_HC_ZoneKey(UA_monitor, UA_corner)

    if (UA_corner = "") {
        UA_HC_State["Current"] := ""
        UA_HC_State["EnteredAt"] := 0
        UA_HC_State["Armed"] := true
        return
    }

    UA_cornerCfg := UA_HC_Config["corners"][UA_corner]
    if (!UA_cornerCfg["enabled"] || (UA_cornerCfg["action"] = "" && !UA_cornerCfg.Has("item"))) {
        ; Track disabled zones too, so crossing one re-arms a neighboring
        ; enabled corner rather than leaving its previous state latched.
        UA_HC_State["Current"] := UA_zone
        UA_HC_State["EnteredAt"] := A_TickCount
        UA_HC_State["Armed"] := false
        return
    }
    UA_action := UA_cornerCfg["action"]

    ; Treat the same named corner on different monitors as distinct zones.
    ; Moving between displays therefore restarts the dwell timer.
    if (UA_zone != UA_HC_State["Current"]) {
        UA_HC_State["Current"] := UA_zone
        UA_HC_State["EnteredAt"] := A_TickCount
        UA_HC_State["Armed"] := true
        return
    }

    if !UA_HC_State["Armed"]
        return
    if (A_TickCount - UA_HC_State["EnteredAt"] < UA_HC_Config["settings"]["dwellDelay"])
        return
    if (A_TickCount - UA_HC_State["LastFire"] < UA_HC_Config["settings"]["cooldown"])
        return
    if (UA_HC_Config["settings"]["suppressFullscreen"] && UA_HC_IsFullscreenActive()) {
        UA_HC_State["Armed"] := false
        return
    }

    UA_HC_State["Armed"] := false
    UA_HC_State["LastFire"] := A_TickCount
    try {
        if UA_cornerCfg.Has("item")
            UA_Item_Invoke(UA_cornerCfg["item"], UA_Context_Capture("hotcorner"), "Hot Corners")
        else
            UA_ExecuteAction(UA_action)
    } catch as UA_error {
        UA_Diag_Record("Hot Corners", "Run " UA_corner, UA_error)
        ToolTip("Hot corner action failed: " UA_error.Message)
        SetTimer(UA_RemoveToolTip, -2500)
    }
}

UA_HC_GetCorner(UA_x, UA_y, hMonitor := 0) {
    global UA_HC_Config
    if !hMonitor
        hMonitor := UA_FL_MonitorFromPoint(UA_x, UA_y)
    monitor := UA_FL_MonitorRect(hMonitor, false)
    if !IsObject(monitor)
        return ""
    return UA_HC_GetCornerInRect(UA_x, UA_y, monitor,
        UA_HC_Config["settings"]["zonePixels"])
}

; Pure geometry helper. Rectangles use the Win32 convention:
; left/top inclusive, right/bottom exclusive. Works with negative origins.
UA_HC_GetCornerInRect(x, y, rect, zone) {
    left := rect["left"], top := rect["top"]
    right := rect["right"], bottom := rect["bottom"]
    if right <= left || bottom <= top || zone < 1
        return ""
    if x < left || x >= right || y < top || y >= bottom
        return ""

    atLeft := x < left + zone
    atRight := x >= right - zone
    atTop := y < top + zone
    atBottom := y >= bottom - zone

    if atLeft && atTop
        return "TopLeft"
    if atRight && atTop
        return "TopRight"
    if atLeft && atBottom
        return "BottomLeft"
    if atRight && atBottom
        return "BottomRight"

    ; Middle zones are short vertical segments, not the entire edge.
    midY := top + Floor((bottom - top) / 2)
    middleHalfHeight := Max(24, Round((bottom - top) * 0.035))
    if Abs(y - midY) <= middleHalfHeight {
        if atLeft
            return "LeftMiddle"
        if atRight
            return "RightMiddle"
    }
    return ""
}

UA_HC_ZoneKey(monitor, corner) {
    return corner = "" ? "" : String(monitor) ":" corner
}

UA_HC_IsFullscreenActive() {
    UA_hwnd := WinExist("A")
    if !UA_hwnd
        return true

    try UA_class := WinGetClass("ahk_id " . UA_hwnd)
    catch
        return true

    if (UA_class = "Progman" || UA_class = "WorkerW" || UA_class = "Shell_TrayWnd")
        return false

    try WinGetPos(&UA_x, &UA_y, &UA_w, &UA_h, "ahk_id " . UA_hwnd)
    catch
        return true

    UA_centerX := UA_x + (UA_w / 2)
    UA_centerY := UA_y + (UA_h / 2)
    UA_count := MonitorGetCount()
    Loop UA_count {
        MonitorGet(A_Index, &UA_left, &UA_top, &UA_right, &UA_bottom)
        if (UA_centerX < UA_left || UA_centerX >= UA_right || UA_centerY < UA_top || UA_centerY >= UA_bottom)
            continue
        UA_tolerance := 2
        return (UA_x <= UA_left + UA_tolerance
            && UA_y <= UA_top + UA_tolerance
            && UA_x + UA_w >= UA_right - UA_tolerance
            && UA_y + UA_h >= UA_bottom - UA_tolerance)
    }

    ; Unknown monitor geometry: suppress conservatively.
    return true
}

;=======================================================================
; EDITOR - Tray > Modules > Edit Hot Corners
;=======================================================================
UA_HC_ShowEditor(*) {
    global UA_HC_Editor, UA_HC_EditorKeys, UA_HC_EditorControls, UA_HC_EditorItems, UA_HC_ConfigFile, UA_HC_EditorChoices
    UA_HC_EnsureConfig()
    if IsObject(UA_HC_Editor) {
        try UA_HC_Editor.Show()
        return
    }
    UA_HC_EditorKeys := [""]
    UA_HC_EditorItems := Map()
    choices := ["(Disabled)"]
    for action in UA_GetActions() {
        choices.Push(action.name "   [" action.key "]")
        UA_HC_EditorKeys.Push(action.key)
    }
    UA_HC_EditorKeys.Push("__custom__")
    choices.Push("(Custom action...)")
    UA_HC_EditorChoices := choices
    cornerNames := Map("TopLeft", "Top Left", "TopRight", "Top Right", "LeftMiddle", "Left Middle", "RightMiddle", "Right Middle", "BottomLeft", "Bottom Left", "BottomRight", "Bottom Right")
    g := Gui(, "Hot Corners")
    g.MarginX := 14
    g.MarginY := 12
    Theme.ApplyWindow(g)
    g.SetFont("s10", "Segoe UI")
    row := 0
    for corner in UA_HC_CornerList() {
        g.AddText("x14 y" (18 + row * 42) " w120", cornerNames[corner] ":")
        ddl := g.AddComboBox("x140 y" (14 + row * 42) " w270 r12 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"), choices)
        g.AddButton("x418 y" (14 + row * 42) " w64", "Find...").OnEvent("Click", UA_HC_SearchAction.Bind(corner))
        g.AddButton("x488 y" (14 + row * 42) " w84", "Configure").OnEvent("Click", UA_HC_Configure.Bind(corner))
        entry := UA_HC_Config["corners"][corner]
        sel := 1
        if entry.Has("item") {
            UA_HC_EditorItems[corner] := UA_Item_Clone(entry["item"])
            if entry["enabled"]
                sel := UA_HC_EditorKeys.Length
        } else if (entry["enabled"] && entry["action"] != "") {
            pos := 1
            for i, key in UA_HC_EditorKeys {
                if (key = entry["action"]) {
                    pos := i
                    break
                }
            }
            sel := pos
        }
        ddl.Value := sel
        UA_HC_EditorControls[corner] := ddl
        row++
    }
    yBtn := 18 + row * 42 + 6
    g.AddButton("x140 y" yBtn " w110 Default", "Save").OnEvent("Click", UA_HC_EditorSave)
    g.AddButton("x260 y" yBtn " w110", "Cancel").OnEvent("Click", UA_HC_EditorDestroy)
    g.AddButton("x380 y" yBtn " w190", "Open Config File").OnEvent("Click", (*) => Run('notepad.exe "' UA_HC_ConfigFile '"'))
    g.OnEvent("Close", UA_HC_EditorDestroy)
    g.OnEvent("Escape", UA_HC_EditorDestroy)
    UA_HC_Editor := g
    g.Show()
    Theme.ApplyControls(g)
}

UA_HC_EditorDestroy(*) {
    global UA_HC_Editor, UA_HC_EditorItems, UA_HC_EditorControls
    if IsObject(UA_HC_Editor) {
        try UA_HC_Editor.Destroy()
        UA_HC_Editor := 0
    }
    UA_HC_EditorItems := Map()
    UA_HC_EditorControls := Map()
}

UA_HC_ChoiceIndex(display) {
    global UA_HC_EditorChoices
    for index, choice in UA_HC_EditorChoices
        if StrLower(Trim(display)) = StrLower(choice)
            return index
    return 0
}

UA_HC_SearchAction(corner, *) {
    global UA_HC_Editor, UA_HC_EditorItems, UA_HC_EditorControls, UA_HC_EditorKeys
    UA_QI_SelectBuiltIn(SelectAction, UA_HC_Editor.Hwnd)
    SelectAction(key, name) {
        for index, actionKey in UA_HC_EditorKeys {
            if actionKey = key {
                UA_HC_EditorControls[corner].Choose(index)
                if UA_HC_EditorItems.Has(corner)
                    UA_HC_EditorItems.Delete(corner)
                return
            }
        }
    }
}

UA_HC_Configure(corner, *) {
    global UA_HC_EditorItems, UA_HC_EditorControls, UA_HC_EditorKeys
    current := UA_HC_EditorItems.Has(corner)
        ? UA_HC_EditorItems[corner]
        : Map("type", "ua_action", "action", "shelf_show", "label", "Show Shelf")
    UA_QI_Edit(current, (item) => SaveItem(item))
    SaveItem(item) {
        UA_HC_EditorItems[corner] := item
        UA_HC_EditorControls[corner].Choose(UA_HC_EditorKeys.Length)
    }
}

UA_HC_EditorSave(*) {
    global UA_HC_EditorControls, UA_HC_EditorKeys, UA_HC_EditorItems, UA_HC_Config
    for corner, ddl in UA_HC_EditorControls {
        sel := UA_HC_ChoiceIndex(ddl.Text)
        if sel = 0 {
            MsgBox("Select an action from the list or use Find for " corner ".", "Hot Corners")
            return
        }
        key := UA_HC_EditorKeys[sel]
        if key = "__custom__" && !UA_HC_EditorItems.Has(corner) {
            MsgBox("Configure the custom action for " corner " before saving.", "Hot Zones")
            return
        }
        entry := UA_HC_Config["corners"][corner]
        entry["enabled"] := (key != "")
        entry["action"] := key = "__custom__" ? "" : key
        if entry.Has("item")
            entry.Delete("item")
        if key = "__custom__"
            entry["item"] := UA_Item_Clone(UA_HC_EditorItems[corner])
    }
    UA_HC_WriteConfig(UA_HC_Config)
    UA_HC_ApplySettings()
    UA_HC_EditorDestroy()
    ToolTip("Hot Corners saved.")
    SetTimer(() => ToolTip(), -1500)
}
