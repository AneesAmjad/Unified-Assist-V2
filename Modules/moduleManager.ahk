; Central runtime feature switchboard for Unified Assist (AutoHotkey v2).
;
; #Include directives are resolved when the script starts, so modules cannot be
; unloaded safely at runtime.  Instead, modules register here and guard their
; hotkeys/timers with UA_ModuleEnabled().  States persist across restarts.

global UA_MM_Modules := Map()
global UA_MM_Menu := Menu()
global UA_MM_SettingsMenu := Menu()
global UA_MM_ConfigFile := UA_GetConfigPath("Modules.ini")
global UA_MM_ActionModules := Map()
global UA_MM_Initialized := false
global UA_MM_MenuBuilt := false
global UA_MM_ExtraItems := []

UA_MM_Init(ParentMenu := 0) {
    global UA_MM_Menu, UA_MM_SettingsMenu, UA_MM_Initialized

    if !UA_MM_Initialized
        UA_MM_Initialized := true

    if IsObject(ParentMenu) {
        try ParentMenu.Delete("Modules")
        ParentMenu.Add("Modules", UA_MM_Menu)
        try ParentMenu.Delete("Settings")
        ParentMenu.Add("Settings", UA_MM_SettingsMenu)
    }
}

; Settings and diagnostics belong to the root Settings submenu, never to
; the Modules enable/disable list. Keep the old registration API for callers.
UA_MM_AddMenuItem(Label, Callback) {
    global UA_MM_ExtraItems
    UA_MM_ExtraItems.Push(Map("label", Label, "callback", Callback))
}

; Builds both menus once. Modules contains only enable/disable controls;
; Settings contains the registered editors, options and diagnostics.
UA_MM_FinalizeMenu(*) {
    global UA_MM_Menu, UA_MM_SettingsMenu, UA_MM_Modules, UA_MM_ExtraItems, UA_MM_MenuBuilt
    if UA_MM_MenuBuilt
        return
    names := []
    for name, module in UA_MM_Modules
        names.Push(name)
    UA_MM_SortNames(names)
    UA_MM_Menu.Add("Enable All", UA_MM_EnableAll)
    UA_MM_Menu.Add("Disable All", UA_MM_DisableAll)
    UA_MM_Menu.Add()
    for name in names {
        UA_MM_Menu.Add(name, UA_MM_Toggle.Bind(name))
        UA_MM_UpdateMenu(name)
    }
    ; Surface the main application controls first; keep module-specific
    ; editors separate and alphabetically discoverable below a separator.
    for label in ["Unified Assist Settings...", "Diagnostics..."] {
        for item in UA_MM_ExtraItems {
            if item["label"] = label {
                UA_MM_SettingsMenu.Add(item["label"], item["callback"])
                break
            }
        }
    }
    editors := []
    for item in UA_MM_ExtraItems {
        if item["label"] != "Unified Assist Settings..." && item["label"] != "Diagnostics..."
            editors.Push(item)
    }
    if editors.Length {
        UA_MM_SettingsMenu.Add()
        ; Small insertion sort by label, preserving each callback identity.
        loop editors.Length - 1 {
            index := A_Index + 1
            current := editors[index]
            while index > 1 && StrCompare(editors[index - 1]["label"], current["label"], true) > 0 {
                editors[index] := editors[index - 1]
                index--
            }
            editors[index] := current
        }
        for item in editors
            UA_MM_SettingsMenu.Add(item["label"], item["callback"])
    }
    UA_MM_MenuBuilt := true
}

; Insertion sort, ascending A-Z (this AHK build has no Array.Sort).
UA_MM_SortNames(arr) {
    n := arr.Length
    loop n - 1 {
        i := A_Index
        val := arr[i + 1]
        j := i
        while (j >= 1 && StrCompare(arr[j], val, true) > 0) {
            arr[j + 1] := arr[j]
            j--
        }
        arr[j + 1] := val
    }
}

UA_MM_Register(Name, DefaultEnabled := true, OnEnable := 0, OnDisable := 0) {
    global UA_MM_Modules, UA_MM_Menu, UA_MM_ConfigFile

    if UA_MM_Modules.Has(Name)
        return UA_MM_Modules[Name]["Enabled"]

    saved := IniRead(UA_MM_ConfigFile, "Modules", Name, DefaultEnabled ? "1" : "0")
    enabled := (saved = "1")
    UA_MM_Modules[Name] := Map(
        "Enabled", enabled,
        "OnEnable", OnEnable,
        "OnDisable", OnDisable
    )

    ; Menu item is added by UA_MM_FinalizeMenu() so the list stays alphabetical.

    ; Apply a persisted disabled state immediately so timers/resources are off.
    if !enabled && IsObject(OnDisable)
        OnDisable.Call()

    return enabled
}

UA_ModuleEnabled(Name, DefaultEnabled := true) {
    global UA_MM_Modules
    return UA_MM_Modules.Has(Name) ? UA_MM_Modules[Name]["Enabled"] : DefaultEnabled
}

UA_MM_Run(Name, Callback, Params*) {
    if !UA_ModuleEnabled(Name) {
        ToolTip(Name " is disabled. Enable it from Tray > Modules.")
        SetTimer(() => ToolTip(), -1800)
        return false
    }
    return UA_Diag_Run(Name, "Run module action", (*) => Callback.Call(Params*))
}

UA_MM_MapActions(Name, ActionKeys*) {
    global UA_MM_ActionModules
    for actionKey in ActionKeys
        UA_MM_ActionModules[actionKey] := Name
}

UA_MM_ActionEnabled(ActionKey) {
    global UA_MM_ActionModules
    return !UA_MM_ActionModules.Has(ActionKey)
        || UA_ModuleEnabled(UA_MM_ActionModules[ActionKey])
}

UA_MM_SetEnabled(Name, Enabled, Persist := true) {
    global UA_MM_Modules, UA_MM_ConfigFile

    if !UA_MM_Modules.Has(Name)
        throw Error("Unknown Unified Assist module: " Name)

    module := UA_MM_Modules[Name]
    enabled := !!Enabled
    if (module["Enabled"] = enabled)
        return enabled
    if enabled && !UA_Settings_CanEnable(Name)
        return false

    wasEnabled := module["Enabled"]
    module["Enabled"] := enabled
    callback := enabled ? module["OnEnable"] : module["OnDisable"]
    try {
        if IsObject(callback)
            callback.Call()
        if Persist {
            SplitPath(UA_MM_ConfigFile, , &configDir)
            if !DirExist(configDir)
                DirCreate(configDir)
            IniWrite(enabled ? "1" : "0", UA_MM_ConfigFile, "Modules", Name)
        }
    } catch as err {
        ; Never leave a module marked enabled after failed activation (or
        ; marked disabled while its cleanup could not complete).
        module["Enabled"] := wasEnabled
        rollback := wasEnabled ? module["OnEnable"] : module["OnDisable"]
        if IsObject(rollback) {
            try rollback.Call()
            catch as rollbackErr
                UA_Diag_Record("Module Manager", "Recover " Name, rollbackErr)
        }
        UA_MM_UpdateMenu(Name)
        if Name = "Floater"
            UA_Floater_UpdateTrayMenu()
        UA_Diag_Record("Module Manager", "Set " Name " " (enabled ? "on" : "off"), err)
        return false
    }

    UA_MM_UpdateMenu(Name)
    if Name = "Floater"
        UA_Floater_UpdateTrayMenu()
    return enabled
}

UA_MM_Toggle(Name, *) {
    return UA_MM_SetEnabled(Name, !UA_ModuleEnabled(Name))
}

UA_MM_EnableAll(*) {
    return UA_MM_SetAll(true)
}

UA_MM_DisableAll(*) {
    return UA_MM_SetAll(false)
}

UA_MM_SetAll(Enabled) {
    global UA_MM_Modules

    ; Each item goes through the normal setter so cleanup/start callbacks,
    ; persisted INI state, and menu checkmarks remain consistent.
    success := true
    for name, module in UA_MM_Modules {
        if module["Enabled"] != !!Enabled && !UA_MM_SetEnabled(name, Enabled)
            success := false
    }
    return success
}

UA_MM_UpdateMenu(Name) {
    global UA_MM_Menu
    ; Item only exists after UA_MM_FinalizeMenu() has run.
    if UA_ModuleEnabled(Name) {
        try UA_MM_Menu.Check(Name)
    } else {
        try UA_MM_Menu.Uncheck(Name)
    }
}
