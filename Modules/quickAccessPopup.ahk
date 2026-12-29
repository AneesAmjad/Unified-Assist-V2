;=======================================================================
; QUICK ACCESS POPUP
; Configurable, context-aware native cascading menu for Unified Assist.
;=======================================================================

global UA_QAP_ConfigFile := UA_GetConfigPath("QAP.json")
global UA_QAP_Config := Map()
global UA_QAP_LastGoodConfig := Map()
global UA_QAP_RegisteredHotkeys := []
global UA_QAP_Initialized := false
global UA_QAP_TrayMenu := Menu()
global UA_QAP_ActiveMenu := 0
global UA_QAP_Context := Map()
global UA_QAP_Editor := 0

UA_QAP_Init(ParentMenu := 0) {
    global UA_QAP_Initialized, UA_QAP_TrayMenu
    if UA_QAP_Initialized
        return

    UA_QAP_RegisterBuiltInProviders()
    UA_QAP_RegisterFunction("UA_QAP_ShowEditor", UA_QAP_ShowEditor)
    UA_QAP_RegisterFunction("UA_QAP_ShowNamedMenu", UA_QAP_ShowNamedMenu)
    UA_QAP_RegisterFunction("UA_QAP_ActivateWindow", UA_QAP_ActivateWindow)
    UA_QAP_EnsureConfig()
    UA_QAP_Reload(false)

    UA_QAP_TrayMenu.Add("Open QAP", (*) => UA_QAP_Show("tray"))
    UA_QAP_TrayMenu.Add("Toggle Context Panel", (*) => UA_QAP_PanelToggle())
    UA_QAP_TrayMenu.Add("Edit QAP", UA_QAP_ShowEditor)
    UA_QAP_TrayMenu.Add("Inspect Current Context", UA_Context_Inspect)
    UA_QAP_TrayMenu.Add("Reload Configuration", (*) => UA_QAP_Reload())
    UA_QAP_TrayMenu.Add()
    UA_QAP_TrayMenu.Add("Open Configuration File", UA_QAP_OpenConfig)
    if IsObject(ParentMenu) {
        try ParentMenu.Delete("Quick Access Popup")
        ParentMenu.Add("Quick Access Popup", UA_QAP_TrayMenu)
    }

    UA_QAP_Initialized := true
    if UA_ModuleEnabled("Quick Access Popup")
        UA_QAP_Enable()
    UA_QAP_RefreshProviderCache()
    UA_QAP_PanelInit()
}

UA_QAP_Enable(*) {
    global UA_QAP_Initialized
    if !UA_QAP_Initialized
        return
    UA_QAP_RegisterHotkeys()
}

UA_QAP_Disable(*) {
    global UA_QAP_ActiveMenu, UA_QAP_Editor, UA_LE_Sessions
    UA_QAP_UnregisterHotkeys()
    UA_QAP_PanelShutdown()
    UA_QAP_ActiveMenu := 0
    if UA_LE_Sessions.Has("qap")
        UA_LE_Close(UA_LE_Sessions["qap"])
    UA_QAP_Editor := 0
}

UA_QAP_RegisterHotkeys() {
    ; The registry keeps module gates and conflict checks consistent.
    UA_Settings_SyncQAP()
}

UA_QAP_UnregisterHotkeys() {
    ; Module predicates release the keys when QAP is disabled.
}

UA_QAP_RegisterProvider(Name, Callback) => UA_Provider_Register(Name, Callback)

UA_QAP_RegisterFunction(Name, Callback) => UA_Item_RegisterFunction(Name, Callback)

UA_QAP_RegisterBuiltInProviders() => UA_Provider_Init()

UA_QAP_EnsureConfig() {
    global UA_QAP_ConfigFile
    if FileExist(UA_QAP_ConfigFile)
        return
    SplitPath(UA_QAP_ConfigFile, , &dir)
    if !DirExist(dir)
        DirCreate(dir)
    FileAppend(Json.stringify(UA_QAP_DefaultConfig()), UA_QAP_ConfigFile, "UTF-8")
}

UA_QAP_DefaultConfig() {
    return Map(
        "version", 1,
        "cleanupPresetsVersion", 1,
        "menus", [],
        "settings", Map(
            "mouseHotkey", "^MButton",
            "keyboardHotkey", "#!Space",
            "providerLimit", 12,
            "recentLimit", 10,
            "showIcons", true,
            "iconSize", 28,
            "horizontalPadding", 2,
            "defaultIcon", A_WinDir "\System32\shell32.dll|1",
            "favorites", [A_Desktop, A_MyDocuments]
        ),
        "items", [
            Map("type", "provider", "label", "Current Folder", "provider", "current_folder"),
            Map("type", "provider", "label", "Recent Windows", "provider", "recent_windows", "limit", 0),
            Map("type", "submenu", "label", "Explorer Tools", "when", Map("context", "explorer"), "items", [
                Map("type", "ua_action", "label", "Terminal Here", "action", "terminal_here"),
                Map("type", "ua_action", "label", "Folder Tree", "action", "tree"),
                Map("type", "ua_action", "label", "Add Selection to Shelf", "action", "shelf_add")
            ]),
            Map("type", "submenu", "label", "Firefox", "when", Map("exe", "firefox.exe"), "items", [
                Map("type", "send", "label", "New Tab", "keys", "^t"),
                Map("type", "send", "label", "Reopen Closed Tab", "keys", "^+t"),
                Map("type", "send", "label", "Downloads", "keys", "^j"),
                Map("type", "send", "label", "History", "keys", "^h")
            ]),
            UA_QAP_CleanupPresetItem(),
            Map("type", "submenu", "label", "Unified Assist", "icon", A_WinDir "\System32\imageres.dll|109", "items", [
                Map("type", "provider", "provider", "ua_actions")
            ]),
            Map("type", "submenu", "label", "Places", "icon", A_WinDir "\explorer.exe", "items", [
                Map("type", "provider", "label", "Favorite Folders", "provider", "favorite_folders"),
                Map("type", "provider", "label", "Recent Folders", "provider", "recent_folders"),
                Map("type", "provider", "label", "Recent Files", "provider", "recent_files")
            ]),
            Map("type", "submenu", "label", "Windows && Apps", "items", [
                Map("type", "provider", "label", "Open Windows", "provider", "open_windows"),
                Map("type", "provider", "label", "Running Apps", "provider", "running_apps")
            ]),
            Map("type", "provider", "label", "Clipboard Queue", "provider", "clipboard_queue"),
            Map("type", "separator"),
            Map("type", "function", "label", "Edit Quick Access Popup", "function", "UA_QAP_ShowEditor")
        ]
    )
}

UA_QAP_CleanupPresetItem() {
    return Map("type", "provider", "label", "Text Cleanup Presets",
        "provider", "text_cleanup_presets", "limit", 0)
}

; Upgrade existing customized menus once without resetting their items.
UA_QAP_AddCleanupPresets(config) {
    if config.Get("cleanupPresetsVersion", 0) >= 1
        return false
    insertAt := config["items"].Length + 1, alreadyPresent := false
    for idx, item in config["items"] {
        if item.Get("provider", "") = "text_cleanup_presets" || item.Get("label", "") = "Text Cleanup Presets"
            alreadyPresent := true
        if item.Get("label", "") = "Unified Assist"
            insertAt := idx
    }
    if !alreadyPresent
        config["items"].InsertAt(insertAt, UA_QAP_CleanupPresetItem())
    config["cleanupPresetsVersion"] := 1
    return true
}

UA_QAP_Reload(Notify := true, *) {
    global UA_QAP_ConfigFile, UA_QAP_Config, UA_QAP_LastGoodConfig
    try {
        parsed := Json.parse(FileRead(UA_QAP_ConfigFile, "UTF-8"), false, true)
        UA_QAP_ValidateConfig(parsed)
        UA_Settings_CheckQAP(parsed)
        if UA_QAP_AddCleanupPresets(parsed) {
            UA_QAP_ValidateConfig(parsed)
            try UA_Config_Write(UA_QAP_ConfigFile, parsed)
            catch as migrationErr
                UA_Diag_Record("Quick Access Popup", "Save cleanup preset submenu", migrationErr)
        }
        UA_QAP_Config := parsed
        UA_QAP_LastGoodConfig := parsed
        UA_QAP_RefreshProviderCache()
        if UA_ModuleEnabled("Quick Access Popup")
            UA_QAP_RegisterHotkeys()
        UA_QAP_PanelRefresh()
        if Notify
            UA_QAP_Notify("QAP configuration reloaded.")
        return true
    } catch as err {
        if UA_QAP_LastGoodConfig.Count
            UA_QAP_Config := UA_QAP_LastGoodConfig
        else
            UA_QAP_Config := UA_QAP_DefaultConfig()
        UA_Diag_Record("Quick Access Popup", "Reload configuration", err, (*) => UA_QAP_Reload(false))
        UA_QAP_Notify("QAP configuration error:`n" err.Message, 4500)
        return false
    }
}

UA_QAP_ValidateConfig(config) {
    if !(config is Map)
        throw ValueError("The configuration root must be an object.")
    if !config.Has("items") || !(config["items"] is Array)
        throw ValueError("'items' must be an array.")
    if config.Get("version", 0) != 1
        throw ValueError("Unsupported QAP configuration version.")
    UA_QAP_ValidateItems(config["items"], "items")
    menus := config.Get("menus", [])
    if !(menus is Array) || menus.Length > 24
        throw ValueError("Named QAP menus must be an array of at most 24.")
    seen := Map()
    for index, named in menus {
        if !(named is Map)
            throw ValueError("Named menu " index " must be an object.")
        id := named.Get("id", ""), label := Trim(named.Get("label", ""))
        if !RegExMatch(id, "^[a-z][a-z0-9_-]{0,49}$") || seen.Has(id)
            throw ValueError("Named menu " index " has a missing or duplicate id.")
        if label = ""
            throw ValueError("Named menu " id " needs a label.")
        seen[id] := true
        UA_QAP_ValidateItems(named.Get("items", 0), "menus[" id "].items")
    }
}

UA_QAP_ValidateItems(items, path) => UA_Items_Validate(items, path, 0, true)

UA_QAP_Show(InvocationType := "keyboard", *) {
    return UA_QAP_ShowMenu("", InvocationType)
}

UA_QAP_MenuById(config, id) {
    if id = ""
        return Map("id", "", "label", "Default", "items", config.Get("items", []))
    for named in config.Get("menus", [])
        if named["id"] = id
            return named
    return 0
}

UA_QAP_ShowNamedMenu(id, context := 0, *) {
    ; Registered as a reusable function action: Floater, Pie and QAP can
    ; invoke a named menu without duplicating any actions or providers.
    if !(context is Map)
        context := UA_Context_Capture("keyboard")
    ; A menu callback may still be returning from Menu.Show; opening
    ; another native menu after it unwinds avoids nested menu loops.
    SetTimer(UA_QAP_ShowMenu.Bind(id, "named", context), -25)
    return true
}

UA_QAP_ShowMenu(menuId := "", invocationType := "keyboard", sourceContext := 0) {
    global UA_QAP_Config, UA_QAP_ActiveMenu, UA_QAP_Context
    if !UA_ModuleEnabled("Quick Access Popup")
        return UA_QAP_Notify("Quick Access Popup is disabled. Enable it from Tray > Modules.")
    named := UA_QAP_MenuById(UA_QAP_Config, menuId)
    if !IsObject(named)
        return UA_QAP_Notify("QAP menu was not found: " menuId)
    started := A_TickCount
    popupMenu := Menu()
    ToolTip("Loading Quick Access...", , , 17)
    try {
        UA_QAP_Context := sourceContext is Map
            ? UA_Item_Clone(sourceContext) : UA_QAP_CaptureContext(invocationType)
        added := UA_QAP_BuildMenu(popupMenu, named["items"], UA_QAP_Context)
    } finally ToolTip(, , , 17)
    if !added
        popupMenu.Add("(No items for this context)", (*) => 0)
    UA_QAP_ActiveMenu := popupMenu
    try popupMenu.Show()
    catch as err
        UA_QAP_Notify("Unable to open QAP: " err.Message)
    elapsed := A_TickCount - started
    if elapsed > 100
        OutputDebug("Unified Assist QAP opened in " elapsed " ms.`n")
}

UA_QAP_CaptureContext(InvocationType) => UA_Context_Capture(InvocationType)

UA_QAP_BuildMenu(popupMenu, items, context) {
    added := 0
    pendingSeparator := false
    for item in items {
        if !item.Get("enabled", true) || !UA_QAP_ContextMatches(item.Get("when", 0), context)
            continue
        itemType := StrLower(item.Get("type", ""))
        if (itemType = "separator") {
            if added
                pendingSeparator := true
            continue
        }

        expanded := (itemType = "provider") ? UA_QAP_GetProviderItems(item, context) : [item]
        for expandedItem in expanded {
            if !expandedItem.Get("enabled", true) || !UA_QAP_ContextMatches(expandedItem.Get("when", 0), context)
                continue
            expandedType := StrLower(expandedItem.Get("type", ""))
            if (expandedType = "separator") {
                if added
                    pendingSeparator := true
                continue
            }
            if pendingSeparator {
                popupMenu.Add()
                pendingSeparator := false
            }
            if UA_QAP_AddMenuItem(popupMenu, expandedItem, context)
                added++
        }
    }
    return added
}

UA_QAP_AddMenuItem(popupMenu, item, context) {
    global UA_QAP_Config
    itemType := StrLower(item.Get("type", ""))
    rawLabel := item.Get("label", "")
    label := UA_QAP_PadLabel(rawLabel)
    if (itemType = "submenu") {
        submenuObj := Menu()
        if !UA_QAP_BuildMenu(submenuObj, item.Get("items", []), context)
            return false
        popupMenu.Add(label, submenuObj)
    } else {
        if (label = "")
            return false
        try popupMenu.Add(label, UA_QAP_ExecuteItem.Bind(item, context))
        catch {
            ; Provider data can contain duplicate labels. Keep every entry visible.
            ; Keep the numeric disambiguator inside the same 49-character limit.
            suffix := 2
            while true {
                label := UA_QAP_PadLabel(rawLabel, " (" suffix++ ")")
                try {
                    popupMenu.Add(label, UA_QAP_ExecuteItem.Bind(item, context))
                    break
                }
            }
        }
    }
    if itemType = "ua_action" && !UA_Action_Availability(item["action"], context)["available"]
        popupMenu.Disable(label)
    settings := UA_QAP_Config.Get("settings", Map())
    if settings.Get("showIcons", true) {
        iconSpec := item.Get("icon", settings.Get("defaultIcon", A_WinDir "\System32\shell32.dll|1"))
        UA_QAP_SetMenuIcon(popupMenu, label, iconSpec, settings.Get("iconSize", 28))
    }
    return true
}

UA_QAP_TruncateLabel(label, maxChars := 49, suffix := "") {
    available := maxChars - StrLen(suffix)
    if available < 2
        throw ValueError("QAP label suffix exceeds the display limit.")
    if StrLen(label) > available
        label := SubStr(label, 1, available - 1) "…"
    return label suffix
}

UA_QAP_PadLabel(label, suffix := "") {
    global UA_QAP_Config
    label := UA_QAP_TruncateLabel(label, 49, suffix)
    count := Max(0, UA_QAP_Config.Get("settings", Map()).Get("horizontalPadding", 2))
    padding := ""
    Loop count
        padding .= " "
    return padding label padding
}

UA_QAP_SetMenuIcon(popupMenu, label, iconSpec, iconSize := 28) {
    if (iconSpec = "")
        return
    parts := StrSplit(iconSpec, "|")
    try popupMenu.SetIcon(label, parts[1], parts.Length > 1 ? Integer(StrReplace(parts[2], "icon", "")) : 1, iconSize)
}

UA_QAP_ContextMatches(rule, context) => UA_Context_Matches(rule, context)

UA_QAP_ValueMatches(expected, actual, exact) => UA_Context_ValueMatches(expected, actual, exact)

UA_QAP_ExecuteItem(item, context, *) {
    ; Windows can still be dismissing the native menu when its callback
    ; runs. Activate/send only after that callback has unwound.
    queuedItem := UA_Item_Clone(item), queuedContext := UA_Item_Clone(context)
    SetTimer(UA_QAP_RunSelection.Bind(queuedItem, queuedContext), -25)
}

UA_QAP_RunSelection(item, context) {
    return UA_Item_Invoke(item, context, "Quick Access Popup")
}

UA_QAP_Expand(value, context) => UA_Item_Expand(value, context)

UA_QAP_GetProviderItems(item, context) {
    global UA_QAP_Config
    request := item.Clone()
    settings := UA_QAP_Config.Get("settings", Map())
    if !request.Has("limit")
        request["limit"] := settings.Get("providerLimit", 12)
    if !request.Has("recentLimit")
        request["recentLimit"] := settings.Get("recentLimit", 10)
    if !request.Has("favorites")
        request["favorites"] := settings.Get("favorites", [])
    result := UA_Provider_Get(request, context)
    if item.Get("label", "") != "" && result.Length
        return [Map("type", "submenu", "label", item["label"], "icon", item.Get("icon", ""), "items", result)]
    return result
}

UA_QAP_RefreshProviderCache(*) => UA_Provider_Invalidate()

UA_QAP_ActivateWindow(hwnd, *) => UA_Provider_ActivateWindow(hwnd)

UA_QAP_OpenConfig(*) {
    global UA_QAP_ConfigFile
    Run(UA_QAP_ConfigFile)
}

UA_QAP_EditorValueKey(itemType) {
    return itemType = "ua_action" ? "action" : (itemType = "run" || itemType = "command") ? "target" : itemType = "send" ? "keys" : itemType = "function" ? "function" : itemType = "provider" ? "provider" : ""
}

UA_QAP_Notify(message, duration := 2500) {
    ToolTip(message)
    SetTimer(() => ToolTip(), -duration)
    return false
}

UA_QAP_Join(values, separator := ", ") {
    result := ""
    for value in values
        result .= (result = "" ? "" : separator) value
    return result
}

; Stable insertion sort with a comparator (this AHK build has no Array.Sort).
UA_QAP_Sort(arr, cmp) => UA_Provider_Sort(arr, cmp)

;=======================================================================
; Middle-click on empty taskbar area -> QAP
; Returns true when the mouse hovers "dead" taskbar surface (not a task
; button, search, tray icons, clock or thumbnails). WindowFromPoint
; already excludes legacy controls (MSTaskSwWClass, TrayNotifyWnd);
; the UIA hit-test excludes the XAML task buttons that hit-test to the
; taskbar surface on Windows 11.
;=======================================================================
UA_QAP_IsTaskbarEmptyArea() {
    static uiaPtr := 0
    static uiaBroken := false
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mx, &my)
    wfp := DllCall("user32\WindowFromPoint", "Int64", mx | (my << 32), "Ptr")
    if !wfp
        return false
    root := DllCall("user32\GetAncestor", "Ptr", wfp, "UInt", 2, "Ptr")  ; GA_ROOT
    if !root
        return false
    rootClass := ""
    try rootClass := WinGetClass("ahk_id " root)
    if (rootClass != "Shell_TrayWnd" && rootClass != "Shell_SecondaryTrayWnd")
        return false
    wfpClass := ""
    try wfpClass := WinGetClass("ahk_id " wfp)
    if (wfpClass != "Shell_TrayWnd" && wfpClass != "Shell_SecondaryTrayWnd")
        return false  ; hovering a real child control (task list, tray, start)
    ; Raw taskbar surface: exclude XAML task buttons / widgets / start via UIA
    if uiaBroken
        return true
    if !uiaPtr {
        uiaPtr := UA_QAP_CreateUIA()
        if !uiaPtr {
            uiaBroken := true
            return true
        }
    }
    el := 0
    efpFn := NumGet(NumGet(uiaPtr, "Ptr"), 7 * A_PtrSize, "Ptr")  ; IUIAutomation::ElementFromPoint
    try DllCall(efpFn, "Ptr", uiaPtr, "Int64", mx | (my << 32), "Ptr*", &el := 0, "HRESULT")
    catch {
        return true
    }
    if !el
        return true
    ct := 0
    pb := 0
    elVtbl := NumGet(el, "Ptr")
    try DllCall(NumGet(elVtbl, 21 * A_PtrSize, "Ptr"), "Ptr", el, "Int*", &ct := 0, "HRESULT")   ; get_CurrentControlType
    try DllCall(NumGet(elVtbl, 23 * A_PtrSize, "Ptr"), "Ptr", el, "Ptr*", &pb := 0, "HRESULT")  ; get_CurrentName
    nm := pb ? StrGet(pb, "UTF-16") : ""
    if pb
        DllCall("oleaut32\SysFreeString", "Ptr", pb)
    DllCall(NumGet(elVtbl, 2 * A_PtrSize, "Ptr"), "Ptr", el, "UInt")  ; IUnknown::Release
    if (ct = 50000)                 ; UIA_ButtonControlTypeId
        return false
    if (ct = 50020 && nm != "")     ; labelled text overlay on a button
        return false
    return true
}

; Returns a raw IUIAutomation pointer (IUnknown-only interface; obtained via
; CoCreateInstance because it has no IDispatch for ComObject()).
UA_QAP_CreateUIA() {
    clsid := Buffer(16, 0)
    iid := Buffer(16, 0)
    if DllCall("ole32\CLSIDFromString", "WStr", "{ff48dba4-60ef-4201-aa87-54103eef594e}", "Ptr", clsid, "HRESULT")
        return 0
    if DllCall("ole32\CLSIDFromString", "WStr", "{30CBE57D-D9D0-452A-AB13-7AC5AC4825EE}", "Ptr", iid, "HRESULT")
        return 0
    p := 0
    if DllCall("ole32\CoCreateInstance", "Ptr", clsid, "Ptr", 0, "UInt", 1, "Ptr", iid, "Ptr*", &p := 0, "HRESULT")
        return 0
    return p
}
