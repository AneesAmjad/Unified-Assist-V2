; Floater: draggable transparent duck with a separate styled, non-activating action panel.
; QAP/Pie/Hot Zones/Floater continue to use the same UA_Item_Invoke dispatcher.
global UA_Floater_ConfigFile := UA_GetConfigPath("Floater.json")
global UA_Floater_Config := Map()
global UA_Floater_Gui := 0
global UA_Floater_Panel := 0
global UA_Floater_Buttons := []
global UA_Floater_HoverButtons := []
global UA_Floater_InsightControls := []
global UA_Floater_Expanded := false
global UA_Floater_Initialized := false
global UA_Floater_Editor := 0
global UA_Floater_InsightProviders := Map()
global UA_Floater_Hovered := false
global UA_Floater_HoverRow := 0
global UA_Floater_Drag := 0
global UA_Floater_SourceContext := 0
global UA_Floater_DuckWidth := 76
global UA_Floater_DuckHeight := 95
global UA_Floater_ArtFallback := false
global UA_Floater_PanelWidth := 336
global UA_Floater_PanelScroll := 0, UA_Floater_PanelScrollMax := 0
global UA_Floater_PendingClicks := Map()
global UA_Floater_SuppressedClicks := Map()
global UA_Floater_StatusProviders := Map()
global UA_Floater_StatusOrder := []
global UA_Floater_DropToast := 0
global UA_Floater_DropToastText := 0
global UA_Floater_TrayLabel := "Hide Floater"

UA_Floater_DefaultConfig() {
    return Map("version", 1, "shelfBubbleVersion", 1, "x", -1, "y", -1, "opacity", 120, "character", "duck", "dimInactive", true, "duckWidth", 76, "idleMotion", true,
        "gestures", UA_Floater_DefaultGestures(),
        "surfaces", UA_FS_DefaultSurfaces(),
        "hover", UA_FH_DefaultConfig(),
        "bubbles", UA_FB_DefaultSettings(),
        "providers", UA_FP_DefaultProviders(), "items", [
        Map("type", "ua_action", "label", "Shelf", "action", "shelf_bubble"),
        Map("type", "ua_action", "label", "Add to Shelf", "action", "shelf_add"),
        Map("type", "ua_action", "label", "Quick Access", "action", "quick_access_popup"),
        Map("type", "ua_action", "label", "Pie Menu", "action", "pie_launcher"),
        Map("type", "ua_action", "label", "Actions", "action", "action_palette"),
        Map("type", "ua_action", "label", "Last Window", "action", "window_last")
    ])
}

UA_Floater_Validate(cfg) {
    if !(cfg is Map) || cfg.Get("version", 0) != 1
        throw ValueError("Invalid Floater configuration.")
    if Type(cfg.Get("character", "duck")) != "String"
        throw ValueError("Floater character must be an id string.")
    for key in ["x", "y", "opacity"]
        if !IsInteger(cfg.Get(key, ""))
            throw ValueError("Floater " key " must be an integer.")
    if cfg["opacity"] < 50 || cfg["opacity"] > 245
        throw ValueError("Floater opacity must be between 50 and 245.")
    if cfg.Has("idleMotion") && !(cfg["idleMotion"] == true || cfg["idleMotion"] == false)
        throw ValueError("Floater idle motion must be enabled or disabled.")
    if cfg.Has("dimInactive") && !(cfg["dimInactive"] == true || cfg["dimInactive"] == false)
        throw ValueError("Inactive dimming must be enabled or disabled.")
    if !IsInteger(cfg.Get("duckWidth", 76)) || cfg.Get("duckWidth", 76) < 48
        || cfg.Get("duckWidth", 76) > 240
        throw ValueError("Floater duck width must be between 48 and 240.")
    items := cfg.Get("items", 0)
    if !(items is Array) || items.Length > 6
        throw ValueError("Floater supports at most six quick actions.")
    UA_Items_Validate(items)
    for item in items
        if !InStr("|ua_action|app_launch|app_switch|app_open|shortcut|send|run|command|", "|" item["type"] "|")
            throw ValueError("Floater accepts executable actions only.")
    ; Sections added by the surface/bubble foundation default in safely.
    if !cfg.Has("surfaces")
        cfg["surfaces"] := UA_FS_DefaultSurfaces()
    if !cfg.Has("bubbles")
        cfg["bubbles"] := UA_FB_DefaultSettings()
    UA_FB_MigrateSettings(cfg["bubbles"])
    if !cfg.Has("providers")
        cfg["providers"] := UA_FP_DefaultProviders()
    UA_FP_MigrateProviders(cfg["providers"])
    if !cfg.Has("hover")
        cfg["hover"] := UA_FH_DefaultConfig()
    ; Older configs do not include the dedicated default hover surface.
    if !IsObject(UA_FS_Find(cfg["surfaces"], "hover-actions"))
        cfg["surfaces"].Push(UA_Item_Clone(UA_FS_DefaultSurfaces()[1]))
    UA_FH_Validate(cfg["hover"])
    UA_FS_ValidateSurfaces(cfg["surfaces"])
    UA_FB_ValidateSettings(cfg["bubbles"])
    UA_FP_ValidateProviders(cfg["providers"])
    UA_Floater_ValidateBindings(cfg)
}

; Migrate only the built-in Floater menus and the legacy panel once.
; Preserve item order, custom labels, other launchers, and explicitly
; labeled full-Shelf entries. Users may choose either action afterwards.
UA_Floater_MigrateShelfBubble(cfg) {
    if cfg.Get("shelfBubbleVersion", 0) >= 1
        return false
    lists := [cfg["items"]]
    for surface in cfg["surfaces"]
        if InStr("|hover-actions|power-menu|", "|" surface.Get("id", "") "|")
            lists.Push(surface.Get("items", []))
    for items in lists
        for item in items
            if item.Get("type", "") = "ua_action"
                && InStr("|shelf_show|open_shelf|", "|" item.Get("action", "") "|")
                && !InStr(StrLower(item.Get("label", "")), "full")
                item["action"] := "shelf_bubble"
    cfg["shelfBubbleVersion"] := 1
    return true
}

UA_Floater_Init() {
    global UA_Floater_Initialized, UA_Floater_Config, UA_Floater_ConfigFile
    if UA_Floater_Initialized
        return
    cfg := UA_Floater_DefaultConfig()
    if FileExist(UA_Floater_ConfigFile) {
        try {
            cfg := Json.parse(FileRead(UA_Floater_ConfigFile, "UTF-8"), false, true)
            if !cfg.Has("gestures")
                cfg["gestures"] := UA_Floater_DefaultGestures()
            presetMigration := !cfg.Has("providers")
                || !cfg["providers"].Has("watchDefaultsInitialized")
            bubbleMigration := cfg.Has("bubbles") && cfg["bubbles"] is Map
                && !cfg["bubbles"].Has("interactionVersion")
            UA_Floater_Validate(cfg)
            shelfMigration := UA_Floater_MigrateShelfBubble(cfg)
            if presetMigration || bubbleMigration || shelfMigration
                try UA_Config_Write(UA_Floater_ConfigFile, cfg)
        } catch as err {
            UA_Diag_Record("Floater", "Read config", err)
            cfg := UA_Floater_DefaultConfig()
        }
    } else
        UA_Config_Write(UA_Floater_ConfigFile, cfg)
    UA_Floater_Config := cfg
    UA_Floater_ApplySize(cfg.Get("duckWidth", 76))
    UA_Floater_Initialized := true
    UA_Floater_RegisterInsight("shelf", (*) => "Shelf: " UA_Shelf_Items.Length)
    UA_Floater_RegisterInsight("queue", (*) => "Queue: " UA_ClipQueue.Length)
    UA_FL_InstallDisplayHooks()
    UA_FP_Init()
    OnMessage(0x0200, UA_Floater_MouseMove)
    OnMessage(0x02A3, UA_Floater_MouseLeave)
    OnMessage(0x0201, UA_Floater_MouseDown)
    OnMessage(0x0202, UA_Floater_MouseUp)
    OnMessage(0x0203, UA_Floater_MouseDown)
    OnMessage(0x0204, UA_Floater_RightDown)
    OnMessage(0x0205, UA_Floater_RightUp)
    OnMessage(0x0206, UA_Floater_RightDown)
    OnMessage(0x0207, UA_Floater_MiddleDown)
    OnMessage(0x0208, UA_Floater_MiddleUp)
    OnMessage(0x020A, UA_Floater_WheelMsg)
    if UA_ModuleEnabled("Floater") {
        UA_FP_StartExportWatch()
        UA_FB_RestorePinned()
        UA_Floater_Show()
    }
}

; One tray action uses the existing module lifecycle. It is not a second
; visibility flag, so watcher/bubble cleanup and persistence stay consistent.
UA_Floater_TrayToggle(*) {
    target := !UA_ModuleEnabled("Floater")
    UA_MM_SetEnabled("Floater", target)
    UA_Floater_UpdateTrayMenu()
}

UA_Floater_UpdateTrayMenu(*) {
    global UA_Floater_TrayLabel
    wanted := UA_ModuleEnabled("Floater") ? "Hide Floater" : "Show Floater"
    if wanted = UA_Floater_TrayLabel
        return
    try {
        A_TrayMenu.Rename(UA_Floater_TrayLabel, wanted)
        UA_Floater_TrayLabel := wanted
    } catch as err
        UA_Diag_Record("Floater", "Update tray visibility action", err)
}

UA_Floater_Enable(*) {
    global UA_Floater_Initialized
    if !UA_Floater_Initialized
        UA_Floater_Init()
    else {
        UA_Floater_Show()
        try UA_FP_StartExportWatch()
        try UA_FB_RestorePinned()
    }
}

UA_Floater_Disable(*) {
    global UA_Floater_Gui, UA_Floater_Panel, UA_Floater_Expanded, UA_Floater_Drag
    global UA_Floater_PendingClicks, UA_Floater_SuppressedClicks, UA_Floater_DropToast
    SetTimer(UA_Floater_DismissWatch, 0)
    SetTimer(UA_Floater_CheckTopmost, 0)
    UA_Floater_ZOrderState.Reset()
    UA_FH_Cancel()
    UA_FA_StopReaction()
    SetTimer(UA_Floater_HideDropFeedback, 0)
    try UA_DT_Revoke()
    try UA_FP_StopExportWatch()
    try UA_FB_Shutdown()
    try UA_FS_CloseAll()
    if IsObject(UA_Floater_DropToast)
        UA_Floater_DropToast.Hide()
    SetTimer(UA_Floater_FlushClicks, 0)
    UA_Floater_PendingClicks := Map()
    UA_Floater_SuppressedClicks := Map()
    if IsObject(UA_Floater_Gui)
        try UA_Floater_Gui.Hide()
    if IsObject(UA_Floater_Panel)
        try UA_Floater_Panel.Hide()
    UA_Floater_Expanded := false
    UA_Floater_Drag := 0
    if DllCall("GetCapture", "Ptr") = (IsObject(UA_Floater_Gui) ? UA_Floater_Gui.Hwnd : 0)
        DllCall("ReleaseCapture")
    UA_WD_RequestFollow()
}

UA_Floater_RegisterInsight(name, callback) {
    global UA_Floater_InsightProviders
    if Trim(name) = "" || !IsObject(callback) || !HasMethod(callback, "Call")
        throw ValueError("An insight requires a name and callback.")
    UA_Floater_InsightProviders[name] := callback
}

UA_Floater_GetInsights() {
    global UA_Floater_InsightProviders
    result := []
    for name, callback in UA_Floater_InsightProviders {
        try result.Push(String(callback.Call()))
        catch as err
            UA_Diag_Record("Floater", "Insight: " name, err)
    }
    return result
}

UA_Floater_AssetPath() => UA_FC_Current()["fallbackPath"]

UA_Floater_ApplySize(width) {
    global UA_Floater_DuckWidth, UA_Floater_DuckHeight, UA_Floater_ArtFallback
    global UA_Floater_Gui, UA_Floater_Config
    width := Max(48, Min(240, Integer(width)))
    UA_Floater_DuckWidth := width
    pack := UA_FC_Current()
    UA_Floater_DuckHeight := Round(width * pack["windowHeight"] / pack["windowWidth"])
    if IsObject(UA_Floater_Gui) {
        ; Keep the current top-left position, then clamp to this monitor.
        UA_Floater_Gui.Move(,, UA_Floater_DuckWidth, UA_Floater_DuckHeight)
        UA_Floater_Reposition()
        if UA_Floater_ArtFallback {
            ; Native Picture fallback for systems without GDI+.
            try UA_Floater_Gui["DuckArt"].Move(0, 0, UA_Floater_DuckWidth, UA_Floater_DuckHeight)
        }
        UA_Floater_SetOpacity(UA_Floater_Hovered)
        UA_FB_Reflow(true)
    }
}

UA_Floater_SettingsDialogOptions() {
    global UA_Floater_Editor
    if IsObject(UA_Floater_Editor) && IsObject(UA_Floater_Editor["gui"])
        return "+Owner" UA_Floater_Editor["gui"].Hwnd
    return ""
}


; Native WM_DROPFILES integration. References only: source files never move.
; Keep Shelf hidden and persist the entire batch once.
UA_Floater_OnDropFiles(guiObj, guiCtrlObj, droppedFiles, x, y) {
    if !UA_ModuleEnabled("Floater")
        return
    try {
        result := UA_Floater_AddDroppedPaths(droppedFiles)
        if UA_Floater_Expanded
            UA_Floater_RefreshInsights()
        feedback := UA_Floater_DropSummary(result)
        if result["saved"] {
            ; One success presentation: the actual updated Shelf container.
            ; No independent top-of-duck toast or parallel hover actions.
            UA_FH_Cancel()
            UA_FA_React("success")
            UA_Shelf_RevealBubbleNow()
        } else
            UA_Floater_ShowDropFeedback(feedback["text"], false)
    } catch as err {
        UA_Diag_Record("Floater", "Drop files into Shelf", err)
        UA_Floater_ShowDropFeedback("Could not add items to Shelf", false)
    }
}

; Character drops are Shelf input only. Its normal save/provider refresh
; remains responsible for presenting Shelf contents.
UA_Floater_OnDropText(droppedText) {
    global UA_Shelf_LoadError, UA_Shelf_Items
    if !UA_ModuleEnabled("Floater")
        return
    if Trim(droppedText, " `t`r`n") = ""
        return
    if !UA_ModuleEnabled("Shelf") || UA_Shelf_LoadError != "" {
        UA_Floater_ShowDropFeedback("Shelf is unavailable", false)
        return
    }
    try {
        inserted := UA_Shelf_AddText(droppedText, false)
        if inserted && !UA_Shelf_Save() {
            ; Unsaved new text cannot be presented as stored.
            UA_Shelf_Items.Pop()
            UA_Floater_ShowDropFeedback("Shelf could not save text", false)
            return
        }
        UA_Shelf_Populate()
        if inserted {
            UA_FH_Cancel()
            UA_FA_React("success")
            UA_Shelf_RevealBubbleNow()
        } else
            UA_Floater_ShowDropFeedback("Text already in Shelf", false)
    } catch as err {
        UA_Diag_Record("Floater", "Drop text into Shelf", err)
        UA_Floater_ShowDropFeedback("Could not add text to Shelf", false)
    }
}

UA_Floater_AddDroppedPaths(paths) {
    global UA_Shelf_Items, UA_Shelf_LoadError
    result := Map("added", 0, "duplicates", 0, "invalid", 0,
        "first", "", "saved", false, "reason", "")
    if !UA_ModuleEnabled("Shelf") {
        result["reason"] := "Shelf is disabled"
        return result
    }
    if UA_Shelf_LoadError != "" {
        result["reason"] := "Shelf data could not be loaded"
        return result
    }
    if !(paths is Array)
        return result

    for path in paths {
        if !FileExist(path) {
            result["invalid"] += 1
            continue
        }
        if UA_Shelf_AddPath(path, false) {
            result["added"] += 1
            if result["first"] = "" {
                SplitPath(path, &name)
                result["first"] := name != "" ? name : path
            }
        } else
            result["duplicates"] += 1
    }

    if result["added"] {
        if !UA_Shelf_Save() {
            ; UA_Shelf_AddPath mutates the in-memory list. Do not report
            ; success or leave unsaved references behind if persistence fails.
            Loop result["added"]
                UA_Shelf_Items.Pop()
            result["added"] := 0
            result["reason"] := "Shelf could not save"
        } else
            result["saved"] := true
        UA_Shelf_Populate()
    }
    return result
}

UA_Floater_DropSummary(result) {
    if result["reason"] != ""
        return Map("text", result["reason"], "success", false)
    if result["saved"] {
        count := result["added"]
        if count = 1 && !result["duplicates"] && !result["invalid"]
            label := "Added to Shelf: " SubStr(result["first"], 1, 33)
        else {
            label := "Added " count " item" (count = 1 ? "" : "s") " to Shelf"
            if result["duplicates"]
                label .= "  (" result["duplicates"] " already saved)"
        }
        return Map("text", label, "success", true)
    }
    if result["duplicates"]
        return Map("text", "Already in Shelf", "success", false)
    return Map("text", "No supported files or folders", "success", false)
}

UA_Floater_ShowDropFeedback(message, success := true) {
    global UA_Floater_Gui, UA_Floater_DropToast, UA_Floater_DropToastText
    if !UA_ModuleEnabled("Floater") || !IsObject(UA_Floater_Gui)
        return
    if !IsObject(UA_Floater_DropToast) {
        toast := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000", "Floater feedback")
        Theme.ApplyWindow(toast)
        toast.BackColor := Theme.Get("SurfaceElevated")
        toast.MarginX := 0, toast.MarginY := 0
        toast.SetFont("s9", "Segoe UI")
        UA_Floater_DropToastText := toast.AddText("x12 y9 w306 h34 +0x200 c"
            Theme.Get("Success") " BackgroundTrans", "")
        UA_Floater_DropToast := toast
    }
    UA_Floater_DropToastText.Opt("c" Theme.Get(success ? "Success" : "TextSecondary"))
    UA_Floater_DropToastText.Text := message
    ; The duck pose completes the drop: success when the item was saved,
    ; attention when it was refused (duplicate, save failure, ...). A
    ; held receiving pose is superseded here; callers using this toast
    ; outside a drop get the same short event reaction.
    if success
        UA_FA_React("success")
    else
        UA_FA_React("attention")
    ; Fit the box to the message with the real font metrics instead of
    ; a fixed slab; long failure messages still wrap inside the cap.
    toastWidth := Max(150, Min(330, 30 + UA_FB_TextPxWidth(message)))
    toastHeight := 52
    UA_Floater_DropToastText.Move(12, 9, toastWidth - 24, 34)
    duck := UA_FL_WindowRect(UA_Floater_Gui.Hwnd)
    work := UA_FL_WorkAreaFor(UA_Floater_Gui.Hwnd)
    if !IsObject(duck)
        return
    ; Reserve the duck, its dock and every visible bubble: the toast must
    ; not overtake any of them, it slots into the remaining space.
    DetectHiddenWindows true
    protected := UA_Dock_ProtectedRect(duck)
    for bubble in UA_FB_Bubbles {
        if !bubble["visible"] || bubble["state"] = "icon" || !IsObject(bubble["ctrl"])
            continue
        hwnd := bubble["ctrl"]["gui"].Hwnd
        if !DllCall("IsWindowVisible", "Ptr", hwnd)
            continue
        rect := UA_FL_WindowRect(hwnd)
        if !IsObject(rect)
            continue
        protected := Map("left", Min(protected["left"], rect["left"]),
            "top", Min(protected["top"], rect["top"]),
            "right", Max(protected["right"], rect["right"]),
            "bottom", Max(protected["bottom"], rect["bottom"]))
    }
    place := UA_FL_Place(protected, toastWidth, toastHeight, work, 10)
    if !IsObject(place)
        place := UA_FL_Place(duck, toastWidth, toastHeight, work, 10)
    if !IsObject(place)
        return
    UA_Floater_DropToast.Show("NA x" place["x"] " y" place["y"] " w"
        place["maxW"] " h" place["maxH"])
    ; Fade in only where motion is on; otherwise the window appears at
    ; full strength exactly where it is.
    hwnd := UA_Floater_DropToast.Hwnd
    fadeMs := UA_FM_Duration("fade")
    WinSetTransparent(fadeMs ? 0 : 255, "ahk_id " hwnd)
    UA_FM_Start(hwnd, "", "", fadeMs ? 0 : 255, "", "", 255, fadeMs)
    SetTimer(UA_Floater_HideDropFeedback, -2200)
}

UA_Floater_HideDropFeedback() {
    global UA_Floater_DropToast
    if !IsObject(UA_Floater_DropToast)
        return
    hwnd := UA_Floater_DropToast.Hwnd
    if !DllCall("IsWindowVisible", "Ptr", hwnd)
        return
    fadeMs := UA_FM_Duration("fade")
    if !fadeMs {
        UA_Floater_DropToast.Hide()
        return
    }
    fromOpacity := 255
    try {
        alpha := WinGetTransparent("ahk_id " hwnd)
        if IsNumber(alpha)
            fromOpacity := alpha
    }
    UA_FM_Start(hwnd, "", "", fromOpacity, "", "", 0, fadeMs,
        0, 0, UA_Floater_HideDropToastDone.Bind(hwnd))
}

UA_Floater_HideDropToastDone(hwnd) {
    global UA_Floater_DropToast
    if IsObject(UA_Floater_DropToast) && hwnd && UA_Floater_DropToast.Hwnd = hwnd {
        WinSetTransparent(255, "ahk_id " hwnd)
        UA_Floater_DropToast.Hide()
    }
}

;=======================================================================
; NATIVE OLE DROP TARGET (duck pre-drop feedback)
; Explorer drags are OLE drops, so WM_DROPFILES never lets the duck
; react before the release. A minimal IDropTarget gives DragEnter /
; DragOver / DragLeave for genuine feedback on compatible CF_HDROP
; content and routes the drop through the same Shelf path API as the
; legacy DropFiles handler. Selected-text drops report DROPEFFECT_NONE.
;=======================================================================
global UA_DT_Callbacks := []
global UA_DT_Vtbl := 0
global UA_DT_Object := 0
global UA_DT_Registered := 0
global UA_DT_Hovering := false
global UA_DT_Compatible := false
global UA_DT_Mode := ""
global UA_DT_TextFormat := 0
global UA_DT_CueText := 0
global UA_DT_CueGui := 0

UA_DT_Install(hwnd) {
    global UA_DT_Callbacks, UA_DT_Vtbl, UA_DT_Object, UA_DT_Registered
    if UA_DT_Registered || !hwnd || A_PtrSize != 8
        return false
    ; GUID prefix match: {00000000-...}=IUnknown, {00000122-...}=IDropTarget.
    ; The trailing 8 bytes of both are identical (standard IID suffix).
    static iidSuffix := 0x46000000000000C0
    try {
        DllCall("ole32\OleInitialize", "Ptr", 0, "HRESULT")
        specs := [[UA_DT_QueryInterface, 3], [UA_DT_AddRef, 1], [UA_DT_Release, 1],
            [UA_DT_DragEnter, 5], [UA_DT_DragOver, 4], [UA_DT_DragLeave, 1], [UA_DT_Drop, 5]]
        UA_DT_Callbacks := [], UA_DT_Vtbl := Buffer(7 * A_PtrSize, 0)
        for index, spec in specs {
            cb := CallbackCreate(spec[1], , spec[2])
            UA_DT_Callbacks.Push(cb)
            NumPut("Ptr", cb, UA_DT_Vtbl, (index - 1) * A_PtrSize)
        }
        UA_DT_Object := Buffer(A_PtrSize, 0)
        NumPut("Ptr", UA_DT_Vtbl.Ptr, UA_DT_Object)
        if DllCall("ole32\RegisterDragDrop", "Ptr", hwnd, "Ptr", UA_DT_Object.Ptr, "HRESULT") < 0
            return false
        UA_DT_Registered := hwnd
        return true
    } catch as err {
        UA_Diag_Record("Floater", "Install drop target", err)
        return false
    }
}

; Cleanup on module disable; callbacks stay resident for re-enable.
UA_DT_Revoke() {
    global UA_DT_Registered
    if UA_DT_Registered {
        try DllCall("ole32\RevokeDragDrop", "Ptr", UA_DT_Registered, "Int")
        UA_DT_Registered := 0
        UA_DT_SetHover(false)
    }
}

UA_DT_SetHover(on, viaDrop := false) {
    global UA_DT_Hovering, UA_DT_CueGui, UA_Floater_Gui, UA_DT_CueText, UA_DT_Mode
    if on {
        UA_FH_Cancel()
        ; Hold the receiving pose while the item stays over the duck;
        ; the drop result decides success/attention afterwards.
        UA_FA_Hold("receiving")
    }
    UA_DT_Hovering := !!on
    if !UA_ModuleEnabled("Floater")
        on := false
    try UA_Floater_SetOpacity(on ? true : UA_Floater_Hovered)
    if !on {
        if IsObject(UA_DT_CueGui)
            UA_DT_CueGui.Hide()
        ; A dropped release hands the pose over to success directly;
        ; anything else (moved away, drag cancelled) falls back to the
        ; pointer-appropriate pose. The success reaction on a dropped,
        ; refused batch supersedes this from the drop handlers.
        UA_FA_EndHold(viaDrop ? "success" : "")
        return
    }
    if !IsObject(UA_Floater_Gui)
        return
    if !IsObject(UA_DT_CueGui) {
        cue := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x20 +E0x08000000", "Floater drop cue")
        Theme.ApplyWindow(cue)
        cue.BackColor := Theme.Get("SurfaceElevated")
        cue.SetFont("s9 bold c" Theme.Get("Success"), "Segoe UI")
        UA_DT_CueText := cue.AddText("x8 y5 w134 h23 Center BackgroundTrans", "↓  Drop to Shelf")
        UA_DT_CueGui := cue
    }
    UA_DT_CueText.Text := UA_DT_Mode = "text" ? "↓  Save text to Shelf" : "↓  Drop to Shelf"
    rect := UA_FL_WindowRect(UA_Floater_Gui.Hwnd)
    if !IsObject(rect)
        return
    work := UA_FL_WorkAreaFor(UA_Floater_Gui.Hwnd)
    pos := UA_FL_Place(rect, 150, 34, work)
    if !IsObject(pos)
        return
    UA_DT_CueGui.Show("NA x" pos["x"] " y" pos["y"] " w"
        pos["maxW"] " h" pos["maxH"])
}

UA_DT_FormatEtc(cfFormat := 15) {
    ; FORMATETC {cfFormat, ptd=NULL, dwAspect, lindex, tymed} (x64: 32 bytes).
    fmt := Buffer(32, 0)
    NumPut("UShort", cfFormat, fmt)
    NumPut("UInt", 1, fmt, 16)  ; DVASPECT_CONTENT
    NumPut("Int", -1, fmt, 20)  ; lindex
    NumPut("UInt", 1, fmt, 24)  ; TYMED_HGLOBAL
    return fmt
}

UA_DT_HasFormat(pDataObj, cfFormat) {
    if !pDataObj
        return false
    try {
        query := NumGet(NumGet(pDataObj, "Ptr"), 5 * A_PtrSize, "Ptr")
        requestedFormat := UA_DT_FormatEtc(cfFormat)
        ; QueryGetData returns a negative HRESULT for an unsupported format.
        return DllCall(query, "Ptr", pDataObj, "Ptr", requestedFormat.Ptr, "Int") = 0
    } catch
        return false
}

UA_DT_HasFiles(pDataObj) => UA_DT_HasFormat(pDataObj, 15)

; IDataObject::GetData returns STGMEDIUM with a caller-owned HGLOBAL.
; The text is copied before ReleaseStgMedium. Do not access source data
; after the OLE Drop callback exits.
UA_DT_ReadText(pDataObj, cfFormat) {
    if !pDataObj || (cfFormat != 13 && cfFormat != 1)
        return ""
    medium := Buffer(24, 0)
    populated := false
    try {
        getData := NumGet(NumGet(pDataObj, "Ptr"), 3 * A_PtrSize, "Ptr")
        requestedFormat := UA_DT_FormatEtc(cfFormat)
        if DllCall(getData, "Ptr", pDataObj, "Ptr", requestedFormat.Ptr,
            "Ptr", medium.Ptr, "Int") != 0
            return ""
        populated := true
        hGlobal := NumGet(medium, 8, "Ptr")
        if !hGlobal
            return ""
        size := DllCall("kernel32\GlobalSize", "Ptr", hGlobal, "UPtr")
        if !size || size > 1048576
            return ""
        ptr := DllCall("kernel32\GlobalLock", "Ptr", hGlobal, "Ptr")
        if !ptr
            return ""
        try {
            if cfFormat = 13 {
                ; Bound the read to allocated UTF-16 chars.
                droppedText := StrGet(ptr, Floor(size / 2), "UTF-16")
            } else
                droppedText := StrGet(ptr, size, "CP0")
            return RTrim(droppedText, Chr(0))
        } finally DllCall("kernel32\GlobalUnlock", "Ptr", hGlobal)
    } catch as err {
        UA_Diag_Record("Floater", "Read dropped text", err)
        return ""
    } finally {
        if populated
            DllCall("ole32\ReleaseStgMedium", "Ptr", medium.Ptr)
    }
}

UA_DT_QueryInterface(this, riid, ppv) {
    ; Match IUnknown {00000000-...} and IDropTarget {00000122-...}; the
    ; trailing 8 bytes of both IIDs are the standard suffix.
    if NumGet(riid, 8, "UInt64") != 0x46000000000000C0
        return 0x80004002 ; E_NOINTERFACE
    head := NumGet(riid, 0, "UInt64")
    if head != 0x0 && head != 0x0000000000000122
        return 0x80004002
    NumPut("Ptr", this, ppv)
    UA_DT_AddRef(this)
    return 0
}

UA_DT_AddRef(this) {
    static refs := 0
    refs++
    return refs
}

UA_DT_Release(this) {
    ; Windows releases its registration reference; the object stays
    ; resident for the script lifetime so re-enabling never dangles.
    return 1
}

UA_DT_DragEnter(this, pDataObj, grfKeyState, ptl, pdwEffect) {
    global UA_DT_Compatible, UA_DT_Mode, UA_DT_TextFormat
    UA_DT_Mode := "", UA_DT_TextFormat := 0
    if UA_DT_HasFormat(pDataObj, 15)
        UA_DT_Mode := "files"
    else if UA_DT_HasFormat(pDataObj, 13) {
        UA_DT_Mode := "text"
        UA_DT_TextFormat := 13
    } else if UA_DT_HasFormat(pDataObj, 1) {
        UA_DT_Mode := "text"
        UA_DT_TextFormat := 1
    }
    UA_DT_Compatible := UA_DT_Mode != ""
    NumPut("UInt", UA_DT_Compatible ? 1 : 0, pdwEffect)
    SetTimer(() => UA_DT_SetHover(UA_DT_Compatible), -1)
    return 0
}

UA_DT_DragOver(this, grfKeyState, ptl, pdwEffect) {
    global UA_DT_Compatible
    NumPut("UInt", UA_DT_Compatible ? 1 : 0, pdwEffect)
    return 0
}

UA_DT_DragLeave(this) {
    global UA_DT_Compatible, UA_DT_Mode, UA_DT_TextFormat
    UA_DT_Compatible := false, UA_DT_Mode := "", UA_DT_TextFormat := 0
    SetTimer(() => UA_DT_SetHover(false), -1)
    return 0
}

UA_DT_Drop(this, pDataObj, grfKeyState, ptl, pdwEffect) {
    global UA_DT_Compatible, UA_DT_Mode, UA_DT_TextFormat
    accepted := UA_DT_Compatible
    mode := UA_DT_Mode, textFormat := UA_DT_TextFormat
    UA_DT_Compatible := false, UA_DT_Mode := "", UA_DT_TextFormat := 0
    NumPut("UInt", accepted ? 1 : 0, pdwEffect)
    SetTimer(() => UA_DT_SetHover(false, true), -1)
    if !accepted
        return 0
    if mode = "text" {
        droppedText := UA_DT_ReadText(pDataObj, textFormat)
        if Trim(droppedText) != ""
            SetTimer(UA_Floater_OnDropText.Bind(droppedText), -1)
        else
            NumPut("UInt", 0, pdwEffect)
        return 0
    }
    paths := []
    try {
        medium := Buffer(24, 0) ; STGMEDIUM (x64)
        getData := NumGet(NumGet(pDataObj, "Ptr"), 3 * A_PtrSize, "Ptr") ; GetData
        cfHdropFormatEtc := UA_DT_FormatEtc()
        if DllCall(getData, "Ptr", pDataObj, "Ptr", cfHdropFormatEtc.Ptr, "Ptr", medium.Ptr, "Int") = 0 {
            hDrop := NumGet(medium, 8, "Ptr")
            if hDrop {
                count := DllCall("shell32\DragQueryFileW", "Ptr", hDrop, "UInt", 0xFFFFFFFF, "Ptr", 0, "UInt", 0, "UInt")
                buf := Buffer(4096, 0)
                Loop count {
                    len := DllCall("shell32\DragQueryFileW", "Ptr", hDrop, "UInt", A_Index - 1, "Ptr", buf.Ptr, "UInt", 2048, "UInt")
                    if len
                        paths.Push(StrGet(buf.Ptr, len, "UTF-16"))
                }
            }
            DllCall("ole32\ReleaseStgMedium", "Ptr", medium.Ptr)
        }
    } catch as err
        UA_Diag_Record("Floater", "Read dropped files", err)
    if paths.Length
        SetTimer(() => UA_Floater_OnDropFiles(0, 0, paths, 0, 0), -1)
    else
        NumPut("UInt", 0, pdwEffect)
    return 0
}



UA_Floater_Show(*) {
    global UA_Floater_Gui, UA_Floater_Panel, UA_Floater_Config, UA_Floater_DuckWidth, UA_Floater_DuckHeight
    global UA_Floater_Buttons, UA_Floater_HoverButtons, UA_Floater_InsightControls, UA_Floater_ArtFallback, UA_Floater_RightClickHint
    if !UA_ModuleEnabled("Floater")
        return
    if !IsObject(UA_Floater_Gui) {
        asset := UA_Floater_AssetPath()
        if !FileExist(asset) {
            UA_Item_Notify("Floater duck image is missing: " asset)
            return
        }
        duck := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x80000 +E0x08000000", "Floater")
        duck.MarginX := 0, duck.MarginY := 0
        ; Indexed PNG includes a real alpha channel. Render to a per-pixel
        ; layered window, not onto a magenta chroma-key background.
        if !UA_FA_Init() {
            UA_Floater_ArtFallback := true
            duck.BackColor := "FF00FF"
            duck.AddPicture("vDuckArt x0 y0 w" UA_Floater_DuckWidth " h" UA_Floater_DuckHeight, asset)
        }
        ; Native Explorer files/folders are handled by the same Shelf path API
        ; used by the regular Shelf drop handler (no OLE/text drag support).
        duck.OnEvent("DropFiles", UA_Floater_OnDropFiles)
        ; OLE drop target for genuine pre-drop feedback on Explorer drags;
        ; legacy (non-OLE) drops keep arriving as DropFiles events.
        UA_DT_Install(duck.Hwnd)
        ; Context menu invocation is bound to configurable right-click gestures.
        UA_Floater_Gui := duck
    }
    if !IsObject(UA_Floater_Panel) {
        p := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000", "Floater actions")
        p.MarginX := 0, p.MarginY := 0
        Theme.ApplyWindow(p)
        p.BackColor := Theme.Get("SurfaceElevated")
        p.SetFont("s12 bold c" Theme.Get("TextPrimary"), "Segoe UI")
        p.AddText("x18 y16 w240 h27 BackgroundTrans", "Floater")
        p.SetFont("s9 norm c" Theme.Get("Accent"), "Segoe UI")
        ; Native button control instead of static SS_NOTIFY text: the
        ; non-activating Floater panel must still dispatch BN_CLICKED reliably.
        editControl := p.AddButton("x262 y14 w66 h29", "Edit...")
        editControl.OnEvent("Click", UA_Floater_OpenSettings)
        p.SetFont("s9 norm c" Theme.Get("TextSecondary"), "Segoe UI")
        UA_Floater_RightClickHint := p.AddText("x18 y48 w300 h20 BackgroundTrans")
        p.SetFont("s9 c" Theme.Get("TextPrimary"), "Segoe UI")
        UA_Floater_InsightControls := [
            p.AddText("x16 y78 w147 h30 +0x200 Center c" Theme.Get("TextPrimary") " Background" Theme.Get("Surface"), "Shelf: 0"),
            p.AddText("x173 y78 w147 h30 +0x200 Center c" Theme.Get("TextPrimary") " Background" Theme.Get("Surface"), "Queue: 0"),
            p.AddText("x18 y115 w302 h23 c" Theme.Get("TextSecondary") " BackgroundTrans", "Ready"),
            p.AddText("x18 y141 w300 h20 c" Theme.Get("TextMuted") " BackgroundTrans", "QUICK ACTIONS")
        ]
        UA_Floater_Buttons := []
        UA_Floater_HoverButtons := []
        Loop 6 {
            index := A_Index
            rowY := 164 + (index - 1) * 47
            normal := p.AddText("x16 y" rowY " w304 h42 +0x100 +0x200 c" Theme.Get("TextPrimary") " Background" Theme.Get("Surface"), "")
            normal.OnEvent("Click", UA_Floater_Run.Bind(index))
            highlight := p.AddText("x16 y" rowY " w304 h42 +0x100 +0x200 c" Theme.Get("TextPrimary") " Background" Theme.Get("Hover") " Hidden", "")
            highlight.OnEvent("Click", UA_Floater_Run.Bind(index))
            UA_Floater_Buttons.Push(normal)
            UA_Floater_HoverButtons.Push(highlight)
        }
        p.OnEvent("ContextMenu", UA_Floater_ContextMenu)
        UA_Floater_Panel := p
    }
    UA_Floater_Render(false)
    ; Recheck the actual stacking state only while the character is enabled.
    UA_Floater_ZOrderState.Reset()
    SetTimer(UA_Floater_CheckTopmost, 1000)
    UA_FA_ScheduleRest()  ; starts active-idle poses before eventual sleep
    UA_WD_RequestFollow()
}

; Windows topmost is a z-order band, not a guarantee that this window
; is above every other member of the band. A window can also lose the
; WS_EX_TOPMOST bit. Repair actual loss/overlap without activating,
; moving, repainting, or showing the duck. Keep the existing popup/menu
; layering separate; do not raise over our own active dialogs.
class UA_Floater_ZOrderState {
    static Blocker := 0
    static BlockerSince := 0
    static LastAttempt := 0
    static LastFailure := 0
    ; Current-session diagnostic only. No window titles or content.
    static LastRecovery := ""
    static Repairing := false
    static Yielded := false
    static Reset() {
        this.Blocker := 0
        this.BlockerSince := 0
        this.LastAttempt := 0
        this.LastFailure := 0
        this.Yielded := false
    }
}

UA_Floater_TopmostDiagnostic() => UA_Floater_ZOrderState.LastRecovery

UA_Floater_TopmostStyle(windowHwnd) {
    ; GetWindowLongW is sufficient for the 32-bit GWL_EXSTYLE field.
    return !!(DllCall("user32\GetWindowLongW", "Ptr", windowHwnd, "Int", -20, "UInt") & 0x8)
}

UA_Floater_ZOrderInteractionBusy() {
    global UA_Floater_Drag, UA_FB_Drag
    ; Do not interrupt any active pointer gesture or drag/drop operation.
    if IsObject(UA_Floater_Drag) || IsObject(UA_FB_Drag) || UA_Floater_MenuState.Open
        || GetKeyState("LButton", "P") || GetKeyState("RButton", "P") || GetKeyState("MButton", "P")
        return true
    ; GUI_INMOVESIZE / GUI_INMENUMODE / GUI_SYSTEMMENUMODE /
    ; GUI_POPUPMENUMODE: don't cover system menus, menus or active resizing.
    threadInfo := Buffer(8 + 6 * A_PtrSize + 16, 0)
    NumPut("UInt", threadInfo.Size, threadInfo, 0)
    if DllCall("user32\GetGUIThreadInfo", "UInt", 0, "Ptr", threadInfo, "Int")
        && (NumGet(threadInfo, 4, "UInt") & 0x1E)
        return true
    return false
}

UA_Floater_OwnForeground(foregroundHwnd) {
    if foregroundHwnd {
        foregroundPid := 0
        DllCall("user32\GetWindowThreadProcessId", "Ptr", foregroundHwnd, "UInt*", &foregroundPid, "UInt")
        if foregroundPid = DllCall("kernel32\GetCurrentProcessId", "UInt")
            return true
    }
    return false
}

; Look only at windows above the duck, not all open windows. Require a
; visible overlapping external window, excluding shell/menu/tooltip
; classes and click-through overlays. Bound enumeration for handle races.
UA_Floater_AboveBlocker(duckHwnd) {
    duckRect := UA_FL_WindowRect(duckHwnd)
    if !IsObject(duckRect)
        return 0
    ownPid := DllCall("kernel32\GetCurrentProcessId", "UInt")
    aboveHwnd := duckHwnd
    Loop 128 {
        ; GW_HWNDPREV = the window immediately above this one in z-order.
        nextHwnd := DllCall("user32\GetWindow", "Ptr", aboveHwnd, "UInt", 3, "Ptr")
        if !nextHwnd || nextHwnd = duckHwnd || nextHwnd = aboveHwnd
            break
        aboveHwnd := nextHwnd
        if !DllCall("user32\IsWindowVisible", "Ptr", aboveHwnd, "Int")
            || DllCall("user32\IsIconic", "Ptr", aboveHwnd, "Int")
            continue
        abovePid := 0
        DllCall("user32\GetWindowThreadProcessId", "Ptr", aboveHwnd, "UInt*", &abovePid, "UInt")
        if !abovePid || abovePid = ownPid
            continue
        aboveStyle := DllCall("user32\GetWindowLongW", "Ptr", aboveHwnd, "Int", -20, "UInt")
        if aboveStyle & 0x20 ; WS_EX_TRANSPARENT
            continue
        aboveRect := UA_FL_WindowRect(aboveHwnd)
        if !IsObject(aboveRect) || !UA_FL_RectOverlap(duckRect, aboveRect)
            continue
        aboveClass := ""
        try aboveClass := WinGetClass("ahk_id " aboveHwnd)
        if aboveClass = "" || InStr("|#32768|tooltips_class32|Shell_TrayWnd|Shell_SecondaryTrayWnd|Progman|WorkerW|SysShadow|",
            "|" aboveClass "|")
            continue
        aboveCloaked := 0
        if DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", aboveHwnd, "UInt", 14,
            "UInt*", &aboveCloaked, "UInt", 4, "Int") = 0 && aboveCloaked
            continue
        return aboveHwnd
    }
    return 0
}

UA_Floater_CheckTopmost(*) {
    global UA_Floater_Gui
    if !UA_ModuleEnabled("Floater") || !IsObject(UA_Floater_Gui)
        || UA_Floater_ZOrderState.Repairing
        return
    duckHwnd := UA_Floater_Gui.Hwnd
    if !DllCall("user32\IsWindowVisible", "Ptr", duckHwnd, "Int")
        || DllCall("user32\IsIconic", "Ptr", duckHwnd, "Int")
        return
    if UA_Floater_ZOrderInteractionBusy()
        return
    active := DllCall("user32\GetForegroundWindow", "Ptr")
    if active && active != duckHwnd {
        foregroundTitle := "", foregroundProcess := ""
        try foregroundTitle := WinGetTitle("ahk_id " active)
        try foregroundProcess := WinGetProcessName("ahk_id " active)
        if (foregroundTitle = "Unified Inbox Viewer" || foregroundTitle = "File Shelf"
            || foregroundProcess = "CalculatorApp.exe"
            || (foregroundProcess = "ApplicationFrameHost.exe" && foregroundTitle = "Calculator")) {
            if UA_Floater_TopmostStyle(duckHwnd) {
                WinSetAlwaysOnTop(0, "ahk_id " duckHwnd)
                UA_Floater_ZOrderState.Yielded := true
            }
            return
        }
    }
    if UA_Floater_OwnForeground(active)
        return
    if UA_Floater_ZOrderState.Yielded {
        WinSetAlwaysOnTop(1, "ahk_id " duckHwnd)
        UA_Floater_ZOrderState.Yielded := false
        return
    }
    UA_Floater_ZOrderState.Repairing := true
    try {
        nowTick := A_TickCount
        lostStyle := !UA_Floater_TopmostStyle(duckHwnd)
        started := UA_Diag_NowMs()
        blockerHwnd := lostStyle ? -1 : UA_Floater_AboveBlocker(duckHwnd)
        UA_Diag_PerfRecord("Floater overlap check (ms)", UA_Diag_NowMs() - started)
        if !blockerHwnd {
            UA_Floater_ZOrderState.Blocker := 0
            UA_Floater_ZOrderState.BlockerSince := 0
            return
        }
        if blockerHwnd != UA_Floater_ZOrderState.Blocker {
            UA_Floater_ZOrderState.Blocker := blockerHwnd
            UA_Floater_ZOrderState.BlockerSince := nowTick
            ; Real overlap must persist for a second tick to avoid
            ; fighting transient notifications or normal app switches.
            if !lostStyle
                return
        }
        if !lostStyle && nowTick - UA_Floater_ZOrderState.BlockerSince < 800
            return
        ; Bounded retries: another program may repeatedly assert topmost.
        ; Never create a tight z-order tug of war. A fresh obstruction can
        ; recover after the global cooldown; persistent ones retry slowly.
        if UA_Floater_ZOrderState.LastAttempt
            && nowTick - UA_Floater_ZOrderState.LastAttempt < 5000
            return
        if !UA_ModuleEnabled("Floater") || !DllCall("user32\IsWindowVisible", "Ptr", duckHwnd, "Int")
            return
        UA_Floater_ZOrderState.LastAttempt := nowTick
        ; HWND_TOPMOST=-1, NOMOVE|NOSIZE|NOACTIVATE|NOOWNERZORDER.
        ; Deliberately omit NOZORDER and SHOWWINDOW.
        if !DllCall("user32\SetWindowPos", "Ptr", duckHwnd, "Ptr", -1,
            "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x213, "Int")
            throw OSError()
        if !UA_Floater_TopmostStyle(duckHwnd)
            throw Error("The character did not retain its topmost window style.")
        recoveryReason := lostStyle ? "Topmost style was missing" : "Overlapping window above character"
        if !lostStyle {
            blockerExe := ""
            try blockerExe := WinGetProcessName("ahk_id " blockerHwnd)
            if blockerExe != ""
                recoveryReason .= " (" blockerExe ")"
        }
        UA_Floater_ZOrderState.LastRecovery := FormatTime(, "yyyy-MM-dd HH:mm:ss") ": " recoveryReason
        UA_Diag_PerfRecord(lostStyle ? "Floater: topmost style recovery" : "Floater: z-order recovery", A_TickCount - nowTick)
    } catch as zErr {
        if !UA_Floater_ZOrderState.LastFailure || A_TickCount - UA_Floater_ZOrderState.LastFailure >= 60000 {
            UA_Floater_ZOrderState.LastFailure := A_TickCount
            UA_Diag_Record("Floater", "Restore always-on-top", zErr)
        }
    } finally UA_Floater_ZOrderState.Repairing := false
}

UA_Floater_StartPosition() {
    global UA_Floater_Config, UA_Floater_DuckWidth, UA_Floater_DuckHeight
    x := UA_Floater_Config["x"], y := UA_Floater_Config["y"]
    left := SysGet(76), top := SysGet(77)
    if x = -1
        x := left + SysGet(78) - UA_Floater_DuckWidth - 24
    if y = -1
        y := top + 140
    ; Clamp into the actual work area of the monitor holding the duck so
    ; secondary monitors and taskbars are respected (was virtual-desktop only).
    work := UA_FL_MonitorRect(UA_FL_MonitorFromPoint(x + UA_Floater_DuckWidth // 2,
        y + UA_Floater_DuckHeight // 2), true)
    if !IsObject(work)
        work := Map("left", left, "top", top, "right", left + SysGet(78), "bottom", top + SysGet(79))
    pos := UA_FL_ClampRect(Map("x", x, "y", y), UA_Floater_DuckWidth, UA_Floater_DuckHeight, work)
    return [pos["x"], pos["y"]]
}

UA_Floater_Render(expanded) {
    global UA_Floater_Gui, UA_Floater_Panel, UA_Floater_Expanded, UA_Floater_HoverRow
    global UA_Floater_DuckWidth, UA_Floater_DuckHeight, UA_Floater_Config
    if !IsObject(UA_Floater_Gui)
        return
    UA_Floater_Expanded := !!expanded
    if UA_Floater_Expanded {
        UA_FH_Cancel()
        UA_Floater_UpdateRows()
        UA_Floater_RefreshInsights()
        UA_Floater_PositionPanel()
        SetTimer(UA_Floater_DismissWatch, 85)
    } else {
        if !UA_FS_AnyVisible()
            SetTimer(UA_Floater_DismissWatch, 0)
        UA_Floater_HoverRow := 0
        if IsObject(UA_Floater_Panel)
            UA_Floater_Panel.Hide()
    }
    pos := UA_Floater_StartPosition()
    UA_Floater_Gui.Show("NA x" pos[1] " y" pos[2] " w" UA_Floater_DuckWidth " h" UA_Floater_DuckHeight)
    UA_Floater_SetOpacity(UA_Floater_Hovered)
}

UA_Floater_PositionPanel() {
    global UA_Floater_Gui, UA_Floater_Panel, UA_Floater_PanelWidth
    global UA_Floater_Config, UA_Floater_Buttons, UA_Floater_HoverButtons, UA_Floater_PanelScrollMax
    if !IsObject(UA_Floater_Gui) || !IsObject(UA_Floater_Panel)
        return
    ; Shared layout engine: the monitor's real work area, flipping left
    ; near the right edge and upward near the bottom edge.
    duck := UA_FL_WindowRect(UA_Floater_Gui.Hwnd)
    work := UA_FL_WorkAreaFor(UA_Floater_Gui.Hwnd)
    if !IsObject(duck)
        return
    place := UA_FL_DashboardLayout(duck, work, UA_Floater_PanelWidth,
        UA_Floater_Config["items"].Length, A_ScreenDPI / 96)
    UA_Floater_ScrollPanel(0)
    for index, button in UA_Floater_Buttons {
        y := 164 + (index - 1) * place["rowPitch"]
        button.Move(, y, , place["rowPitch"] - 5)
        UA_Floater_HoverButtons[index].Move(, y, , place["rowPitch"] - 5)
    }
    UA_Floater_PanelScrollMax := place["scrollMax"]
    UA_Floater_Panel.Show("NA x" place["x"] " y" place["y"]
        " w" UA_Floater_PanelWidth " h" place["height"])
    WinSetTransparent(247, "ahk_id " UA_Floater_Panel.Hwnd)
}

UA_Floater_ScrollPanel(offset) {
    global UA_Floater_Panel, UA_Floater_PanelScroll, UA_Floater_PanelScrollMax
    offset := Max(0, Min(UA_Floater_PanelScrollMax, offset))
    shift := UA_Floater_PanelScroll - offset
    if !shift
        return
    for control in UA_Floater_Panel {
        control.GetPos(, &y)
        control.Move(, y + shift)
    }
    UA_Floater_PanelScroll := offset
}

; Re-clamp everything after a display/layout change; called on demand
; from the shared layout hooks, never from a polling loop.
UA_Floater_Reposition() {
    global UA_Floater_Gui, UA_Floater_Config, UA_Floater_ConfigFile
    global UA_Floater_Expanded, UA_Floater_Initialized
    if !UA_Floater_Initialized || !IsObject(UA_Floater_Gui) || !WinExist("ahk_id " UA_Floater_Gui.Hwnd)
        return
    WinGetPos(&x, &y, &w, &h, "ahk_id " UA_Floater_Gui.Hwnd)
    pos := UA_FL_ClampRect(Map("x", x, "y", y), w, h, UA_FL_WorkAreaFor(UA_Floater_Gui.Hwnd))
    if pos["x"] != x || pos["y"] != y {
        UA_Floater_Gui.Move(pos["x"], pos["y"])
        UA_Floater_Config["x"] := pos["x"], UA_Floater_Config["y"] := pos["y"]
        UA_Config_Write(UA_Floater_ConfigFile, UA_Floater_Config)
    }
    if UA_Floater_Expanded
        UA_Floater_PositionPanel()
}

UA_Floater_Toggle(*) {
    global UA_Floater_Expanded, UA_Floater_SourceContext
    if !UA_Floater_Expanded
        UA_Floater_SourceContext := UA_Floater_Context()
    UA_Floater_Render(!UA_Floater_Expanded)
}

UA_Floater_ActionGlyph(item) {
    action := item.Get("action", ""), kind := item.Get("type", "")
    if InStr(action, "shelf")
        return "▣"
    if action = "quick_access_popup"
        return "◈"
    if action = "pie_launcher"
        return "◎"
    if action = "action_palette"
        return "⌕"
    if action = "window_last" || kind = "app_switch"
        return "↶"
    if kind = "shortcut" || kind = "send"
        return "⌘"
    if kind = "app_launch" || kind = "app_open"
        return "↗"
    return "◆"
}

UA_Floater_UpdateRows() {
    global UA_Floater_Config, UA_Floater_Buttons, UA_Floater_HoverButtons
    global UA_Floater_HoverRow
    global UA_Floater_RightClickHint
    binding := UA_Floater_GestureBinding("right_click")
    gesture := binding is Map && binding.Get("type", "") = "shortcut"
        ? binding.Get("keys", "") : UA_Floater_GestureLabel(binding)
    UA_Floater_RightClickHint.Text := "Right-click duck: " gesture
    items := UA_Floater_Config["items"]
    for index, normal in UA_Floater_Buttons {
        visible := index <= items.Length
        normal.Visible := visible
        UA_Floater_HoverButtons[index].Visible := visible && UA_Floater_HoverRow = index
        if visible {
            item := items[index]
            label := SubStr(item.Get("label", UA_QI_Describe(item)), 1, 28)
            rowText := "    " UA_Floater_ActionGlyph(item) "     " label
            normal.Text := rowText
            UA_Floater_HoverButtons[index].Text := rowText
        }
    }
}

UA_Floater_RefreshInsights() {
    global UA_Floater_InsightControls, UA_Floater_SourceContext
    if UA_Floater_InsightControls.Length < 4
        return
    lines := UA_Floater_GetInsights()
    UA_Floater_InsightControls[1].Text := lines.Length ? lines[1] : "Shelf: —"
    UA_Floater_InsightControls[2].Text := lines.Length >= 2 ? lines[2] : "Queue: —"
    ctx := IsObject(UA_Floater_SourceContext) ? UA_Floater_SourceContext : UA_Floater_Context()
    app := ctx.Get("exe", "")
    status := UA_Floater_CurrentStatus()
    label := status["message"] != "" ? status["message"] : status["state"]
    if status["source"] != ""
        label := status["source"] ": " label
    if status["progress"] >= 0
        label .= " (" Round(status["progress"]) "%)"
    UA_Floater_InsightControls[3].Text := SubStr(label, 1, 45)
    UA_Floater_InsightControls[4].Text := "QUICK ACTIONS" (app != "" ? "    ·    " SubStr(app, 1, 24) : "")
}

UA_QI_Join(values, delimiter := ", ") {
    out := ""
    for value in values
        out .= (out = "" ? "" : delimiter) value
    return out
}

UA_Floater_Context() {
    global UA_Floater_Gui, UA_Floater_Panel, UA_Provider_MRUWindows
    hwnd := WinExist("A")
    if UA_Floater_IsOurWindow(hwnd) {
        for candidate in UA_Provider_MRUWindows {
            if candidate != hwnd && !UA_Floater_IsOurWindow(candidate) && WinExist("ahk_id " candidate) {
                hwnd := candidate
                break
            }
        }
    }
    return UA_Context_Capture("floater", hwnd)
}

UA_Floater_Run(index, *) {
    global UA_Floater_Config, UA_Floater_SourceContext
    if !UA_ModuleEnabled("Floater") || index > UA_Floater_Config["items"].Length
        return
    item := UA_Item_Clone(UA_Floater_Config["items"][index])
    context := IsObject(UA_Floater_SourceContext) ? UA_Item_Clone(UA_Floater_SourceContext) : UA_Floater_Context()
    UA_Floater_Render(false)
    UA_Item_Invoke(item, context, "Floater")
}

UA_Floater_OpacityLevel(config, hovered) {
    return hovered || !config.Get("dimInactive", true) ? 245 : config["opacity"]
}

UA_Floater_SetOpacity(hovered) {
    global UA_Floater_Gui, UA_Floater_Config, UA_Floater_ArtFallback
    global UA_Floater_DuckWidth, UA_Floater_DuckHeight
    if !IsObject(UA_Floater_Gui)
        return
    level := UA_Floater_OpacityLevel(UA_Floater_Config, hovered)
    if !UA_Floater_ArtFallback {
        if UA_FA_Paint(UA_Floater_Gui.Hwnd, UA_Floater_DuckWidth, UA_Floater_DuckHeight, level)
            return
        ; Fail safely: show the original picture until GDI+ can initialize.
        UA_Floater_ArtFallback := true
        UA_Floater_Gui.BackColor := "FF00FF"
        try UA_Floater_Gui.AddPicture("vDuckArt x0 y0 w" UA_Floater_DuckWidth " h"
            UA_Floater_DuckHeight, UA_Floater_AssetPath())
    }
    WinSetTransColor("FF00FF " level, "ahk_id " UA_Floater_Gui.Hwnd)
}

UA_Floater_IsDuckWindow(hwnd) {
    global UA_Floater_Gui
    return IsObject(UA_Floater_Gui) && !!hwnd
        && DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") = UA_Floater_Gui.Hwnd
}

UA_Floater_IsPanelWindow(hwnd) {
    global UA_Floater_Panel
    return IsObject(UA_Floater_Panel) && !!hwnd
        && DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") = UA_Floater_Panel.Hwnd
}

UA_Floater_IsOurWindow(hwnd) {
    return UA_Floater_IsDuckWindow(hwnd) || UA_Floater_IsPanelWindow(hwnd)
        || UA_FS_IsSurfaceWindow(hwnd) || UA_FB_IsBubbleWindow(hwnd)
        || UA_HD_IsWindow(hwnd)
}

UA_Floater_TrackLeave(hwnd) {
    track := Buffer(A_PtrSize = 8 ? 24 : 16, 0)
    NumPut("UInt", track.Size, track, 0)
    NumPut("UInt", 2, track, 4)
    NumPut("Ptr", hwnd, track, 8)
    DllCall("TrackMouseEvent", "Ptr", track.Ptr)
}

; Central routing: duck gestures stay here; surfaces and bubbles handle
; their own windows through the shared entry points and stop propagation
; by returning 0. Returning "" (not handled) falls through to the duck.
UA_Floater_MouseDown(wParam, lParam, msg, hwnd) {
    global UA_Floater_Gui, UA_Floater_Drag, UA_Floater_SourceContext
    global UA_Floater_SuppressedClicks
    if UA_HD_IsWindow(hwnd) {
        UA_Dock_MouseDown(hwnd, msg)
        return ; let native Picture controls receive click events
    }
    if msg = 0x0201 {
        result := UA_FS_MouseDown(wParam, lParam, msg, hwnd)
        if result != ""
            return result
        result := UA_FB_MouseDown(wParam, lParam, msg, hwnd)
        if result != ""
            return result
    }
    if !UA_ModuleEnabled("Floater") || !UA_Floater_IsDuckWindow(hwnd)
        return
    UA_FH_Cancel()
    if GetKeyState("RButton", "P") {
        UA_Floater_SuppressedClicks["left"] := true
        UA_Floater_SuppressedClicks["right"] := true
        UA_Floater_SourceContext := UA_Floater_Context()
        UA_Floater_InvokeGesture("left_while_right")
        return 0
    }
    if UA_Floater_SuppressedClicks.Has("left")
        UA_Floater_SuppressedClicks.Delete("left")
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mx, &my)
    WinGetPos(&x, &y, , , "ahk_id " UA_Floater_Gui.Hwnd)
    UA_Floater_SourceContext := UA_Floater_Context()
    UA_Floater_Drag := Map("mouseX", mx, "mouseY", my, "x", x, "y", y, "moved", false)
    DllCall("SetCapture", "Ptr", UA_Floater_Gui.Hwnd, "Ptr")
    return 0
}

; WinMove/render callbacks can deliver mouse-up while a move is in flight.
; Keep the captured session, and never dereference the shared slot after a
; callback: mouse-up clears that slot to 0, or a new drag can replace it.
UA_Floater_IsCurrentDrag(drag) {
    global UA_Floater_Drag
    return drag is Map && UA_Floater_Drag is Map
        && ObjPtr(drag) = ObjPtr(UA_Floater_Drag)
}

UA_Floater_AnimateDrag(drag, mx) {
    if !UA_Floater_IsCurrentDrag(drag) || !UA_FC_Animated()
        return
    if !UA_Floater_IsCurrentDrag(drag)
        return
    if !drag.Has("lastMouseX") {
        UA_FA_StopReaction()
        if !UA_Floater_IsCurrentDrag(drag)
            return
    }
    previousX := drag.Get("lastMouseX", drag["mouseX"])
    if mx != previousX
        UA_FA_SetState(mx < previousX ? "running-left" : "running-right")
    if UA_Floater_IsCurrentDrag(drag)
        drag["lastMouseX"] := mx
}

UA_Floater_MouseMove(wParam, lParam, msg, hwnd) {
    global UA_Floater_Drag, UA_Floater_Hovered, UA_Floater_Expanded
    global UA_Floater_Gui, UA_Floater_Config, UA_Floater_HoverRow, UA_Floater_HoverButtons
    if UA_HD_IsWindow(hwnd) {
        UA_HD_OnMove(hwnd)
        return
    }
    if UA_Floater_IsSurfaceOrBubble(hwnd) {
        UA_FH_OnSurfaceMove(hwnd)
        result := UA_FS_MouseMove(wParam, lParam, msg, hwnd)
        if result != ""
            return result
        return UA_FB_MouseMove(wParam, lParam, msg, hwnd)
    }
    drag := UA_Floater_Drag
    if drag is Map {
        UA_FH_Cancel()
        if !UA_Floater_IsCurrentDrag(drag)
            return
        CoordMode("Mouse", "Screen")
        MouseGetPos(&mx, &my)
        dx := mx - drag["mouseX"], dy := my - drag["mouseY"]
        if !drag["moved"] && (Abs(dx) >= 5 || Abs(dy) >= 5) {
            drag["moved"] := true
            if UA_Floater_Expanded
                UA_Floater_Render(false)
        }
        if !UA_Floater_IsCurrentDrag(drag)
            return
        if drag["moved"] {
            WinMove(drag["x"] + dx, drag["y"] + dy, , , "ahk_id " UA_Floater_Gui.Hwnd)
            if !UA_Floater_IsCurrentDrag(drag)
                return
            UA_Floater_Hovered := true
            UA_Floater_AnimateDrag(drag, mx)
            if UA_Floater_IsCurrentDrag(drag)
                UA_Floater_SetOpacity(true)
            UA_Dock_FollowCharacter()
            UA_WD_RequestFollow()
        }
        return
    }
    if UA_Floater_IsDuckWindow(hwnd) {
        UA_Floater_TrackLeave(hwnd)
        if !UA_Floater_Hovered {
            UA_Floater_Hovered := true
            UA_Floater_SetOpacity(true)
            UA_FA_React("hover")
            UA_FH_OnDuckEnter()
        }
    } else if UA_Floater_IsPanelWindow(hwnd) {
        UA_Floater_TrackLeave(hwnd)
        if !UA_Floater_Expanded
            return
        newRow := UA_Floater_RowAtMouse()
        if newRow != UA_Floater_HoverRow {
            if UA_Floater_HoverRow
                UA_Floater_HoverButtons[UA_Floater_HoverRow].Visible := false
            UA_Floater_HoverRow := newRow
            if newRow
                UA_Floater_HoverButtons[newRow].Visible := true
        }
    }
}

UA_Floater_RowAtMouse() {
    global UA_Floater_Config, UA_Floater_Buttons, UA_Floater_HoverButtons
    ; Actual control HWNDs account for Windows DPI scaling and font size.
    MouseGetPos(, , &windowHwnd, &controlHwnd, 2)
    Loop UA_Floater_Config["items"].Length {
        if controlHwnd = UA_Floater_Buttons[A_Index].Hwnd
            || controlHwnd = UA_Floater_HoverButtons[A_Index].Hwnd
            return A_Index
    }
    return 0
}

UA_Floater_IsSurfaceOrBubble(hwnd) {
    return UA_FS_IsSurfaceWindow(hwnd) || UA_FB_IsBubbleWindow(hwnd)
}

; WM_MOUSEWHEEL over a surface scrolls its rows; over a bubble it
; scrolls the item window. The duck's configured wheel gestures go
; through the #HotIf hotkeys instead and are untouched here.
UA_Floater_WheelMsg(wParam, lParam, msg, hwnd) {
    if !UA_ModuleEnabled("Floater")
        return
    result := UA_FS_Wheel(wParam, lParam, msg, hwnd)
    if result != ""
        return result
    return UA_FB_Wheel(wParam, lParam, msg, hwnd)
}

UA_Floater_MouseUp(wParam, lParam, msg, hwnd) {
    global UA_Floater_Drag, UA_Floater_Gui, UA_Floater_Config, UA_Floater_SuppressedClicks
    if UA_HD_IsWindow(hwnd) {
        UA_Dock_MouseUp()
        return
    }
    if UA_Floater_IsSurfaceOrBubble(hwnd) {
        result := UA_FS_MouseUp(wParam, lParam, msg, hwnd)
        if result != ""
            return result
        return UA_FB_MouseUp(wParam, lParam, msg, hwnd)
    }
    if UA_Floater_SuppressedClicks.Get("left", false) {
        UA_Floater_SuppressedClicks.Delete("left")
        UA_Floater_Drag := 0
        DllCall("ReleaseCapture")
        return 0
    }
    if !IsObject(UA_Floater_Drag)
        return
    drag := UA_Floater_Drag
    ; Translate the release message before moving the captured window.
    point := Buffer(8)
    clientX := (lParam & 0xFFFF) << 48 >> 48
    clientY := ((lParam >> 16) & 0xFFFF) << 48 >> 48
    NumPut("Int", clientX, "Int", clientY, point)
    DllCall("ClientToScreen", "Ptr", hwnd, "Ptr", point)
    dx := NumGet(point, 0, "Int") - drag["mouseX"]
    dy := NumGet(point, 4, "Int") - drag["mouseY"]
    UA_Floater_Drag := 0
    DllCall("ReleaseCapture")
    if drag["moved"] || Abs(dx) >= 5 || Abs(dy) >= 5 {
        if UA_Floater_Expanded
            UA_Floater_Render(false)
        x := drag["x"] + dx, y := drag["y"] + dy
        WinGetPos(, , &width, &height, "ahk_id " UA_Floater_Gui.Hwnd)
        work := UA_FL_MonitorRect(UA_FL_MonitorFromPoint(x + width // 2, y + height // 2), true)
        if !IsObject(work)
            work := UA_FL_WorkAreaFor(UA_Floater_Gui.Hwnd)
        pos := UA_FL_ClampRect(Map("x", x, "y", y), width, height, work)
        x := pos["x"], y := pos["y"]
        UA_Floater_Gui.Move(x, y)
        UA_Dock_FollowCharacter()
        UA_WD_RequestFollow()
        if UA_FC_Animated() {
            UA_FA_StopReaction()
            UA_FA_ScheduleRest()
        }
        UA_Floater_Config["x"] := x
        UA_Floater_Config["y"] := y
        UA_Config_Write(UA_Floater_ConfigFile, UA_Floater_Config)
    } else
        UA_Floater_RecognizeClick("left")
    return 0
}

UA_Floater_MouseLeave(wParam, lParam, msg, hwnd) {
    global UA_Floater_Hovered, UA_Floater_HoverRow, UA_Floater_HoverButtons, UA_Floater_Drag
    if UA_HD_IsWindow(hwnd) {
        UA_HD_OnLeave(hwnd)
        return
    }
    if IsObject(UA_Floater_Drag)
        return
    if UA_FS_IsSurfaceWindow(hwnd) {
        UA_FH_OnSurfaceLeave(hwnd)
        UA_FS_MouseLeave(wParam, lParam, msg, hwnd)
        return
    }
    if UA_FB_IsBubbleWindow(hwnd) {
        UA_FB_MouseLeave(wParam, lParam, msg, hwnd)
        return
    }
    MouseGetPos(, , &underMouse)
    if UA_Floater_IsDuckWindow(hwnd) && !UA_Floater_IsDuckWindow(underMouse) {
        UA_Floater_Hovered := false
        UA_Floater_SetOpacity(false)
        UA_FH_OnDuckLeave()
        UA_FA_ScheduleRest()
    }
    if UA_Floater_IsPanelWindow(hwnd) && !UA_Floater_IsPanelWindow(underMouse) && UA_Floater_HoverRow {
        UA_Floater_HoverButtons[UA_Floater_HoverRow].Visible := false
        UA_Floater_HoverRow := 0
    }
}

; Only active while a popup is open: avoids a permanent polling loop.
; An outside click collapses the panel and surfaces and returns expanded
; bubbles to their compact state (dismissal stays on the bubble timers).
UA_Floater_DismissWatch() {
    global UA_Floater_Expanded
    static previouslyPressed := true
    ; The Windows shell popup is independent of the Floater GUI; its menu
    ; clicks must not be mistaken for outside clicks that collapse bubbles.
    if UA_Floater_MenuState.Open || UA_Files_State.Busy
        return
    active := UA_Floater_Expanded || UA_FS_AnyVisible() || UA_FB_HasExpanded()
    if !active {
        previouslyPressed := true
        SetTimer(UA_Floater_DismissWatch, 0)
        return
    }
    pressed := GetKeyState("LButton", "P")
    if pressed && !previouslyPressed {
        MouseGetPos(, , &underMouse)
        if !UA_Floater_IsOurWindow(underMouse)
            UA_Floater_DismissPopups()
    }
    previouslyPressed := pressed
}

UA_Floater_DismissPopups() {
    global UA_Floater_Expanded
    if UA_Floater_Expanded
        UA_Floater_Render(false)
    UA_FH_Cancel()
    UA_FS_CloseAll()
    UA_FB_CollapseExpanded()
}

class UA_Floater_MenuState {
    static Open := false
    static Pending := ""
    static Context := 0
}

UA_Floater_RunMenuAction() {
    if UA_Floater_MenuState.Open
        return
    action := UA_Floater_MenuState.Pending
    UA_Floater_MenuState.Pending := ""
    if action = ""
        return
    try {
        if action = "edit"
            UA_Floater_ShowEditorFromFloater()
        else if action = "automation_stop"
            UA_Auto_Stop()
        else if InStr("|automation|automation_record|automation_play|automation_toolbar|automation_pause|", "|" action "|") {
            if IsObject(UA_Floater_MenuState.Context)
                UA_Action_Invoke(action, UA_Floater_MenuState.Context)
        } else if action = "hide" {
            UA_MM_SetEnabled("Floater", false)
            if UA_ModuleEnabled("Floater")
                throw Error("Floater could not be disabled.")
        }
    } catch as err {
        UA_Diag_Record("Floater", "Right-click " action, err)
        UA_Floater_ShowDropFeedback("Floater " action " failed: " err.Message, false)
    }
}

UA_Floater_ContextMenu(*) {
    if UA_Floater_MenuState.Open
        return
    UA_Floater_MenuState.Context := UA_Floater_Context()
    UA_Floater_MenuState.Pending := ""
    UA_Floater_MenuState.Open := true
    SetTimer(UA_Floater_ShowContextMenu, -1)
}

UA_Floater_ShowContextMenu() {
    try {
        if !UA_ModuleEnabled("Floater")
            return
        labels := [], actions := []
        if UA_ModuleEnabled("Automation") {
            if UA_Auto_Active() {
                labels.Push("Pause / resume automation", "Stop automation")
                actions.Push("automation_pause", "automation_stop")
            } else {
                labels.Push("Record desktop / window", "Replay last recording", "Quick recorder toolbar", "Automation...")
                actions.Push("automation_record", "automation_play", "automation_toolbar", "automation")
            }
            labels.Push(""), actions.Push("")
        }
        labels.Push("Edit Floater...", "Hide Floater")
        actions.Push("edit", "hide")
        choice := UA_Popup_Choose(labels)
        if choice > 0 && choice <= actions.Length
            UA_Floater_MenuState.Pending := actions[choice]
    } catch as err {
        UA_Diag_Record("Floater", "Open right-click menu", err)
    } finally {
        UA_Floater_MenuState.Open := false
        UA_FH_RequestClose()
    }
    UA_Floater_RunMenuAction()
}

UA_Floater_DashboardCanScroll() {
    if !UA_Floater_Expanded || !UA_Floater_PanelScrollMax || UA_Pie_IsVisible()
        return false
    MouseGetPos(, , &panelHwnd)
    return UA_Floater_IsPanelWindow(panelHwnd)
}

#HotIf UA_Floater_DashboardCanScroll()
WheelUp::UA_Floater_ScrollPanel(UA_Floater_PanelScroll - 48)
WheelDown::UA_Floater_ScrollPanel(UA_Floater_PanelScroll + 48)
#HotIf

#HotIf UA_ModuleEnabled("Floater") && !UA_Pie_IsVisible() && (UA_Floater_Expanded || UA_FS_AnyVisible())
Escape::UA_Floater_DismissPopups()
#HotIf

UA_Floater_OpenSettings(*) {
    ; Leave the non-activating control/native menu event before showing a
    ; normal settings window. Hiding the panel synchronously inside its
    ; Click event can eat the action and/or upset always-on-top z-order.
    SetTimer(UA_Floater_ShowEditorFromFloater, -15)
}

UA_Floater_ShowEditorFromFloater() {
    global UA_Floater_Panel, UA_Floater_Expanded
    if IsObject(UA_Floater_Panel) && UA_Floater_Expanded {
        UA_Floater_Panel.Hide()
        UA_Floater_Expanded := false
        SetTimer(UA_Floater_DismissWatch, 0)
    }
    ; Do not call Render(false) here: it raises the always-on-top duck
    ; again and can cover the just-opened settings window.
    try UA_Floater_ShowEditor()
    catch as err {
        UA_Diag_Record("Floater", "Open settings from duck", err)
        UA_Floater_ShowDropFeedback("Floater settings could not open", false)
    }
}

; Optimistic section-level concurrency guard for independent Floater dialogs.
; One editor must never silently overwrite a newer save from another editor.
UA_Floater_SettingsSnapshot(sections) {
    global UA_Floater_Config
    values := Map()
    for section in sections
        values[section] := UA_Floater_Config.Get(section, 0)
    return Json.stringify(values, 0)
}

UA_Floater_RequireUnchanged(sections, baseline) {
    if UA_Floater_SettingsSnapshot(sections) != baseline
        throw ValueError("Settings changed in another Floater window. Cancel and reopen this editor before saving.")
}

UA_Floater_ShowEditor(*) {
    global UA_Floater_Editor, UA_Floater_Config
    if IsObject(UA_Floater_Editor) {
        g := UA_Floater_Editor["gui"]
        g.Show()
        try WinActivate("ahk_id " g.Hwnd)
        return
    }
    draft := UA_Item_Clone(UA_Floater_Config)
    originalSections := UA_Floater_SettingsSnapshot(["items", "hover"])
    session := Map("draft", draft)
    g := Gui("+AlwaysOnTop", "Floater settings")
    Theme.ApplyWindow(g)
    g.SetFont("s9", "Segoe UI")
    g.MarginX := 12, g.MarginY := 12
    g.AddText("w460", "QUICK ACTIONS  ·  Panel actions (up to six)")
    list := g.AddListView("w460 h225", ["#", "Label", "Action"])
    list.ModifyCol(1, 35), list.ModifyCol(2, 160), list.ModifyCol(3, 245)
    session["list"] := list
    g.AddButton("w90", "Edit").OnEvent("Click", (*) => Edit())
    g.AddButton("x+8 w90", "Add").OnEvent("Click", (*) => Add())
    g.AddButton("x+8 w90", "Remove").OnEvent("Click", (*) => Remove())
    g.AddButton("x+8 w68", "Up").OnEvent("Click", (*) => Move(-1))
    g.AddButton("x+8 w68", "Down").OnEvent("Click", (*) => Move(1))
    ; Keep all four existing surfaces/configurators. Group them by the
    ; responsibility users are editing, without duplicating their controls.
    g.AddText("xm y+10 w460 h19", "INTERACTIONS")
    hoverEnabled := g.AddCheckBox("xm y+4 w300", "Show action surface when hovering")
    hoverEnabled.Value := draft.Get("hover", UA_FH_DefaultConfig())["enabled"]
    surfaceNames := [], surfaceIds := []
    for surface in UA_FS_List() {
        surfaceNames.Push(surface["name"])
        surfaceIds.Push(surface["id"])
    }
    g.AddText("xm y+7 w130", "Hover surface")
    hoverSelect := g.AddDropDownList("x+8 w290", surfaceNames)
    for index, id in surfaceIds
        if id = draft.Get("hover", UA_FH_DefaultConfig())["surface"]
            hoverSelect.Choose(index)
    g.AddButton("xm y+6 w155", "Mouse gestures...").OnEvent("Click", UA_Floater_ShowGesturesEditor)
    g.AddText("xm y+12 w460 h19", "SURFACES")
    g.AddButton("xm y+3 w155", "Manage surfaces...").OnEvent("Click", (*) => UA_FS_ShowEditor())
    g.AddText("xm y+12 w460 h19", "BUBBLES & SOURCES")
    g.AddButton("xm y+3 w155", "Bubble behavior...").OnEvent("Click", (*) => UA_FB_ShowSettings())
    g.AddButton("x+8 w155", "Notification sources...").OnEvent("Click", (*) => UA_FP_ShowSettings())
    g.AddText("xm y+12 w460 h19", "APPEARANCE")
    g.AddButton("xm y+3 w155", "Character & layout...").OnEvent("Click", (*) => UA_FB_ShowAppearance())
    status := g.AddText("xm y+10 w460 h25", "")
    g.AddButton("xm y+5 w110 Default", "Save").OnEvent("Click", (*) => Save())
    g.AddButton("x+8 w100", "Cancel").OnEvent("Click", (*) => Close())
    g.OnEvent("Close", (*) => Close())
    session["gui"] := g
    UA_Floater_Editor := session
    Refresh()
    g.Show("w490")
    Theme.ApplyControls(g)
    try WinActivate("ahk_id " g.Hwnd)

    Refresh() {
        list.Delete()
        for i, item in draft["items"]
            list.Add("", i, item.Get("label", ""), UA_QI_Describe(item))
    }
    Edit() {
        row := list.GetNext()
        if row = 0
            return
        UA_QI_Edit(draft["items"][row], (item) => Update(row, item), g.Hwnd)
    }
    Update(row, item) {
        draft["items"][row] := item
        Refresh()
        list.Modify(row, "Select Focus Vis")
    }
    Add() {
        if draft["items"].Length >= 6 {
            status.Text := "Floater has a six-action limit."
            return
        }
        draft["items"].Push(Map("type", "ua_action", "label", "Shelf", "action", "shelf_bubble"))
        Refresh()
        list.Modify(draft["items"].Length, "Select Focus Vis")
        Edit()
    }
    Remove() {
        row := list.GetNext()
        if row {
            draft["items"].RemoveAt(row)
            Refresh()
        }
    }
    Move(step) {
        row := list.GetNext(), dest := row + step
        if row < 1 || dest < 1 || dest > draft["items"].Length
            return
        draft["items"].InsertAt(dest, draft["items"].RemoveAt(row))
        Refresh()
        list.Modify(dest, "Select Focus Vis")
    }
    Save() {
        global UA_Floater_Config
        try {
            UA_Floater_RequireUnchanged(["items", "hover"], originalSections)
            hoverCfg := UA_Item_Clone(UA_Floater_Config.Get("hover", UA_FH_DefaultConfig()))
            hoverCfg["enabled"] := !!hoverEnabled.Value
            chosen := hoverSelect.Value
            hoverCfg["surface"] := chosen >= 1 && chosen <= surfaceIds.Length
                ? surfaceIds[chosen] : "hover-actions"
            draft["hover"] := hoverCfg
            ; The Appearance dialog can save while this editor is open.
            ; Merge current visual settings, not the original stale draft.
            for section in ["gestures", "surfaces", "bubbles", "providers"]
                draft[section] := UA_Item_Clone(UA_Floater_Config[section])
            for name in ["opacity", "duckWidth", "idleMotion", "dimInactive", "character"]
                draft[name] := UA_Floater_Config.Get(name, draft.Get(name, name = "character" ? "duck" : true))
            for name in ["layout", "horizontalSize", "radialSize"]
                hoverCfg[name] := UA_Floater_Config["hover"].Get(name,
                    UA_FH_DefaultConfig()[name])
            draft["hover"] := hoverCfg
            UA_Floater_Validate(draft)
            UA_Config_Write(UA_Floater_ConfigFile, draft)
            UA_Floater_Config := UA_Item_Clone(draft)
            UA_FH_SettingsChanged()
            UA_Floater_Render(UA_Floater_Expanded)
            Close()
        } catch as err
            status.Text := err.Message
    }
    Close() {
        global UA_Floater_Editor
        g.Destroy()
        UA_Floater_Editor := 0
    }
}
