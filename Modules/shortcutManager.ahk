; Chord configuration and custom action registry. Direct bindings remain in
; Modules.ini and use the existing settings registration/rollback machinery.
global UA_Chord_Config := Map("chords", Map(), "custom", Map())
global UA_Chord_LoadError := ""

UA_Chord_CleanupDefaults() {
    return Map(UA_TC_PresetActionKey("Errors and Warnings"), "T E",
        UA_TC_PresetActionKey("Privacy Masking"), "T P",
        UA_TC_PresetActionKey("Smart Log Cleanup"), "T M")
}

UA_Chord_UtilityDefaults() {
    return Map("text_actions", "T A", "text_title", "T T", "text_sentence", "T N",
        "text_whitespace", "T W", "text_screen_spellcheck", "T O", "window_dock_toggle", "W P", "window_dock_choose", "W D",
        "automation_record", "A R", "automation_play", "A P", "automation_toolbar", "A T",
        "automation", "A O", "triage_start", "F T", "capture_screen", "N A",
        "shelf_toggle", "F S", "qap_keyboard", "Q A")
}

; Additional mnemonic defaults. Keep existing assignments and custom scopes intact.
UA_Chord_ExpandedDefaults() {
    return Map(
        "automation_pause", "A S", "action_chains_settings", "A C", "monitor_off", "W O",
        "calculator", "U C", "advanced_calc", "U A",
        "idle_mouse_toggle", "U I T", "idle_mouse_options", "U I S", "input_lock", "U L",
        "resource_monitor", "U R", "shelf_bubble", "F H B", "shelf_add", "F H A",
        "window_dock_clear", "W C", "tray_hide", "W H", "tray_restore", "W U",
        "task_view", "W T", "show_desktop", "W S", "window_next_monitor", "W M N",
        "window_previous_monitor", "W M P", "copy_file_info", "F I I", "copy_file_content", "F I C",
        "file_properties", "F I P", "file_checksum", "F I H", "compare_folders", "F B C",
        "folder_sizes", "F B S", "empty_folders", "F B E", "duplicate_files", "F B D",
        "folder_tree", "F B T", "folder_templates", "F B F", "advanced_file_selection", "F B A",
        "rename_simplify", "F N S", "rename_translate", "F N T", "rename_replace", "F N R",
        "rename_csv", "F N C", "rename_undo", "F N U", "file_undo", "F U Z",
        "file_undo_history", "F U H", "link_pick", "F L P",
        "link_paste", "F L A", "link_inspect", "F L I", "create_folder", "F M C",
        "move_folder", "F M M", "advanced_transfer", "F M T", "unpack_folder", "F M U",
        "simplify_structure", "F M S", "extract_folder", "F X E", "split_file", "F X S",
        "join_file", "F X J", "triage_ai", "F A O", "open_explorer", "F O",
        "paste_as_file_desktop", "F P", "text_markdown_inline", "T K I", "text_markdown_code", "T K C",
        "text_markdown_list", "T K L", "text_saved_corrections", "T F", "text_snippets", "T H",
        "snippets_quick_add", "T J", "quickadd_native", "N O", "inbox", "N I",
        "notes_hide", "N H", "notes_show", "N V", "obsidian_open_vault", "N B V",
        "obsidian_open_last", "N B L", "quickadd_open_archive", "N B A", "github_quick_issue", "G I",
        "github_issue_browser", "G B", "git_sync", "G S", "git_sync_all", "G A",
        "unified_settings", "U S", "local_ai_settings", "I S", "local_ai_refresh_models", "I R",
        "queue_cut", "C X", "queue_clear", "C R", "clipboard_append", "C A",
        "terminal", "Q T", "terminal_open", "Q W", "palette", "Q S",
        "pie_toggle", "Q P", "view_details", "F V D", "view_thumbnails", "F V T",
        "view_large", "F V I", "view_list", "F V L", "view_group", "F V G",
        UA_TC_PresetActionKey("General Text"), "T G", UA_TC_PresetActionKey("Code Cleanup"), "T B", UA_TriageAI_PresetKey("Customer and project"), "F A P",
        UA_TriageAI_PresetKey("Invoices and documents"), "F A I", UA_TriageAI_PresetKey("Final and working artwork"), "F A D")
}

; Default application scenarios are ordinary custom actions so Setup actions
; can edit or remove them. The stored defaultKey keeps the factory shortcut
; available through Restore default without locking the scenario itself.
UA_Chord_DefaultScenarios() {
    return Map(
        "custom_archive_everything", Map("type", "ua_action", "action", "archive",
            "label", "Archive selection in Everything", "exe", "Everything.exe", "defaultKey", "#+z"))
}

UA_Chord_AddScenarioDefaults(config) {
    if config.Get("scenarioDefaultsVersion", 0) >= 1
        return false
    for id, item in UA_Chord_DefaultScenarios()
        if !config["custom"].Has(id)
            config["custom"][id] := UA_Item_Clone(item)
    config["scenarioDefaultsVersion"] := 1
    return true
}

UA_Chord_DefaultConfig() {
    config := Map("chords", Map("text_upper", "T U", "text_lower", "T L",
        "text_spellcheck", "T S", "text_cleanup", "T C", "quick_lookup", "T D",
        "capture", "N Q", "scratchpad", "N S", "smart_rename", "F R",
        "extract_here", "F E", "archive", "F Z", "running_apps", "W R",
        "queue_copy", "C C", "queue_paste", "C P"), "custom", Map(), "cleanupDefaultsVersion", 2, "utilityDefaultsVersion", 2, "expandedDefaultsVersion", 3, "scenarioDefaultsVersion", 1)
    for id, item in UA_Chord_DefaultScenarios()
        config["custom"][id] := UA_Item_Clone(item)
    for id, sequence in UA_Chord_CleanupDefaults()
        config["chords"][id] := sequence
    for id, sequence in UA_Chord_UtilityDefaults()
        config["chords"][id] := sequence
    for id, sequence in UA_Chord_ExpandedDefaults()
        config["chords"][id] := sequence
    return config
}

; One-time opt-in defaults for existing installations. Never displace a
; user's existing exact or prefix chord, even if scoped to another app.
UA_Chord_AddCleanupDefaults(config) {
    cleanupVersion := config.Get("cleanupDefaultsVersion", 0)
    if cleanupVersion >= 2
        return false
    for id, sequence in UA_Chord_CleanupDefaults() {
        ; Version 2 introduces only the Smart preset. Do not restore old
        ; defaults that a user deliberately removed after version 1.
        if cleanupVersion >= 1 && id != UA_TC_PresetActionKey("Smart Log Cleanup")
            continue
        if config["chords"].Has(id)
            continue
        conflict := false
        for otherId, raw in config["chords"] {
            otherSequence := UA_Chord_Parse(raw)
            if otherSequence != "" && (sequence = otherSequence || InStr(sequence, otherSequence " ") = 1
                || InStr(otherSequence, sequence " ") = 1) {
                conflict := true
                break
            }
        }
        if !conflict
            config["chords"][id] := sequence
    }
    config["cleanupDefaultsVersion"] := 2
    return true
}

UA_Chord_AddUtilityDefaults(config) {
    utilityVersion := config.Get("utilityDefaultsVersion", 0)
    if utilityVersion >= 2
        return false
    for id, sequence in UA_Chord_UtilityDefaults() {
        if utilityVersion >= 1 && id != "text_screen_spellcheck"
            continue
        if config["chords"].Has(id)
            continue
        conflict := false
        for otherId, raw in config["chords"] {
            otherSequence := UA_Chord_Parse(raw)
            if otherSequence != "" && (sequence = otherSequence || InStr(sequence, otherSequence " ") = 1
                || InStr(otherSequence, sequence " ") = 1) {
                conflict := true
                break
            }
        }
        if !conflict
            config["chords"][id] := sequence
    }
    config["utilityDefaultsVersion"] := 2
    return true
}

UA_Chord_AddExpandedDefaults(config) {
    expandedVersion := config.Get("expandedDefaultsVersion", 0)
    if expandedVersion >= 4
        return false
    for id, sequence in UA_Chord_ExpandedDefaults() {
        ; Version 2 added Git Sync / Settings; version 3 adds Action Chains / Monitor Off;
        ; version 4 adds File Undo. Do not restore earlier defaults a user may have removed.
        if expandedVersion >= 3 && id != "file_undo" && id != "file_undo_history"
            continue
        if expandedVersion >= 2 && id != "action_chains_settings" && id != "monitor_off"
            && id != "file_undo" && id != "file_undo_history"
            continue
        if expandedVersion = 1 && id != "git_sync" && id != "git_sync_all" && id != "unified_settings"
            && id != "action_chains_settings" && id != "monitor_off"
            && id != "file_undo" && id != "file_undo_history"
            continue
        if config["chords"].Has(id)
            continue
        conflict := false
        for otherId, raw in config["chords"] {
            otherSequence := UA_Chord_Parse(raw)
            if otherSequence != "" && (sequence = otherSequence || InStr(sequence, otherSequence " ") = 1
                || InStr(otherSequence, sequence " ") = 1) {
                conflict := true
                break
            }
        }
        if !conflict
            config["chords"][id] := sequence
    }
    config["expandedDefaultsVersion"] := 4
    return true
}

UA_Chord_Parse(value) {
    value := StrUpper(Trim(value))
    if value = ""
        return ""
    value := RegExReplace(value, "[ \t]+", " ")
    if !RegExMatch(value, "^[A-Z0-9]( [A-Z0-9]){0,2}$")
        throw ValueError("Use one to three letter/digit keys separated by spaces, e.g. T S P.")
    return value
}

UA_Chord_ValidateLeader(key) {
    if key = ""
        return
    key := UA_Settings_Parse(key)
    if !RegExMatch(key, "^[\^!+#]+") || !GetKeyVK(RegExReplace(key, "^[\^!+#]+"))
        || RegExMatch(key, "i)(Button[12]?|Wheel(Up|Down|Left|Right)|ScrollLock|F12)$")
        throw ValueError("Chord leader requires a modified keyboard key (e.g. Ctrl+Win+J).")
    if RegExMatch(RegExReplace(key, "^[\^!+#]+"), "i)^(L|R)?(Ctrl|Control|Alt|Shift|Win)$")
        throw ValueError("Chord leader must end in a non-modifier key.")
}

UA_Chord_FindBinding(id) {
    global UA_Settings_Bindings
    for entry in UA_Settings_Bindings
        if entry["Id"] = id
            return entry
    return 0
}

UA_Chord_AppScope(item) {
    exe := Trim(item.Get("exe", ""))
    if exe = ""
        return "Global"
    if !RegExMatch(exe, 'i)^[^\\/:*?"<>|]+\.exe$')
        throw ValueError("Application scope requires an executable name, e.g. Photoshop.exe.")
    return "App: " StrLower(exe)
}

UA_Chord_IsAppScope(scope) => InStr(scope, "App: ") = 1

UA_Chord_ParseExclusions(value) {
    if Type(value) != "String"
        throw ValueError("Excluded applications must be executable names separated by commas or semicolons.")
    names := Map(), result := ""
    value := StrReplace(StrReplace(value, "`r`n", ";"), "`n", ";")
    for raw in StrSplit(StrReplace(value, ",", ";"), ";") {
        exeName := StrLower(Trim(raw))
        if exeName = ""
            continue
        UA_Chord_AppScope(Map("exe", exeName))
        if names.Has(exeName)
            continue
        names[exeName] := true
        result .= (result = "" ? "" : ";") exeName
    }
    return result
}

UA_Chord_Exclusions(id, config := 0) {
    global UA_Chord_Config
    if !IsObject(config)
        config := UA_Chord_Config
    return config.Has("excludeApps") ? config["excludeApps"].Get(id, "") : ""
}

UA_Chord_Excluded(id, exeName, config := 0) {
    exclusions := UA_Chord_Exclusions(id, config)
    return exclusions != "" && InStr(";" exclusions ";", ";" StrLower(exeName) ";") != 0
}

UA_Chord_ExclusionActive(id) {
    if UA_Chord_Exclusions(id) = ""
        return false
    ; Fail closed when an application restriction exists but its process cannot
    ; be identified, instead of firing a shortcut in a potentially excluded app.
    try return UA_Chord_Excluded(id, WinGetProcessName("A"))
    catch
        return true
}

UA_Chord_ScopesOverlap(a, aId, b, bId, config := 0) {
    if !UA_Settings_Overlap(a, b)
        return false
    if UA_Chord_IsAppScope(a) && UA_Chord_Excluded(bId, SubStr(a, 6), config)
        return false
    if UA_Chord_IsAppScope(b) && UA_Chord_Excluded(aId, SubStr(b, 6), config)
        return false
    ; Two exclusion scopes overlap in all remaining apps. Be conservative
    ; about intrinsic window-class scopes that cannot be reduced to an EXE.
    return true
}

UA_Chord_SetExclusions(config, id, value) {
    value := UA_Chord_ParseExclusions(value)
    if !config.Has("excludeApps")
        config["excludeApps"] := Map()
    if value != ""
        config["excludeApps"][id] := value
    else if config["excludeApps"].Has(id)
        config["excludeApps"].Delete(id)
}


UA_Chord_Eligible(entry) {
    ; Mouse position and physical wheel/gesture actions retain their native
    ; direct triggers. Recovery commands retain their deliberate hotkeys;
    ; custom built-in recovery actions use the shared confirmation path.
    if UA_Settings_Locked(entry) || entry["Id"] = "chord_leader"
        return false
    if InStr("|Taskbar|Tray|Tray sound|Notes mouse|", "|" entry["Scope"] "|")
        return false
    return !RegExMatch(entry["Id"], "i)^(instant_(apps|windows)_(next|previous)|qap_mouse|pie_wheel|tray_hide_mouse|force_close_app|resume_active_app|restart_explorer|lock_keyboard|lock_mouse|lock_both)$")
}

UA_Chord_Validate(config) {
    if !(config is Map) || !(config.Get("chords", 0) is Map) || !(config.Get("custom", 0) is Map)
        throw ValueError("Invalid chord configuration.")
    for id, item in config["custom"] {
        if !RegExMatch(id, "^custom_[a-z0-9_]+$") || !(item is Map)
            throw ValueError("Invalid custom shortcut ID.")
        if !InStr("|ua_action|app_launch|app_switch|app_open|shortcut|text|run|command|", "|" item.Get("type", "") "|")
            throw ValueError("Unsupported custom shortcut action.")
        UA_Chord_AppScope(item)
        UA_Items_Validate([item])
        if item.Has("defaultKey") {
            if Type(item["defaultKey"]) != "String"
                throw ValueError("Invalid default shortcut for custom action: " item.Get("label", ""))
            if item["defaultKey"] != ""
                UA_Settings_Parse(item["defaultKey"])
        }
        ; A deleted cleanup preset leaves a disabled reference, not an
        ; invalid chord registry. Dispatch still requires an existing preset.
        if item["type"] = "ua_action" && !IsObject(UA_Action_Get(item["action"]))
            && !UA_TC_IsPresetAction(item["action"])
            throw ValueError("Unknown built-in action: " item["action"])
    }
    if config.Has("excludeApps") {
        if !(config["excludeApps"] is Map)
            throw ValueError("Invalid excluded application configuration.")
        for id, raw in config["excludeApps"] {
            entry := UA_Chord_FindBinding(id)
            if !config["custom"].Has(id) && (!IsObject(entry) || UA_Settings_Locked(entry) || entry.Get("Custom", false))
                throw ValueError("Unknown or reserved application exclusion: " id)
            config["excludeApps"][id] := UA_Chord_ParseExclusions(raw)
            if config["custom"].Has(id) {
                includedScope := UA_Chord_AppScope(config["custom"][id])
                if UA_Chord_IsAppScope(includedScope) && UA_Chord_Excluded(id, SubStr(includedScope, 6), config)
                    throw ValueError("Included application is also excluded: " config["custom"][id]["label"])
            }
        }
    }
    seen := []
    for id, raw in config["chords"] {
        sequence := UA_Chord_Parse(raw)
        if sequence = ""
            continue
        if config["custom"].Has(id) {
            item := config["custom"][id]
            scope := UA_Chord_AppScope(item)
            label := item["label"]
        } else {
            entry := UA_Chord_FindBinding(id)
            if !IsObject(entry) || entry.Get("Custom", false) || !UA_Chord_Eligible(entry)
                throw ValueError("Unknown or reserved chord action: " id)
            scope := entry["Scope"]
            label := entry["Label"]
        }
        for other in seen {
            if !UA_Chord_ScopesOverlap(scope, id, other["scope"], other["id"], config)
                continue
            if sequence = other["sequence"] {
                ; An exact application binding may override a global or
                ; window-class fallback.
                if (UA_Chord_IsAppScope(scope) && UA_Settings_AppCanOverride(other["scope"]))
                    || (UA_Settings_AppCanOverride(scope) && UA_Chord_IsAppScope(other["scope"]))
                    continue
            } else if InStr(sequence, other["sequence"] " ") != 1 && InStr(other["sequence"], sequence " ") != 1
                continue
            throw ValueError(sequence ": " label " conflicts with " other["label"] " (" other["sequence"] ").")
        }
        seen.Push(Map("sequence", sequence, "scope", scope, "label", label, "id", id))
    }
}

UA_Chord_AddCustom(id, item) {
    global UA_Settings_Bindings
    UA_Settings_Add(id, "", item["label"], item.Get("defaultKey", ""), UA_Chord_AppScope(item), UA_Chord_InvokeCustom.Bind(id), "$")
    entry := UA_Settings_Bindings[UA_Settings_Bindings.Length]
    entry["Custom"] := true
    return entry
}

UA_Chord_PruneStale(config) {
    if !(config is Map) || !(config.Get("chords", 0) is Map) || !(config.Get("custom", 0) is Map)
        return
    stale := []
    for id in config["chords"] {
        entry := UA_Chord_FindBinding(id)
        if !config["custom"].Has(id) && (!IsObject(entry) || entry.Get("Intrinsic", false))
            stale.Push(id)
    }
    for id in stale
        config["chords"].Delete(id)
    if config.Get("excludeApps", 0) is Map {
        stale := []
        for id in config["excludeApps"] {
            entry := UA_Chord_FindBinding(id)
            if !config["custom"].Has(id) && (!IsObject(entry) || entry.Get("Intrinsic", false))
                stale.Push(id)
        }
        for id in stale
            config["excludeApps"].Delete(id)
    }
}

UA_Chord_LoadRegistry() {
    global UA_Chord_Config, UA_Chord_LoadError, UA_Settings_Bindings
    UA_Settings_Add("chord_leader", "", "Chord leader", "#w", "Global", UA_Chord_Start, "$")
    configPath := UA_GetConfigPath("ChordShortcuts.json")
    try {
        candidate := FileExist(configPath) ? Json.parse(FileRead(configPath, "UTF-8")) : UA_Chord_DefaultConfig()
        ; Removed module/menu IDs do not prevent remaining chords from loading.
        UA_Chord_PruneStale(candidate)
        UA_Chord_Validate(candidate)
        cleanupMigrated := UA_Chord_AddCleanupDefaults(candidate)
        utilityMigrated := UA_Chord_AddUtilityDefaults(candidate)
        expandedMigrated := UA_Chord_AddExpandedDefaults(candidate)
        scenarioMigrated := UA_Chord_AddScenarioDefaults(candidate)
        if cleanupMigrated || utilityMigrated || expandedMigrated || scenarioMigrated {
            UA_Chord_Validate(candidate)
            try UA_Config_Write(configPath, candidate)
            catch as migrationErr
                UA_Diag_Record("Settings", "Save chord defaults", migrationErr)
        }
        for id, item in candidate["custom"]
            UA_Chord_AddCustom(id, item)
        UA_Chord_Config := candidate
        UA_Chord_LoadError := ""
    } catch as err {
        ; No half-loaded custom bindings survive a failed config load.
        index := UA_Settings_Bindings.Length
        while index >= 1 {
            if UA_Settings_Bindings[index].Get("Custom", false)
                UA_Settings_Bindings.RemoveAt(index)
            index--
        }
        UA_Chord_LoadError := err.Message
        UA_Chord_Config := Map("chords", Map(), "custom", Map())
        UA_Diag_Record("Settings", "Load chord shortcuts", err)
    }
}

; Draft inventory does not register hotkeys or mutate live entries.
UA_Chord_BuildBindings(config, reuseLive := false) {
    global UA_Settings_Bindings
    result := []
    for entry in UA_Settings_Bindings
        if !entry.Get("Custom", false)
            result.Push(entry)
    for id, item in config["custom"] {
        scope := UA_Chord_AppScope(item)
        existing := UA_Chord_FindBinding(id)
        if reuseLive && IsObject(existing) && existing.Get("Custom", false)
            && existing["Scope"] = scope && existing["Label"] = item["label"]
            && existing["Default"] = item.Get("defaultKey", "") {
            result.Push(existing)
            continue
        }
        entry := Map("Id", id, "Module", "", "Label", item["label"], "Default", item.Get("defaultKey", ""),
            "Key", IsObject(existing) ? existing["Key"] : "", "Scope", scope,
            "Callback", UA_Chord_InvokeCustom.Bind(id), "Prefix", "$", "Fixed", false,
            "Registered", "", "Custom", true)
        entry["Predicate"] := UA_Settings_Active.Bind(entry)
        result.Push(entry)
    }
    return result
}

; One transaction for module state, direct bindings and chord/custom data.
; The two existing on-disk formats remain compatible with previous versions.
; Stage both files before applying runtime changes. If either move fails,
; restore the previous chord file and hotkey variants before reporting failure.
UA_Chord_CommitSettings(candidate, keys, states, bypass, moduleChanges := false) {
    global UA_Chord_Config, UA_Chord_LoadError, UA_Settings_Bindings, UA_MM_ConfigFile
    candidate := UA_Item_Clone(candidate)
    UA_Chord_Validate(candidate)
    writeChords := UA_Chord_LoadError = ""
    if !writeChords && (candidate["chords"].Count || candidate["custom"].Count || candidate.Get("excludeApps", Map()).Count)
        throw Error("Repair ChordShortcuts.json and reload before changing chord bindings.")
    desired := UA_Chord_BuildBindings(candidate, true)
    keys := keys.Clone()
    for entry in desired {
        if entry.Get("Intrinsic", false)
            keys[entry["Id"]] := entry["Default"]
        else if !entry["Fixed"]
            keys[entry["Id"]] := UA_Settings_Parse(keys.Get(entry["Id"], entry["Key"]))
    }
    conflicts := UA_Settings_FindConflicts(keys, states, desired, candidate)
    if conflicts.Length
        throw ValueError(conflicts[1]["Text"])
    UA_Chord_ValidateLeader(keys.Get("chord_leader", ""))
    oldBindings := UA_Settings_Bindings
    removed := [], keep := Map()
    for entry in desired
        keep[ObjPtr(entry)] := true
    for entry in oldBindings
        if entry.Get("Custom", false) && !keep.Has(ObjPtr(entry))
            removed.Push(entry)
    configPath := UA_GetConfigPath("ChordShortcuts.json")
    suffix := ".settings-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount ".tmp"
    iniTemp := UA_MM_ConfigFile suffix
    jsonTemp := configPath suffix
    backupPath := configPath suffix ".bak"
    hadJson := FileExist(configPath) != ""
    replacedJson := false, runtimeChanges := [], retainBackup := false
    priorCritical := Critical("On")
    try {
        if FileExist(UA_MM_ConfigFile)
            FileCopy(UA_MM_ConfigFile, iniTemp)
        for name, enabled in states
            IniWrite(enabled ? "1" : "0", iniTemp, "Modules", name)
        IniWrite(bypass ? "1" : "0", iniTemp, "PowerShell", "TrustedBypass")
        for entry in desired {
            if entry.Get("Intrinsic", false) {
                IniDelete(iniTemp, "Hotkeys", entry["Id"])
                continue
            }
            if entry["Fixed"]
                continue
            id := entry["Id"]
            IniWrite(keys[id], iniTemp, "Hotkeys", id)
        }
        for entry in oldBindings {
            if entry.Get("Custom", false) && !candidate["custom"].Has(entry["Id"])
                IniDelete(iniTemp, "Hotkeys", entry["Id"])
        }
        if writeChords {
            FileAppend(Json.stringify(candidate), jsonTemp, "UTF-8")
            if hadJson
                FileCopy(configPath, backupPath)
        }
        if !moduleChanges
            runtimeChanges := UA_Settings_ApplyRuntime(keys, desired, removed)
        if writeChords {
            FileMove(jsonTemp, configPath, true)
            replacedJson := true
        }
        FileMove(iniTemp, UA_MM_ConfigFile, true)
        if !moduleChanges {
            for entry in desired
                if keys.Has(entry["Id"])
                    entry["Key"] := keys[entry["Id"]]
            UA_Settings_Bindings := desired
            UA_Chord_Config := candidate
        }
    } catch as err {
        if runtimeChanges.Length
            UA_Settings_RestoreRuntime(runtimeChanges)
        if replacedJson {
            try {
                if hadJson
                    FileMove(backupPath, configPath, true)
                else
                    FileDelete(configPath)
            } catch as rollbackError {
                retainBackup := true
                UA_Diag_Record("Settings", "Restore chord file; backup retained at " backupPath, rollbackError)
                throw Error(err.Message " / Chord file rollback failed: " rollbackError.Message)
            }
        }
        throw err
    } finally {
        for stagedPath in [iniTemp, jsonTemp, backupPath] {
            if retainBackup && stagedPath = backupPath
                continue
            if FileExist(stagedPath)
                try FileDelete(stagedPath)
        }
        Critical(priorCritical)
    }
}
