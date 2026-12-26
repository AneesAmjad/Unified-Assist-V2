; FLOATER HOVER ACTION SURFACE
; Reuses existing UA_FS windows/row actions. No duplicate dispatcher.
global UA_FH_OpenByHover := ""
global UA_FH_PendingOpen := false
global UA_FH_PendingClose := false

UA_FH_DefaultConfig() {
    return Map("enabled", true, "surface", "hover-actions",
        "openDelayMs", 130, "closeDelayMs", 280, "layout", "horizontal",
        "horizontalSize", 36, "radialSize", 40)
}

UA_FH_Settings() {
    global UA_Floater_Config
    return UA_Floater_Config.Get("hover", UA_FH_DefaultConfig())
}

UA_FH_Validate(settings) {
    if !(settings is Map) || !(settings.Get("enabled", "") = true || settings.Get("enabled", "") = false)
        throw ValueError("Invalid Floater hover settings.")
    if !(settings.Get("surface", "") is String)
        throw ValueError("Floater hover surface must be a string.")
    if !InStr("|horizontal|radial|", "|" settings.Get("layout", "horizontal") "|")
        throw ValueError("Hover layout must be horizontal or radial.")
    ; Existing saved hover preferences predate icon sizing. Fill only
    ; missing keys; preserve every explicit size or layout choice.
    for key in ["horizontalSize", "radialSize"] {
        value := settings.Get(key, key = "horizontalSize" ? 36 : 40)
        if !IsInteger(value) || value < 24 || value > 64
            throw ValueError("Floater hover " key " must be between 24 and 64.")
        settings[key] := value
    }
    for key in ["openDelayMs", "closeDelayMs"]
        if !IsInteger(settings.Get(key, "")) || settings[key] < 0 || settings[key] > 3000
            throw ValueError("Floater hover " key " must be 0–3000 milliseconds.")
}

UA_FH_OnDuckEnter() {
    global UA_FH_PendingOpen
    cfg := UA_FH_Settings()
    if !cfg["enabled"] || UA_FH_OpenByHover != ""
        || UA_Floater_Expanded || IsObject(UA_Floater_Drag) || UA_DT_Hovering
        || UA_FB_HasExpanded()
        return
    SetTimer(UA_FH_Close, 0)
    UA_FH_PendingOpen := true
    SetTimer(UA_FH_Open, -Max(1, cfg["openDelayMs"]))
}

UA_FH_OnDuckLeave() {
    global UA_FH_PendingOpen
    UA_FH_PendingOpen := false
    SetTimer(UA_FH_Open, 0)
    UA_FH_RequestClose()
}

UA_FH_PointerInside() {
    global UA_FH_OpenByHover
    MouseGetPos(, , &underMouse)
    if UA_Floater_IsDuckWindow(underMouse)
        return true
    return UA_FH_OpenByHover != "" &&
        (UA_HD_IsWindow(underMouse)
            || UA_FB_IsBubbleWindow(underMouse)
            || UA_FS_IsSpecificSurfaceWindow(underMouse, UA_FH_OpenByHover))
}

UA_FH_Open() {
    global UA_FH_OpenByHover, UA_FH_PendingOpen, UA_HD_Gui, UA_HD_ActiveLayout
    UA_FH_PendingOpen := false
    cfg := UA_FH_Settings()
    if !cfg["enabled"] || !UA_ModuleEnabled("Floater")
        || !UA_Floater_IsMouseOverDuck() || IsObject(UA_Floater_Drag)
        || UA_DT_Hovering || UA_Floater_Expanded || UA_FB_HasExpanded()
        return
    id := cfg["surface"]
    if id = "" || !IsObject(UA_FS_Find(UA_FS_List(), id))
        return
    ; Do not hijack/auto-dismiss surfaces opened manually by gestures.
    if UA_FS_Open.Has(id) && UA_FS_Open[id]["visible"]
        return
    surface := UA_FS_Find(UA_FS_List(), id)
    if UA_HD_Eligible(surface) {
        if !UA_HD_Show(surface, id, cfg.Get("layout", "horizontal"))
            return
        g := UA_HD_Gui
    } else {
        if !UA_FS_Show(id)
            return
        g := UA_FS_Open[id]["gui"]
    }
    UA_FH_OpenByHover := id
    ; The shared dock reveals both icon groups atomically.
    UA_FA_React("actions")
}

UA_FH_RequestClose() {
    global UA_FH_OpenByHover, UA_HD_ActiveLayout
    if UA_FH_OpenByHover = ""
        return
    ; A radial ring can leave a larger pointer travel gap than the
    ; compact strip; preserve time to reach an icon without flicker.
    grace := UA_FH_Settings()["closeDelayMs"]
    if UA_HD_ActiveLayout = "radial"
        grace := Max(grace, 450)
    SetTimer(UA_FH_Close, -Max(1, grace))
}

UA_FH_OnSurfaceMove(hwnd) {
    if UA_FH_OpenByHover != "" && (UA_HD_IsWindow(hwnd) || UA_FB_IsBubbleWindow(hwnd)
        || UA_FS_IsSpecificSurfaceWindow(hwnd, UA_FH_OpenByHover))
        SetTimer(UA_FH_Close, 0)
}

UA_FH_OnSurfaceLeave(hwnd) {
    if UA_FH_OpenByHover != "" && (UA_HD_IsWindow(hwnd)
        || UA_FS_IsSpecificSurfaceWindow(hwnd, UA_FH_OpenByHover))
        UA_FH_RequestClose()
}

UA_FH_Close() {
    global UA_FH_OpenByHover
    if UA_Floater_MenuState.Open
        return
    if UA_FH_OpenByHover = "" || UA_FH_PointerInside()
        return
    id := UA_FH_OpenByHover
    UA_FH_OpenByHover := ""
    UA_HD_Hide()
    if UA_FS_Open.Has(id) && UA_FS_Open[id]["visible"]
        UA_FS_Hide(id)
    UA_FA_SetState("idle")
    UA_FA_ScheduleRest()
}

UA_FH_Cancel(hide := true) {
    global UA_FH_OpenByHover, UA_FH_PendingOpen
    SetTimer(UA_FH_Open, 0)
    SetTimer(UA_FH_Close, 0)
    UA_FH_PendingOpen := false
    id := UA_FH_OpenByHover
    UA_FH_OpenByHover := ""
    if hide
        UA_HD_Hide()
    if hide && id != "" && UA_FS_Open.Has(id) && UA_FS_Open[id]["visible"]
        UA_FS_Hide(id)
}

UA_FH_SettingsChanged() {
    UA_FH_Cancel()
    if UA_FH_Settings()["enabled"] && UA_Floater_IsMouseOverDuck()
        UA_FH_OnDuckEnter()
}
