; Shared context, rules, action catalog and dispatch. Presentation stays in each launcher.

UA_Context_Capture(invocation := "keyboard", hwnd := 0) {
    if !hwnd {
        if invocation = "mouse" {
            MouseGetPos(, , &hwnd)
            if hwnd
                hwnd := DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")
        } else
            hwnd := WinExist("A")
    }
    ctx := Map("hwnd", hwnd, "exe", "", "class", "", "title", "", "pid", 0,
        "uaContext", "global", "folder", "", "invocation", invocation, "selection", [], "selectionCount", 0)
    if !hwnd
        return ctx
    try ctx["exe"] := WinGetProcessName("ahk_id " hwnd)
    try ctx["class"] := WinGetClass("ahk_id " hwnd)
    try ctx["title"] := WinGetTitle("ahk_id " hwnd)
    try ctx["pid"] := WinGetPID("ahk_id " hwnd)
    try ctx["folder"] := UA_GetActiveFolderPath(hwnd)
    if WinExist("File Triage Mode ahk_id " hwnd)
        ctx["uaContext"] := "triage"
    else if ctx["class"] = "CabinetWClass" || ctx["class"] = "ExploreWClass" || ctx["class"] = "#32770" || ctx["class"] = "EVERYTHING_(1.5a)"
        ctx["uaContext"] := "explorer"
    else {
        try {
            if WinExist("ahk_id " hwnd " ahk_group NotesGroup")
                ctx["uaContext"] := "notes"
        }
    }
    ; Read Explorer selection without changing focus or the clipboard.
    if ctx["class"] = "CabinetWClass" || ctx["class"] = "ExploreWClass" {
        try {
            for window in ComObject("Shell.Application").Windows {
                if window.HWND != hwnd
                    continue
                for selected in window.Document.SelectedItems
                    ctx["selection"].Push(selected.Path)
                break
            }
        }
    }
    ctx["selectionCount"] := ctx["selection"].Length
    return ctx
}

UA_Context_ValueMatches(expected, actual, exact := true) {
    for value in (expected is Array ? expected : [expected])
        if exact ? (StrLower(value) = StrLower(actual)) : InStr(StrLower(actual), StrLower(value))
            return true
    return false
}

UA_Context_Matches(rule, ctx) {
    if !IsObject(rule)
        return true
    if rule.Has("all") {
        for child in rule["all"]
            if !UA_Context_Matches(child, ctx)
                return false
    }
    if rule.Has("any") {
        matched := false
        for child in rule["any"]
            matched := matched || UA_Context_Matches(child, ctx)
        if !matched
            return false
    }
    if rule.Has("not") && UA_Context_Matches(rule["not"], ctx)
        return false
    for key, field in Map("context", "uaContext", "exe", "exe", "class", "class", "invocation", "invocation")
        if rule.Has(key) && !UA_Context_ValueMatches(rule[key], ctx.Get(field, ""))
            return false
    for key in ["title", "folder"]
        if rule.Has(key) && !UA_Context_ValueMatches(rule[key], ctx.Get(key, ""), false)
            return false
    count := ctx.Get("selectionCount", 0)
    if rule.Has("selectionMin") && count < rule["selectionMin"]
        return false
    if rule.Has("selectionMax") && count > rule["selectionMax"]
        return false
    if rule.Has("extensions") {
        if !count
            return false
        for path in ctx["selection"] {
            SplitPath(path, , , &extension)
            if !UA_Context_ValueMatches(rule["extensions"], extension)
                return false
        }
    }
    return true
}

UA_Action_Availability(key, ctx, resolvedAction := 0) {
    global UA_MM_ActionModules, UA_ClipQueue
    ; A caller walking a fresh catalogue already has the action definition.
    ; Other callers (including dispatch) still resolve it from current state.
    action := IsObject(resolvedAction) && resolvedAction.key = key ? resolvedAction : UA_Action_Get(key)
    reason := ""
    if !IsObject(action)
        reason := "Unknown action: " key
    else if UA_ER_Has(key) && !UA_ER_Available(key)
        reason := "External script is disabled or missing."
    else if UA_Chain_Has(key) && !UA_Chain_EntryEnabled(key)
        reason := "Action chain is disabled."
    else if !UA_MM_ActionEnabled(key)
        reason := UA_MM_ActionModules.Get(key, "Action module") " is disabled."
    else if action.context != "global" && action.context != ctx.Get("uaContext", "global")
        reason := "Requires " action.context " context."
    else if (key = "queue_clear" || key = "queue_paste") && !UA_ClipQueue.Length
        reason := "Clipboard queue is empty."
    return Map("available", reason = "", "reason", reason)
}

; Read-only inspector captures the target before opening its own window.
UA_Context_Inspect(*) {
    ctx := UA_Context_Capture()
    details := ""
    for key in ["hwnd", "exe", "class", "title", "uaContext", "folder", "invocation", "selectionCount"]
        details .= key ": " ctx[key] "`n"
    MsgBox(details, "Unified Assist Context")
}

UA_Action_Get(key) {
    for action in UA_GetActions()
        if action.key = key
            return action
    ; Preserve already configured clipboard actions without advertising
    ; retired presets in new menus or action pickers.
    if UA_TC_IsPresetAction(key) {
        retiredPreset := UA_TC_LegacyPresetAction(key)
        if IsObject(retiredPreset) {
            UA_MM_MapActions("Text Cleanup", key)
            return {key:key, name:"Text Cleanup: " retiredPreset["name"] " (legacy clipboard)", shortcut:"", context:"global"}
        }
    }
    return 0
}

; Shared, read-only action inventory for every launcher/editor. Ownership
; derives from the Module Manager mapping, not duplicated in UI definitions.
UA_Action_ListForPicker(query := "") {
    global UA_MM_ActionModules
    matches := []
    search := StrLower(Trim(query))
    for action in UA_GetActions() {
        owner := UA_MM_ActionModules.Get(action.key, "Core")
        if search != "" && !InStr(StrLower(action.name " " action.key " " owner " " action.context), search)
            continue
        matches.Push(Map("key", action.key, "name", action.name,
            "owner", owner, "context", action.context,
            "available", UA_MM_ActionEnabled(action.key) && (!UA_ER_Has(action.key) || UA_ER_Available(action.key))
                && (!UA_Chain_Has(action.key) || UA_Chain_EntryEnabled(action.key))))
    }
    return matches
}

UA_Action_Invoke(key, ctx, rawResult := false) {
    state := UA_Action_Availability(key, ctx)
    if !state["available"] {
        ToolTip(state["reason"])
        SetTimer(() => ToolTip(), -2000)
        return false
    }
    if UA_Chain_Has(key)
        return UA_Chain_Run(key, ctx)
    if key = "force_close_app" || key = "resume_active_app" || key = "restart_explorer" || key = "resource_monitor"
        return UA_WM_InvokeRecovery(key, ctx)
    if key = "window_dock_toggle"
        return ctx.Get("hwnd", 0) ? UA_WD_Toggle(ctx["hwnd"], ctx.Get("pid", 0)) : false
    if key = "pip_toggle"
        return UA_PiP_Toggle(ctx.Get("hwnd", 0), true)
    if key = "text_screen_spellcheck"
        return rawResult ? UA_ExecuteActionResult(key) : UA_ExecuteAction(key)
    if UA_ER_Has(key) || key = "external_run_settings" || key = "action_chains_settings"
        return rawResult ? UA_ExecuteActionResult(key) : UA_ExecuteAction(key)
    if key = "window_dock_choose" || key = "window_dock_clear" || key = "shelf_bubble" || key = "shelf_show"
        return rawResult ? UA_ExecuteActionResult(key) : UA_ExecuteAction(key)
    if UA_TriageAI_IsAction(key)
        return UA_TriageAI_Launch(key, ctx.Get("hwnd", 0), ctx.Get("uaContext", "") = "explorer" ? ctx.Get("folder", "") : "")
    ; Clipboard presets do not depend on focus or a surviving target window.
    if UA_TC_IsPresetAction(key) || UA_FT_IsPresetAction(key)
        return rawResult ? UA_ExecuteActionResult(key) : UA_ExecuteAction(key)
    hwnd := ctx.Get("hwnd", 0)
    ; Most existing handlers act on the active window: restore the captured target.
    if hwnd {
        if !WinExist("ahk_id " hwnd) || WinGetPID("ahk_id " hwnd) != ctx.Get("pid", 0)
            return false
        WinActivate("ahk_id " hwnd)
        if !WinWaitActive("ahk_id " hwnd, , 1)
            return false
    }
    return rawResult ? UA_ExecuteActionResult(key, hwnd) : UA_ExecuteAction(key, hwnd)
}

UA_GetActions() {
    return UA_Action_BuildCatalog(true)
}

; Only built-in names are immutable. Resolve user-defined entries live.
UA_Action_Label(key) {
    static labels := Map()
    if !labels.Count {
        built := Map()
        built.CaseSense := "Off"
        for action in UA_Action_BuildCatalog(false)
            built[action.key] := action.name
        labels := built
    }
    if labels.Has(key)
        return labels[key]
    for action in UA_GetActions()
        if action.key = key
            return action.name
    return key
}

UA_Action_BuildCatalog(includeDynamic) {
    UA_actions := []
    UA_actions.Push({key:"automation", name:"Automation: Open", shortcut:"", context:"global"})
    UA_actions.Push({key:"automation_record", name:"Automation: Start / stop recording", shortcut:"", context:"global"})
    UA_actions.Push({key:"automation_play", name:"Automation: Replay last recording", shortcut:"", context:"global"})
    UA_actions.Push({key:"automation_toolbar", name:"Automation: Quick toolbar", shortcut:"", context:"global"})
    UA_actions.Push({key:"automation_pause", name:"Automation: Pause / resume", shortcut:"", context:"global"})
    UA_actions.Push({key:"automation_stop", name:"Automation: Stop", shortcut:"Ctrl+Alt+Shift+F12", context:"global"})
    UA_actions.Push({key:"quick_capture", name:"Quick Note / Simple Capture", shortcut:"Win+A", context:"global"})
    UA_actions.Push({key:"scratchpad", name:"Scratchpad", shortcut:"", context:"global"})
    UA_actions.Push({key:"quick_capture_screenshot", name:"Advanced Capture", shortcut:"Win+Shift+A", context:"global"})
    UA_actions.Push({key:"github_quick_issue", name:"GitHub Quick Issue", shortcut:"", context:"global"})
    UA_actions.Push({key:"github_issue_browser", name:"GitHub Issue Browser", shortcut:"", context:"global"})
    UA_actions.Push({key:"local_ai_settings", name:"Local AI: Settings", shortcut:"", context:"global"})
    UA_actions.Push({key:"local_ai_refresh_models", name:"Local AI: Refresh models", shortcut:"", context:"global"})
    UA_actions.Push({key:"git_sync", name:"Git Sync: Status", shortcut:"", context:"global"})
    UA_actions.Push({key:"git_sync_current", name:"Git Sync: Sync Current Repository", shortcut:"", context:"global"})
    UA_actions.Push({key:"git_sync_all", name:"Git Sync: Sync All Repositories", shortcut:"", context:"global"})
    UA_actions.Push({key:"git_sync_repo", name:"Git Sync: Sync Repository...", shortcut:"", context:"global"})
    UA_actions.Push({key:"quickadd_native_picker", name:"Open Obsidian QuickAdd Chooser", shortcut:"Win+C", context:"global"})
    UA_actions.Push({key:"obsidian_open_vault", name:"Open Obsidian Vault", shortcut:"", context:"global"})
    UA_actions.Push({key:"obsidian_open_last", name:"Open Last QuickAdd Result", shortcut:"", context:"global"})
    UA_actions.Push({key:"quickadd_open_archive", name:"Open QuickAdd Capture Archive", shortcut:"", context:"global"})
    UA_actions.Push({key:"open_inbox", name:"Open Today's Inbox", shortcut:"Win+Alt+O", context:"global"})
    UA_actions.Push({key:"triage_mode", name:"Start File Triage Mode", shortcut:"Win+Alt+J", context:"global"})
    if includeDynamic
        UA_TriageAI_AppendActions(UA_actions)
    UA_actions.Push({key:"calc", name:"Launch Calculator", shortcut:"Pause", context:"global"})
    UA_actions.Push({key:"advanced_calc", name:"Advanced Multi-Row Calculator", shortcut:"Shift+Pause", context:"global"})
    UA_actions.Push({key:"close_class", name:"Close Active Window Class", shortcut:"Ctrl+Shift+Right Click", context:"global"})
    UA_actions.Push({key:"force_close_app", name:"Force Close Active App", shortcut:"Ctrl+Win+Shift+Alt+F4", context:"global"})
    UA_actions.Push({key:"resume_active_app", name:"Resume Active App", shortcut:"Ctrl+Win+Shift+Alt+R", context:"global"})
    UA_actions.Push({key:"restart_explorer", name:"Restart Explorer", shortcut:"Ctrl+Win+Shift+Alt+E", context:"global"})
    UA_actions.Push({key:"resource_monitor", name:"Open Resource Monitor", shortcut:"", context:"global"})
    UA_actions.Push({key:"mwt_hide", name:"Hide Active Window to Tray", shortcut:"Ctrl+Win+H", context:"global"})
    UA_actions.Push({key:"mwt_unhide_last", name:"Restore Last Hidden Window", shortcut:"Ctrl+Win+U", context:"global"})
    UA_actions.Push({key:"mwt_hide_mouse", name:"Hide Window Under Cursor to Tray", shortcut:"Win+Right Click", context:"global"})
    if includeDynamic
        UA_ER_AppendActions(UA_actions)
    if includeDynamic
        UA_Chain_AppendActions(UA_actions)
    UA_actions.Push({key:"tree", name:"Show Folder Tree Structure", shortcut:"Alt+T", context:"explorer"})
    UA_actions.Push({key:"archive", name:"Archive Selection", shortcut:"Win+Shift+Z", context:"global"})
    UA_actions.Push({key:"extract_here", name:"Extract Archives Here", shortcut:"Win+Shift+E", context:"global"})
    UA_actions.Push({key:"extract_folder", name:"Extract to Separate Folders", shortcut:"Ctrl+Win+Shift+E", context:"global"})
    UA_actions.Push({key:"copy_file_info", name:"Copy File Information", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"folder_templates", name:"Folder Templates / Clone Structure", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"compare_folders", name:"Compare Folders", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"advanced_file_selection", name:"Advanced File Selection", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"file_properties", name:"Change File Properties", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"folder_sizes", name:"Analyze Folder Sizes", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"empty_folders", name:"Find Empty Folders", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"duplicate_files", name:"Find Duplicate Files", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"file_checksum", name:"Calculate / Verify Checksum", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"copy_file_content", name:"Copy File Content", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"split_file", name:"Split File", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"join_file", name:"Join File Parts", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"advanced_transfer", name:"Advanced File Transfer", shortcut:"", context:"global"})
    UA_actions.Push({key:"link_pick", name:"Pick Link Source", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"link_paste", name:"Paste as Link", shortcut:"", context:"global"})
    UA_actions.Push({key:"link_inspect", name:"Inspect Links", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"simplify_structure", name:"Simplify Structure / Ungroup Levels", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"smart_rename", name:"Smart Rename", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"rename_simplify", name:"Simplify Names", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"rename_translate", name:"Translate Names", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"rename_replace", name:"Find & Replace", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"rename_csv", name:"Rename from CSV", shortcut:"", context:"explorer"})
    UA_actions.Push({key:"rename_undo", name:"Undo Last Rename", shortcut:"", context:"global"})
    UA_actions.Push({key:"file_undo", name:"Undo Last File Operation", shortcut:"", context:"global"})
    UA_actions.Push({key:"file_undo_history", name:"File Operation History...", shortcut:"", context:"global"})
    UA_actions.Push({key:"clipboard_append", name:"Append Selected Text to Clipboard", shortcut:"Win+Alt+C", context:"global"})
    UA_actions.Push({key:"queue_copy", name:"Queue Selected as Copy", shortcut:"Ctrl+Alt+C", context:"explorer"})
    UA_actions.Push({key:"queue_cut", name:"Queue Selected as Cut", shortcut:"Ctrl+Alt+X", context:"explorer"})
    UA_actions.Push({key:"queue_paste", name:"Paste Queue Here", shortcut:"Ctrl+Alt+V", context:"explorer"})
    UA_actions.Push({key:"queue_clear", name:"Clear Queue", shortcut:"Ctrl+Alt+Esc", context:"explorer"})
    UA_actions.Push({key:"zoom_in_note", name:"Zoom In Note Text", shortcut:"Ctrl + / = / NumpadAdd", context:"notes"})
    UA_actions.Push({key:"zoom_out_note", name:"Zoom Out Note Text", shortcut:"Ctrl+- / NumpadSub", context:"notes"})
    UA_actions.Push({key:"triage_archive", name:"Triage: Archive", shortcut:"A", context:"triage"})
    UA_actions.Push({key:"triage_delete", name:"Triage: Delete", shortcut:"D", context:"triage"})
    UA_actions.Push({key:"triage_project", name:"Triage: Move to Project", shortcut:"P", context:"triage"})
    UA_actions.Push({key:"triage_rename_later", name:"Triage: Rename Later", shortcut:"R", context:"triage"})
    UA_actions.Push({key:"triage_skip", name:"Triage: Skip", shortcut:"S", context:"triage"})
    UA_actions.Push({key:"triage_open_folder", name:"Triage: Open Folder", shortcut:"O", context:"triage"})
    UA_actions.Push({key:"open_explorer", name:"Open File Explorer", shortcut:"", context:"global"})
    UA_actions.Push({key:"terminal", name:"Open Windows Terminal", shortcut:"", context:"global"})
    UA_actions.Push({key:"terminal_here", name:"Open Terminal in Active Folder", shortcut:"Win+Alt+T", context:"global"})
    UA_actions.Push({key:"action_palette", name:"Open Action Palette", shortcut:"Win+K", context:"global"})
    UA_actions.Push({key:"quick_access_popup", name:"Open Quick Access Popup", shortcut:"Ctrl+Middle Click / Taskbar Middle Click / Win+Alt+Space", context:"global"})
    UA_actions.Push({key:"pie_launcher", name:"Open Pie Launcher", shortcut:"Ctrl+Alt+Space / Win+WheelDown", context:"global"})
    UA_actions.Push({key:"open_shelf", name:"Open Shelf", shortcut:"Win+Alt+S", context:"global"})
    UA_actions.Push({key:"shelf_bubble", name:"Show Shelf Bubble", shortcut:"", context:"global"})
    UA_actions.Push({key:"shelf_add", name:"Shelf: Add Selected Files", shortcut:"Win+Alt+Shift+S", context:"explorer"})
    UA_actions.Push({key:"text_snippets", name:"Edit Text Snippets", shortcut:"", context:"global"})
    UA_actions.Push({key:"text_actions", name:"Text Actions: Open Menu", shortcut:"", context:"global"})
    UA_actions.Push({key:"text_cleanup", name:"Text Cleanup", shortcut:"", context:"global"})
    if includeDynamic
        UA_TC_AppendPresetActions(UA_actions)
    if includeDynamic
        UA_FT_AppendPresetActions(UA_actions)
    UA_actions.Push({key:"text_upper", name:"Text Actions: UPPERCASE Selection", shortcut:"", context:"global"})
    UA_actions.Push({key:"text_lower", name:"Text Actions: lowercase Selection", shortcut:"", context:"global"})
    UA_actions.Push({key:"text_title", name:"Text Actions: Title Case Selection", shortcut:"", context:"global"})
    UA_actions.Push({key:"text_sentence", name:"Text Actions: Sentence Case Selection", shortcut:"", context:"global"})
    UA_actions.Push({key:"text_whitespace", name:"Text Actions: Clean Whitespace", shortcut:"", context:"global"})
    UA_actions.Push({key:"text_markdown_inline", name:"Text Actions: Markdown Inline Code", shortcut:"", context:"global"})
    UA_actions.Push({key:"text_markdown_code", name:"Text Actions: Markdown Code Block", shortcut:"", context:"global"})
    UA_actions.Push({key:"text_markdown_list", name:"Text Actions: Markdown Bullet List", shortcut:"", context:"global"})
    UA_actions.Push({key:"text_saved_corrections", name:"Text Actions: Apply Saved Typo Corrections", shortcut:"", context:"global"})
    UA_actions.Push({key:"text_spellcheck", name:"Text Actions: Check Spelling (Windows)", shortcut:"", context:"global"})
    UA_actions.Push({key:"text_screen_spellcheck", name:"Text Actions: Check Screen Spelling (OCR)", shortcut:"", context:"global"})
    UA_actions.Push({key:"quick_lookup", name:"Quick Lookup: Dictionary / Web / ChatGPT / Gemini", shortcut:"", context:"global"})
    UA_actions.Push({key:"idle_mouse_toggle", name:"Toggle Idle Mouse Movement", shortcut:"Win+Alt+M", context:"global"})
    UA_actions.Push({key:"idle_mouse_options", name:"Idle Mouse Options", shortcut:"", context:"global"})
    UA_actions.Push({key:"input_lock", name:"Open Input Lock", shortcut:"Win+Alt+L", context:"global"})
    UA_actions.Push({key:"lock_keyboard", name:"Lock Keyboard", shortcut:"Ctrl+Alt+Shift+F9", context:"global"})
    UA_actions.Push({key:"lock_mouse", name:"Lock Mouse", shortcut:"Ctrl+Alt+Shift+F10", context:"global"})
    UA_actions.Push({key:"lock_both", name:"Lock Keyboard and Mouse", shortcut:"Ctrl+Alt+Shift+F11", context:"global"})
    UA_actions.Push({key:"input_unlock", name:"Unlock Keyboard and Mouse", shortcut:"Ctrl+Alt+F12", context:"global"})
    UA_actions.Push({key:"show_desktop", name:"Show Desktop", shortcut:"Win+D", context:"global"})
    UA_actions.Push({key:"running_programs", name:"Show Running Programs", shortcut:"Ctrl+Alt+Win+P", context:"global"})
    UA_actions.Push({key:"process_cleanup", name:"Process Cleanup: Review background apps", shortcut:"", context:"global"})
    UA_actions.Push({key:"suspend_active_app", name:"Program Manager: Suspend active app", shortcut:"", context:"global"})
    UA_actions.Push({key:"resume_managed_apps", name:"Program Manager: Resume all managed apps", shortcut:"", context:"global"})
    UA_actions.Push({key:"task_view", name:"Task View", shortcut:"Win+Tab", context:"global"})
    UA_actions.Push({key:"window_dock_toggle", name:"Window Dock: Pin / unpin active window", shortcut:"", context:"global"})
    UA_actions.Push({key:"window_dock_choose", name:"Window Dock: Select window to pin", shortcut:"", context:"global"})
    UA_actions.Push({key:"window_dock_clear", name:"Window Dock: Unpin all windows", shortcut:"", context:"global"})
    UA_actions.Push({key:"pip_toggle", name:"Picture in Picture: Toggle full screen", shortcut:"F / Middle mouse", context:"global"})
    UA_actions.Push({key:"window_last", name:"Last Used Window", shortcut:"Alt+Tab", context:"global"})
    UA_actions.Push({key:"window_next", name:"Task Switcher Forward", shortcut:"Alt+Tab", context:"global"})
    UA_actions.Push({key:"window_previous", name:"Task Switcher Reverse", shortcut:"Alt+Shift+Tab", context:"global"})
    UA_actions.Push({key:"window_next_monitor", name:"Move Active Window to Next Monitor", shortcut:"Win+Shift+Right", context:"global"})
    UA_actions.Push({key:"window_previous_monitor", name:"Move Active Window to Previous Monitor", shortcut:"Win+Shift+Left", context:"global"})
    UA_actions.Push({key:"shelf_show", name:"Show full Shelf", shortcut:"", context:"global"})
    UA_actions.Push({key:"modifier_recovery", name:"Release Stuck Modifier Keys", shortcut:"", context:"global"})
    UA_actions.Push({key:"monitor_off", name:"Turn Off Monitor", shortcut:"", context:"global"})
    UA_actions.Push({key:"paste_as_file_desktop", name:"Paste as File on Desktop", shortcut:"", context:"global"})
    if !includeDynamic
        return UA_actions
    shortcutLabels := UA_Settings_ShortcutLabels()
    for action in UA_actions
        action.shortcut := UA_Settings_ActionShortcut(action.key, action.shortcut, shortcutLabels)
    return UA_actions
}

UA_ExecuteAction(UA_key, UA_sourceHwnd := 0) => UA_Diag_Action(UA_key, UA_sourceHwnd)

; Action Chains need the actual handler result to honor stop-on-error while
; preserving the existing diagnostics wrapper and all action dispatch paths.
UA_ExecuteActionResult(UA_key, UA_sourceHwnd := 0) {
    global UA_MM_ActionModules
    module := UA_MM_ActionModules.Get(UA_key, "Actions")
    label := UA_Action_Label(UA_key)
    try return UA_ExecuteActionImpl(UA_key, UA_sourceHwnd)
    catch as err {
        UA_Diag_Record(module, label, err)
        return false
    }
}

UA_ExecuteActionImpl(UA_key, UA_sourceHwnd := 0) {
    if UA_TriageAI_IsAction(UA_key)
        return UA_TriageAI_Launch(UA_key, UA_sourceHwnd)
    if UA_TC_IsPresetAction(UA_key)
        return UA_TC_RunClipboardPreset(UA_key)
    if UA_FT_IsPresetAction(UA_key)
        return UA_FT_OpenPresetAction(UA_key)
    if !UA_MM_ActionEnabled(UA_key) {
        global UA_MM_ActionModules
        moduleName := UA_MM_ActionModules[UA_key]
        ToolTip(moduleName " is disabled. Enable it from Tray > Modules.")
        SetTimer(() => ToolTip(), -1800)
        return false
    }

    if UA_Chain_Has(UA_key)
        return UA_Chain_Run(UA_key)
    if UA_key = "action_chains_settings"
        return UA_Chain_ShowEditor()
    if UA_ER_Has(UA_key)
        return UA_ER_Run(UA_key)
    if UA_key = "external_run_settings"
        return UA_ER_Show()

    ; Preserve old saved Pie/QAP action IDs without showing duplicate choices.
    if (UA_key = "automation")
        return UA_Auto_Show(UA_sourceHwnd)
    else if (UA_key = "automation_record")
        return UA_Auto_RecordToggle()
    else if (UA_key = "automation_play")
        return UA_Auto_PlayLast()
    else if (UA_key = "automation_toolbar")
        return UA_Auto_OpenToolbar()
    else if (UA_key = "automation_pause")
        return UA_Auto_PauseToggle()
    else if (UA_key = "automation_stop")
        return UA_Auto_Stop()
    else if (UA_key = "new_note")
        UA_QuickCaptureInbox()
    else if (UA_key = "quick_capture")
        UA_QuickCaptureInbox()
    else if (UA_key = "scratchpad")
        return UA_QN_ShowScratchpad()
    else if (UA_key = "quick_capture_screenshot")
        UA_QuickCaptureInbox(true)
    else if (UA_key = "open_inbox")
        UA_OpenTodayInbox()
    else if (UA_key = "quickadd_capture")
        UA_QA_StartAction()
    else if (UA_key = "local_ai_settings")
        return UA_AI_ShowSettings()
    else if (UA_key = "local_ai_refresh_models")
        return UA_AI_RefreshDefaultModels()
    else if (UA_key = "github_quick_issue")
        UA_GH_Show()
    else if (UA_key = "github_issue_browser")
        UA_GHB_Show()
    else if (UA_key = "git_sync")
        return UA_GS_Show()
    else if (UA_key = "git_sync_current")
        return UA_GS_SyncCurrent(UA_sourceHwnd)
    else if (UA_key = "git_sync_all")
        return UA_GS_SyncAllFavorites()
    else if (UA_key = "git_sync_repo")
        return UA_GS_SyncRepository()
    else if (UA_key = "quickadd_native_picker")
        UA_QA_OpenNativePicker()
    else if (UA_key = "obsidian_open_vault")
        UA_QA_OpenVault()
    else if (UA_key = "obsidian_open_last")
        UA_QA_OpenLast()
    else if (UA_key = "quickadd_open_archive")
        UA_QA_OpenArchive()
    else if (UA_key = "triage_mode")
        UA_StartFileTriage()
    else if (UA_key = "calc")
        UA_LaunchCalculator()
    else if (UA_key = "advanced_calc")
        UA_ShowAdvancedCalculator()
    else if (UA_key = "close_class")
        UA_closeClass()
    else if (UA_key = "force_close_app" || UA_key = "resume_active_app" || UA_key = "restart_explorer" || UA_key = "resource_monitor")
        return UA_WM_RecoveryAction(UA_key, UA_sourceHwnd ? UA_sourceHwnd : WinExist("A"))
    else if (UA_key = "mwt_hide")
        MWT_HideActive()
    else if (UA_key = "mwt_unhide_last")
        MWT_UnMinimizeLast()
    else if (UA_key = "mwt_hide_mouse")
        MWT_HideUnderMouse()
    else if (UA_key = "tree")
        UA_ShowTreeStructure()
    else if (UA_key = "archive")
        return ArchiveSelectedFiles(UA_sourceHwnd)
    else if (UA_key = "extract_here")
        return ExtractArchives("Here", UA_sourceHwnd)
    else if (UA_key = "extract_folder")
        return ExtractArchives("Folder", UA_sourceHwnd)
    else if (UA_key = "copy_file_info")
        UA_FU_CopyInfo(UA_sourceHwnd)
    else if (UA_key = "folder_templates")
        UA_FU_Open("structure", UA_sourceHwnd)
    else if (UA_key = "compare_folders")
        UA_FU_Open("compare", UA_sourceHwnd)
    else if (UA_key = "advanced_file_selection")
        UA_FU_Open("select", UA_sourceHwnd)
    else if (UA_key = "file_properties")
        UA_FU_Properties(UA_sourceHwnd)
    else if (UA_key = "folder_sizes")
        UA_FU_Open("sizes", UA_sourceHwnd)
    else if (UA_key = "empty_folders")
        UA_FU_Open("empty", UA_sourceHwnd)
    else if (UA_key = "duplicate_files")
        UA_FU_Open("duplicates", UA_sourceHwnd)
    else if (UA_key = "file_checksum")
        UA_FU_Open("hash", UA_sourceHwnd)
    else if (UA_key = "copy_file_content")
        UA_FU_CopyContent(UA_sourceHwnd)
    else if (UA_key = "split_file")
        UA_FU_Open("split", UA_sourceHwnd)
    else if (UA_key = "join_file")
        UA_FU_Open("join", UA_sourceHwnd)
    else if (UA_key = "advanced_transfer")
        UA_FT_Open(UA_sourceHwnd)
    else if (UA_key = "link_pick")
        UA_FL_Pick(UA_sourceHwnd)
    else if (UA_key = "link_paste")
        UA_FL_Paste(UA_GetActiveFolderPath(UA_sourceHwnd))
    else if (UA_key = "link_inspect")
        UA_FL_Inspect(UA_sourceHwnd)
    else if (UA_key = "simplify_structure")
        UA_SimplifyStructure(UA_sourceHwnd)
    else if (UA_key = "smart_rename")
        UA_SR_Open("all", UA_sourceHwnd)
    else if (UA_key = "rename_clean")
        UA_SR_Open("clean", UA_sourceHwnd)
    else if (UA_key = "rename_simplify")
        UA_SR_Open("simplify", UA_sourceHwnd)
    else if (UA_key = "rename_translate")
        UA_SR_Open("translate", UA_sourceHwnd)
    else if (UA_key = "rename_replace")
        UA_SR_Open("replace", UA_sourceHwnd)
    else if (UA_key = "rename_csv")
        UA_SR_Open("csv", UA_sourceHwnd)
    else if (UA_key = "rename_undo")
        UA_SR_Undo()
    else if (UA_key = "file_undo")
        UA_FileUndo_UndoLast()
    else if (UA_key = "file_undo_history")
        UA_FileUndo_Show()
    else if (UA_key = "clipboard_append")
        UA_ClipboardAppendSelected()
    else if (UA_key = "queue_copy")
        UA_AddToQueue("copy")
    else if (UA_key = "queue_cut")
        UA_AddToQueue("cut")
    else if (UA_key = "queue_paste")
        UA_PasteQueue()
    else if (UA_key = "queue_clear")
        UA_ClearQueue()
    else if (UA_key = "zoom_in_note")
        UA_ZoomNote(1)
    else if (UA_key = "zoom_out_note")
        UA_ZoomNote(-1)
    else if (UA_key = "triage_archive")
        UA_TriageApplyAction("archive")
    else if (UA_key = "triage_delete")
        UA_TriageApplyAction("delete")
    else if (UA_key = "triage_project")
        UA_TriageApplyAction("project")
    else if (UA_key = "triage_rename_later")
        UA_TriageApplyAction("rename_later")
    else if (UA_key = "triage_skip")
        UA_TriageApplyAction("skip")
    else if (UA_key = "triage_open_folder")
        UA_TriageApplyAction("open_folder")
    else if (UA_key = "open_explorer")
        Run("explorer.exe")
    else if (UA_key = "terminal")
        Run("wt")
    else if (UA_key = "terminal_here")
        UA_OpenTerminalHere(UA_sourceHwnd)
    else if (UA_key = "action_palette")
        UA_ShowActionPalette()
    else if (UA_key = "quick_access_popup")
        UA_QAP_Show("action")
    else if (UA_key = "pie_launcher")
        UA_Pie_Show()
    else if (UA_key = "open_shelf")
        UA_Shelf_Toggle()
    else if (UA_key = "shelf_bubble")
        return UA_FP_ShowShelfBubble()
    else if (UA_key = "shelf_show")
        UA_Shelf_Show()
    else if (UA_key = "shelf_add")
        UA_Shelf_AddFromExplorer()
    else if (UA_key = "text_snippets")
        UA_TS_Show()
    else if (UA_key = "text_cleanup")
        return UA_TC_Open(UA_sourceHwnd)
    else if (UA_key = "text_actions")
        UA_TX_ShowMenu(UA_sourceHwnd)
    else if (UA_key = "text_upper")
        UA_TX_Run("upper", UA_sourceHwnd)
    else if (UA_key = "text_lower")
        UA_TX_Run("lower", UA_sourceHwnd)
    else if (UA_key = "text_title")
        UA_TX_Run("title", UA_sourceHwnd)
    else if (UA_key = "text_sentence")
        UA_TX_Run("sentence", UA_sourceHwnd)
    else if (UA_key = "text_whitespace")
        UA_TX_Run("whitespace", UA_sourceHwnd)
    else if (UA_key = "text_markdown_inline")
        UA_TX_Run("markdown_inline", UA_sourceHwnd)
    else if (UA_key = "text_markdown_code")
        UA_TX_Run("markdown_code", UA_sourceHwnd)
    else if (UA_key = "text_markdown_list")
        UA_TX_Run("markdown_list", UA_sourceHwnd)
    else if (UA_key = "text_saved_corrections")
        UA_TX_Run("saved_corrections", UA_sourceHwnd)
    else if (UA_key = "text_spellcheck")
        UA_SC_Show(UA_sourceHwnd)
    else if (UA_key = "text_screen_spellcheck")
        return UA_SS_Start()
    else if (UA_key = "quick_lookup")
        UA_QL_Show(UA_sourceHwnd)
    else if (UA_key = "idle_mouse_toggle")
        UA_Idle_Toggle()
    else if (UA_key = "idle_mouse_options")
        UA_Idle_Show()
    else if (UA_key = "input_lock")
        UA_IL_Show()
    else if (UA_key = "lock_keyboard")
        UA_IL_Start("keyboard")
    else if (UA_key = "lock_mouse")
        UA_IL_Start("mouse")
    else if (UA_key = "lock_both")
        UA_IL_Start("both")
    else if (UA_key = "input_unlock")
        UA_IL_Unlock()
    else if (UA_key = "show_desktop")
        Send("#d")
    else if (UA_key = "running_programs")
        UA_ShowRunningPrograms()
    else if (UA_key = "process_cleanup")
        return UA_Cleanup_Show()
    else if (UA_key = "suspend_active_app")
        return UA_Pause_Active(UA_sourceHwnd)
    else if (UA_key = "resume_managed_apps")
        return UA_Pause_ResumeAll()
    else if (UA_key = "task_view")
        Send("#{Tab}")
    else if (UA_key = "window_dock_toggle")
        return UA_WD_Toggle(UA_sourceHwnd)
    else if (UA_key = "window_dock_choose")
        return UA_WD_Choose()
    else if (UA_key = "window_dock_clear")
        return UA_WD_Clear()
    else if (UA_key = "pip_toggle")
        return UA_PiP_Toggle(UA_sourceHwnd, true)
    else if (UA_key = "window_last")
        UA_Window_LastUsed()
    else if (UA_key = "window_next")
        UA_Window_Tab(false)
    else if (UA_key = "window_previous")
        UA_Window_Tab(true)
    else if (UA_key = "window_next_monitor")
        UA_WM_MoveWindowNextMonitor()
    else if (UA_key = "window_previous_monitor")
        UA_WM_MoveWindowPreviousMonitor()
    else if (UA_key = "modifier_recovery")
        UA_WM_RepairModifiers()
    else if (UA_key = "monitor_off")
        UA_TurnOffMonitor()
    else if (UA_key = "paste_as_file_desktop")
        UA_Desktop_SaveClipboardAsFile()
    else
        throw ValueError("Unknown Unified Assist action key: " . UA_key)
}



UA_Context_Validate(rule, depth := 0) {
    if depth > 8 || !(rule is Map)
        throw ValueError("Rules must be objects nested no more than eight levels.")
    for key, value in rule {
        if key = "all" || key = "any" {
            if !(value is Array)
                throw ValueError(key " must contain an array of rules.")
            for child in value
                UA_Context_Validate(child, depth + 1)
        } else if key = "not"
            UA_Context_Validate(value, depth + 1)
        else if key = "selectionMin" || key = "selectionMax" {
            if !IsInteger(value) || value < 0
                throw ValueError(key " must be a nonnegative integer.")
        } else if InStr("|context|exe|class|title|folder|invocation|extensions|", "|" key "|") {
            for alternative in (value is Array ? value : [value])
                if Type(alternative) != "String"
                    throw ValueError(key " must be text or an array of text values.")
        } else
            throw ValueError("Unknown context field: " key)
    }
}

UA_Context_Reason(rule, context) {
    if !IsObject(rule) || UA_Context_Matches(rule, context)
        return ""
    for key, value in rule {
        if key = "all" {
            for child in value {
                reason := UA_Context_Reason(child, context)
                if reason != ""
                    return reason
            }
        } else if key = "any" {
            if !UA_Context_Matches(Map(key, value), context)
                return "No OR condition matched: " Json.stringify(value, 0)
        } else if key = "not" {
            if UA_Context_Matches(value, context)
                return "Excluded by NOT rule: " Json.stringify(value, 0)
        } else if !UA_Context_Matches(Map(key, value), context)
            return "Rule failed: " key " = " (IsObject(value) ? Json.stringify(value, 0) : String(value))
    }
    return "Context rule did not match."
}
