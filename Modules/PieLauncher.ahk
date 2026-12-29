; Unified Assist integration for the vendored Radify engine.
; Shared actions live in actionEngine; slices and layout belong to this launcher.
global UA_Pie_Context := Map()

UA_Pie_Init() {
    global UA_Pie_Config, UA_Pie_Initialized, UA_Pie_GdipToken

    if UA_Pie_Initialized
        return

    ; Radify includes Gdip_All but deliberately leaves process-level startup to
    ; its host. Keep the token in Unified Assist so initialization is idempotent.
    UA_Pie_GdipToken := Gdip_Startup()
    if !UA_Pie_GdipToken
        throw Error("Unable to initialize GDI+ for the Unified Assist pie menu.")

    OnExit(UA_Pie_Shutdown)
    UA_Pie_Initialized := true
    ; Show builds a fresh menu from the active context on every invocation.
    ; Keep GDI+ ready without rendering a disposable startup menu.

    ; Launcher shortcuts are registered by the unified settings registry.
}

UA_Pie_Shutdown(UA_reason := "", UA_code := 0) {
    global UA_Pie_Config, UA_Pie_Initialized, UA_Pie_GdipToken

    if UA_Pie_Initialized
        try UA_Pie_Dispose(UA_Pie_Config["MenuId"])

    if UA_Pie_GdipToken {
        Gdip_Shutdown(UA_Pie_GdipToken)
        UA_Pie_GdipToken := 0
    }
    UA_Pie_Initialized := false
}

UA_Pie_Enable(*) {
    global UA_Pie_Config
    UA_Pie_Config["Enabled"] := true
    UA_Pie_Init()
}

UA_Pie_Disable(*) {
    global UA_Pie_Config
    UA_Pie_Config["Enabled"] := false
    UA_Pie_Hide()
}

; A configured provider occupies one stable slice; its results become a submenu.
UA_Pie_BuildItems(items, context, depth := 0, actions := 0) {
    if depth > 8
        throw ValueError("Pie submenus cannot exceed eight levels.")
    result := []
    for configured in items {
        item := configured.Clone()
        if item.Has("Action") {
            item["type"] := "ua_action"
            item["action"] := item["Action"]
        }
        if item.Has("Label")
            item["label"] := item["Label"]
        if item.Has("Icon")
            item["icon"] := item["Icon"]
        kind := item.Get("type", "")
        action := 0
        if kind = "ua_action" {
            key := item["action"]
            action := actions && actions.Has(key) ? actions[key] : UA_Action_Get(key)
        }
        label := item.Get("label", IsObject(action) ? action.name : item.Get("provider", "Item"))
        reason := ""
        if !item.Get("enabled", true) || !UA_Context_Matches(item.Get("when", 0), context)
            reason := "Unavailable in this context."
        else if kind = "ua_action"
            reason := UA_Action_Availability(item["action"], context, action)["reason"]
        slice := {text: label, image: item.Get("icon", ""), tooltip: reason = "" ? label : label " - " reason}
        if reason = "" && (kind = "provider" || kind = "submenu") {
            request := item.Clone()
            if !request.Has("limit")
                request["limit"] := 8
            children := kind = "provider" ? UA_Provider_Get(request, context) : item.Get("items", [])
            if children.Length
                slice.submenu := [UA_Pie_BuildItems(children, context, depth + 1, actions)]
            else
                slice.tooltip := label " - No available items."
        } else if reason = "" && kind != "separator"
            slice.click := UA_Pie_InvokeItem.Bind(item, context)
        result.Push(slice)
    }
    return result
}

UA_Pie_InvokeItem(item, context, *) {
    UA_Pie_ClearHint()
    return UA_Item_Invoke(item, context, "Pie Launcher")
}

UA_Pie_Dispose(menuId) {
    if !Radify.menus.HasOwnProp(menuId)
        return
    Radify.Close(menuId, true)
    ; Dispose descendants first; Radify's cleanup only includes direct children.
    children := Radify.menus.%menuId%.submenuIds.Clone()
    for child in children
        UA_Pie_Dispose(child)
    Radify.CleanupMenu(menuId)
}

UA_Pie_CreateMenu() {
    global UA_Pie_Config, UA_Pie_Context

    ; Share a single current catalog across all rings and nested submenus.
    actions := Map()
    actions.CaseSense := "Off"
    for action in UA_GetActions()
        if !actions.Has(action.key)
            actions[action.key] := action
    rings := []
    for configuredRing in UA_Pie_Config.Get("Rings", [UA_Pie_Config["Items"]])
        rings.Push(UA_Pie_BuildItems(configuredRing, UA_Pie_Context, 0, actions))

    UA_options := {
        skin: "Minimal",
        itemSize: UA_Pie_Config["ItemSize"],
        centerSize: UA_Pie_Config["CenterSize"],
        radiusScale: UA_Pie_Config["RadiusScale"],
        autoCenterMouse: false,
        activateOnShow: true,
        hideOnLoseFocus: true,
        enableItemText: true,
        textFont: "Segoe UI",
        textSize: 11,
        textFontOptions: "Bold",
        textColor: "FFFFFF",
        itemImageScale: 0.42,
        itemImageYRatio: 0.30,
        textYRatio: 0.75,
        enableTooltip: true,
        autoTooltip: true,
        enableGlow: true,
        itemGlowImage: "ItemGlow2.png",
        soundOnShow: "None",
        soundOnClose: "None",
        soundOnSelect: "None"
    }

    for name, value in UA_Pie_Config.Get("Options", Map())
        UA_options.%name% := value
    UA_options.centerClick := "Close"
    UA_Pie_Dispose(UA_Pie_Config["MenuId"])
    if !Radify.CreateMenu(UA_Pie_Config["MenuId"], rings, UA_options)
        throw Error("Unable to create the Unified Assist pie menu.")
}

UA_Pie_Show(*) {
    global UA_Pie_Config, UA_Pie_Initialized
    if !UA_Pie_Initialized
        UA_Pie_Init()
    global UA_Pie_Context
    UA_Pie_Context := UA_Context_Capture("mouse")
    started := UA_Diag_NowMs()
    UA_Pie_CreateMenu()
    UA_Diag_PerfRecord("Pie menu build (ms)", UA_Diag_NowMs() - started)
    Radify.Show(UA_Pie_Config["MenuId"], false)
    if UA_Pie_IsVisible() {
        ToolTip("Esc or click the center to close", , , 18)
        SetTimer(UA_Pie_ClearHint, -1600)
    }
}

UA_Pie_Hide(*) {
    global UA_Pie_Config
    UA_Pie_ClearHint()
    if Radify.menus.HasOwnProp(UA_Pie_Config["MenuId"])
        Radify.Close(UA_Pie_Config["MenuId"], true)
}

UA_Pie_IsVisible() {
    global UA_Pie_Config
    local UA_menu := unset
    try UA_menu := Radify.menus.%UA_Pie_Config["MenuId"]%
    catch
        return false
    return DllCall("User32.dll\IsWindowVisible", "Ptr", UA_menu.hwnd)
}

UA_Pie_Toggle(*) {
    if UA_Pie_IsVisible()
        UA_Pie_Hide()
    else
        UA_Pie_Show()
}

UA_Pie_Invoke(UA_actionKey, rule := 0, *) {
    global UA_Pie_Context
    if !UA_Context_Matches(rule, UA_Pie_Context)
        return
    try UA_Action_Invoke(UA_actionKey, UA_Pie_Context)
    catch as UA_error {
        ToolTip("Unified Assist action failed: " . UA_error.Message)
        SetTimer(UA_RemoveToolTip, -2500)
    }
}

UA_Pie_ClearHint(*) => ToolTip(, , , 18)

UA_Pie_OutsideClick(*) {
    MouseGetPos(, , &hwnd)
    for id, pieWindow in Radify.menus.OwnProps() {
        if pieWindow.hwnd = hwnd
            return
    }
    UA_Pie_Hide()
}

; Pass outside clicks through to the window under the pointer.
#HotIf UA_ModuleEnabled("Pie Launcher") && UA_Pie_IsVisible()
$RButton::UA_Pie_Hide()
Escape::UA_Pie_Hide()
~LButton::UA_Pie_OutsideClick()
#HotIf

UA_Pie_ValidateConfig(config) {
    for key, bounds in Map("ItemSize", [25, 250], "CenterSize", [25, 250], "RadiusScale", [0.5, 2])
        if !config.Has(key) || !IsNumber(config[key]) || config[key] < bounds[1] || config[key] > bounds[2]
            throw ValueError(key " must be between " bounds[1] " and " bounds[2] ".")
    options := config.Get("Options", Map())
    if !(options is Map)
        throw ValueError("Pie Options must be an object.")
    if !Radify.skins.HasOwnProp(options.Get("skin", "Minimal"))
        throw ValueError("Unknown pie skin.")
    if !IsNumber(options.Get("textSize", 10)) || options.Get("textSize", 10) < 5 || options.Get("textSize", 10) > 100
        throw ValueError("Pie text size must be between 5 and 100.")
    rings := config.Get("Rings", [config.Get("Items", [])])
    if !(rings is Array) || !rings.Length
        throw ValueError("The pie needs at least one ring.")
    for ring in rings {
        if !(ring is Array) || !ring.Length
            throw ValueError("Every pie ring needs at least one slice.")
        UA_Items_Validate(UA_Item_Normalize(ring))
    }
}

; Persist visual configuration only: module state and hotkeys remain in their own settings.
UA_Pie_VisualConfig(config) {
    result := Map("version", 1)
    for key in ["Items", "Rings", "ItemSize", "CenterSize", "RadiusScale", "Options"]
        if config.Has(key)
            result[key] := UA_Item_Clone(config[key])
    return result
}

UA_Pie_LoadConfig() {
    global UA_Pie_Config
    path := UA_GetConfigPath("Pie.json")
    if !FileExist(path)
        return
    try {
        saved := Json.parse(FileRead(path, "UTF-8"), false, true)
        if !(saved is Map) || saved.Get("version", 0) != 1
            throw ValueError("Unsupported pie configuration version.")
        candidate := UA_Item_Clone(UA_Pie_Config)
        for key, value in UA_Pie_VisualConfig(saved)
            if key != "version"
                candidate[key] := value
        UA_Pie_ValidateConfig(candidate)
        UA_Pie_Config := candidate
    } catch as err
        UA_Diag_Record("Pie Launcher", "Load configuration", err)
}

UA_Pie_SaveConfig(candidate, path := "") {
    global UA_Pie_Config
    UA_Pie_ValidateConfig(candidate)
    if path = ""
        path := UA_GetConfigPath("Pie.json")
    UA_Config_Write(path, UA_Pie_VisualConfig(candidate))
    UA_Pie_Config := UA_Item_Clone(candidate)
}
