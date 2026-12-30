; Unified module settings and context-aware shortcut registry.
; Modules.ini holds both module states and shortcut overrides so Save is atomic.
global UA_Settings_Bindings := []
global UA_Settings_Ready := false
global UA_Settings_Gui := 0
global UA_Settings_ModuleList := 0
global UA_Settings_KeyList := 0
global UA_Settings_KeyRows := []
global UA_Settings_Search := 0
global UA_Settings_Input := 0
global UA_Settings_Status := 0
global UA_Settings_Selection := 0
global UA_Settings_Draft := Map()
global UA_Settings_ChordDraft := Map()
global UA_Settings_EditBindings := []
global UA_Settings_LoadedId := ""
global UA_Settings_LoadedFields := Map()
global UA_Settings_LiveSnapshot := ""
global UA_Settings_ActionEditorBusy := false
global UA_Settings_Refreshing := false
global UA_Settings_AdvancedGui := 0
global UA_Settings_ModuleNames := []

UA_Settings_Add(Id, Module, Label, defaultShortcut, Scope, Callback := 0, Prefix := "", Fixed := false, Intrinsic := false) {
    global UA_Settings_Bindings, UA_MM_ConfigFile
    ; AHK identifiers are case-insensitive. Keep the factory default in a
    ; distinct variable so a stored override cannot replace "Restore default".
    resolvedShortcut := (Fixed || Intrinsic) ? defaultShortcut : IniRead(UA_MM_ConfigFile, "Hotkeys", Id, defaultShortcut)
    ; Migrate previous factory palette shortcuts; preserve other overrides.
    if Id = "palette" && (StrLower(resolvedShortcut) = "#+k" || StrLower(resolvedShortcut) = "#s")
        resolvedShortcut := defaultShortcut
    ; Migrate the previous Running Programs default, including reordered modifiers.
    if Id = "running_apps" && (StrLower(resolvedShortcut) = "^!p" || StrLower(resolvedShortcut) = "!^p")
        resolvedShortcut := defaultShortcut
    ; Migrate only the previous capture defaults, preserving user overrides.
    if (Id = "capture" && StrLower(resolvedShortcut) = "#!i")
        || (Id = "capture_screen" && StrLower(resolvedShortcut) = "#!+i")
        resolvedShortcut := defaultShortcut
    b := Map("Id", Id, "Module", Module, "Label", Label, "Default", defaultShortcut,
        "Key", resolvedShortcut, "Scope", Scope, "Callback", Callback, "Prefix", Prefix,
        "Fixed", Fixed, "Intrinsic", Intrinsic, "Registered", "")
    b["Predicate"] := UA_Settings_Active.Bind(b)
    UA_Settings_Bindings.Push(b)
}

; Fixed means the module already owns the runtime handler. Intrinsic means
; the shortcut is reserved for normal controls and never user-editable.
UA_Settings_Locked(entry) => entry["Fixed"] || entry.Get("Intrinsic", false)

UA_Settings_Define() {
    global UA_Pie_Config, UA_QAP_Config, UA_MM_ConfigFile
    UA_Settings_Add("automation", "Automation", "Open Automation", "", "Global", (*) => UA_Auto_Show(), "$")
    UA_Settings_Add("automation_record", "Automation", "Start / stop recording", "", "Global", UA_Auto_RecordToggle, "$")
    UA_Settings_Add("automation_play", "Automation", "Replay last recording", "", "Global", UA_Auto_PlayLast, "$")
    UA_Settings_Add("automation_toolbar", "Automation", "Open recorder toolbar", "", "Global", UA_Auto_OpenToolbar, "$")
    UA_Settings_Add("automation_pause", "Automation", "Pause / resume recording", "", "Global", UA_Auto_PauseToggle, "$")
    UA_Settings_Add("automation_stop", "", "Emergency automation stop", "^!+F12", "Global", 0, "", true)
    UA_Settings_Add("calculator", "Advanced Calculator", "Open calculator", "Pause", "Global", (*) => UA_LaunchCalculator())
    UA_Settings_Add("advanced_calc", "Advanced Calculator", "Open multi-row calculator", "+Pause", "Global", (*) => UA_ShowAdvancedCalculator())
    UA_Settings_Add("shelf_toggle", "Shelf", "Show / hide Shelf", "#!s", "Global", (*) => UA_Shelf_Toggle())
    UA_Settings_Add("shelf_bubble", "Shelf", "Show Shelf Bubble", "", "Global", UA_FP_ShowShelfBubble)
    UA_Settings_Add("shelf_add", "Shelf", "Add selected files to Shelf", "#!+s", "Global", (*) => UA_Shelf_AddFromExplorer())
    UA_Settings_Add("window_dock_toggle", "Window Dock", "Pin / unpin active window", "", "Global", (*) => UA_WD_Toggle())
    UA_Settings_Add("window_dock_choose", "Window Dock", "Select window to pin", "", "Global", UA_WD_Choose)
    UA_Settings_Add("window_dock_clear", "Window Dock", "Unpin all windows", "", "Global", UA_WD_Clear)
    UA_Settings_Add("pip_toggle", "Picture in Picture", "Toggle PiP full screen", "f", "PiP", UA_PiP_ToggleFromHover, "$")
    UA_Settings_Add("pip_toggle_mouse", "Picture in Picture", "Toggle PiP full screen (mouse)", "MButton", "PiP", UA_PiP_ToggleFromHover, "$")
    UA_Settings_Add("close_class", "Window Management", "Close windows by class", "^+RButton", "Global", (*) => UA_closeClass())
    UA_Settings_Add("force_close_app", "Window Management", "Force close active app (instant)", "^#+!F4", "Global", UA_WM_RecoveryHotkey.Bind("force_close_app"), "$")
    UA_Settings_Add("resume_active_app", "Window Management", "Resume active app", "^#+!r", "Global", UA_WM_RecoveryHotkey.Bind("resume_active_app"), "$")
    UA_Settings_Add("restart_explorer", "Window Management", "Restart Explorer (instant)", "^#+!e", "Global", UA_WM_RecoveryHotkey.Bind("restart_explorer"), "$")
    UA_Settings_Add("switch_window", "Window Management", "Switch window", "XButton2", "Global", (*) => HK3_XButton2())
    UA_Settings_Add("task_view", "Window Management", "Open Task View", "XButton1", "Global", (*) => HK4_XButton1())
    UA_Settings_Add("illustrator_terminal", "Window Management", "Illustrator / terminal", "^XButton2", "Global", (*) => HK5_XButton2())
    UA_Settings_Add("tray_hide", "Minimize To Tray", "Hide active window", "^#h", "Global", (*) => MWT_HideActive())
    UA_Settings_Add("tray_restore", "Minimize To Tray", "Restore last hidden window", "^#u", "Global", (*) => MWT_UnMinimizeLast())
    UA_Settings_Add("tray_hide_mouse", "Minimize To Tray", "Hide window under mouse", "#+RButton", "Global", (*) => MWT_HideUnderMouse())
    UA_Settings_Add("running_apps", "Running Programs", "Show running programs", "^!#p", "Global", (*) => UA_ShowRunningPrograms(), "$")
    UA_Settings_Add("process_cleanup", "Process Cleanup", "Review background apps", "", "Global", UA_Cleanup_Show, "$")
    ; Both wheel scopes use the same cached window snapshot/activation engine.
    ; Exact (non-wildcard) modifiers keep Win+Shift distinct from Win+Shift+Alt.
    UA_Settings_Add("instant_apps_next", "Instant Switching", "Next application", "#+WheelDown", "Global", (*) => UA_IS_Wheel("apps", 1))
    UA_Settings_Add("instant_apps_previous", "Instant Switching", "Previous application", "#+WheelUp", "Global", (*) => UA_IS_Wheel("apps", -1))
    UA_Settings_Add("instant_windows_next", "Instant Switching", "Next current-app window", "#!+WheelDown", "Global", (*) => UA_IS_Wheel("current", 1))
    UA_Settings_Add("instant_windows_previous", "Instant Switching", "Previous current-app window", "#!+WheelUp", "Global", (*) => UA_IS_Wheel("current", -1))
    UA_Settings_Add("qap_taskbar", "Quick Access Popup", "Open popup over empty taskbar", "MButton", "Taskbar", (*) => UA_QAP_Show("mouse"))
    UA_Settings_Add("explorer_go", "Explorer Context Menu", "Invoke Go to...", "MButton", "Explorer", (*) => UA_ECM_MButton())
    UA_Settings_Add("view_details", "", "Explorer: Details view", "!1", "Explorer", (*) => Send("^+6"))
    UA_Settings_Add("view_thumbnails", "", "Explorer: Thumbnails view", "!2", "Explorer", (*) => Send("^+2"))
    UA_Settings_Add("view_large", "", "Explorer: Large icons", "!3", "Explorer", (*) => Send("^+1"))
    UA_Settings_Add("view_list", "", "Explorer: List view", "!4", "Explorer", (*) => Send("^+5"))
    UA_Settings_Add("view_group", "", "Explorer: Group by file type", "!g", "Explorer", (*) => UA_ToggleGroupByFileTypes())
    UA_Settings_Add("unpack_folder", "Folder Management", "Unpack folder contents", "#+u", "Files", (*) => UA_unpackFolder())
    UA_Settings_Add("copy_file_info", "Folder Management", "Copy File Information", "", "Files", (*) => UA_ExecuteAction("copy_file_info"))
    UA_Settings_Add("folder_templates", "Folder Management", "Folder Templates / Clone Structure", "", "Files", (*) => UA_ExecuteAction("folder_templates"))
    UA_Settings_Add("compare_folders", "Folder Management", "Compare Folders", "", "Files", (*) => UA_ExecuteAction("compare_folders"))
    UA_Settings_Add("advanced_file_selection", "Folder Management", "Advanced File Selection", "", "Files", (*) => UA_ExecuteAction("advanced_file_selection"))
    UA_Settings_Add("file_properties", "Folder Management", "Change File Properties", "", "Files", (*) => UA_ExecuteAction("file_properties"))
    UA_Settings_Add("folder_sizes", "Folder Management", "Analyze Folder Sizes", "", "Files", (*) => UA_ExecuteAction("folder_sizes"))
    UA_Settings_Add("empty_folders", "Folder Management", "Find Empty Folders", "", "Files", (*) => UA_ExecuteAction("empty_folders"))
    UA_Settings_Add("duplicate_files", "Folder Management", "Find Duplicate Files", "", "Files", (*) => UA_ExecuteAction("duplicate_files"))
    UA_Settings_Add("file_checksum", "Folder Management", "Calculate / Verify Checksum", "", "Files", (*) => UA_ExecuteAction("file_checksum"))
    UA_Settings_Add("copy_file_content", "Folder Management", "Copy File Content", "", "Files", (*) => UA_ExecuteAction("copy_file_content"))
    UA_Settings_Add("split_file", "Folder Management", "Split File", "", "Files", (*) => UA_ExecuteAction("split_file"))
    UA_Settings_Add("join_file", "Folder Management", "Join File Parts", "", "Files", (*) => UA_ExecuteAction("join_file"))
    UA_Settings_Add("advanced_transfer", "Folder Management", "Advanced File Transfer", "", "Global", (*) => UA_ExecuteAction("advanced_transfer"))
    UA_Settings_Add("link_pick", "Folder Management", "Pick Link Source", "", "Files", (*) => UA_ExecuteAction("link_pick"))
    UA_Settings_Add("link_paste", "Folder Management", "Paste as Link", "", "Global", (*) => UA_ExecuteAction("link_paste"))
    UA_Settings_Add("link_inspect", "Folder Management", "Inspect Links", "", "Files", (*) => UA_ExecuteAction("link_inspect"))
    UA_Settings_Add("simplify_structure", "Folder Management", "Simplify structure / ungroup levels", "", "Files", (*) => UA_SimplifyStructure())
    UA_Settings_Add("smart_rename", "Folder Management", "Smart Rename", "", "Files", (*) => UA_SR_Open("all"))
    UA_Settings_Add("rename_simplify", "Folder Management", "Simplify Names", "", "Files", (*) => UA_SR_Open("simplify"))
    UA_Settings_Add("rename_translate", "Folder Management", "Translate Names", "", "Files", (*) => UA_SR_Open("translate"))
    UA_Settings_Add("rename_replace", "Folder Management", "Find & Replace", "", "Files", (*) => UA_SR_Open("replace"))
    UA_Settings_Add("rename_csv", "Folder Management", "Rename from CSV", "", "Files", (*) => UA_SR_Open("csv"))
    UA_Settings_Add("rename_undo", "Folder Management", "Undo Last Rename", "", "Global", (*) => UA_SR_Undo())
    UA_Settings_Add("file_undo", "Folder Management", "Undo Last File Operation", "", "Global", (*) => UA_FileUndo_UndoLast())
    UA_Settings_Add("file_undo_history", "Folder Management", "File Operation History...", "", "Global", (*) => UA_FileUndo_Show())
    UA_Settings_Add("create_folder", "Folder Management", "Create folder and move selection", "#+g", "Files", (*) => UA_createAndMove())
    UA_Settings_Add("move_folder", "Folder Management", "Move selection to existing folder", "^#g", "Files", (*) => UA_moveToExistingFolder())
    UA_Settings_Add("folder_tree", "Tree View", "Show folder tree", "!t", "Files", (*) => UA_ShowTreeStructure())
    ; File selection (including the desktop) is a Files-context action. Keep the
    ; shortcut scoped rather than intercepting it globally in unrelated apps.
    UA_Settings_Add("archive", "Archive Files", "Archive selection", "#+z", "Files", (*) => ArchiveSelectedFiles())
    ; Everything has an application-scoped default scenario defined in
    ; ChordShortcuts.json (see UA_Chord_DefaultScenarios). The broader Files
    ; archive binding remains its fallback when that scenario is removed.
    UA_Settings_Add("extract_here", "Archive Files", "Extract archives here", "#+e", "Files", (*) => ExtractArchives("Here"))
    UA_Settings_Add("extract_folder", "Archive Files", "Extract to separate folders", "#^+e", "Files", (*) => ExtractArchives("Folder"))
    UA_ER_RegisterShortcuts()
    UA_Chain_RegisterShortcuts()
    UA_Settings_Add("action_chain_stop", "Action Chains", "Stop running action chain", "", "Global", UA_Chain_CancelAll, "$")
    UA_Settings_Add("action_chains_settings", "Action Chains", "Configure action chains", "", "Global", UA_Chain_ShowEditor, "$")
    ; Override Windows' Win+A Quick Settings; do not wildcard the modifiers.
    UA_Settings_Add("capture", "Quick Capture Inbox", "Open Quick Note (Simple Capture)", "#a", "Global", (*) => UA_QuickCaptureInbox(), "$")
    UA_Settings_Add("scratchpad", "Quick Capture Inbox", "Show Scratchpad", "", "Global", (*) => UA_QN_ShowScratchpad())
    UA_Settings_Add("capture_screen", "Quick Capture Inbox", "Advanced capture", "#+a", "Global", (*) => UA_QuickCaptureInbox(true), "$")
    UA_Settings_Add("github_quick_issue", "GitHub Quick Issue", "Create GitHub issue", "", "Global", (*) => UA_GH_Show(), "$")
    UA_Settings_Add("github_issue_browser", "GitHub Quick Issue", "Browse GitHub issues", "", "Global", (*) => UA_GHB_Show(), "$")
    UA_Settings_Add("git_sync", "Git Sync", "Open status", "", "Global", (*) => UA_GS_Show(), "$")
    UA_Settings_Add("git_sync_current", "Git Sync", "Sync current repository", "", "Global", (*) => UA_GS_SyncCurrent(), "$")
    UA_Settings_Add("git_sync_all", "Git Sync", "Sync all saved repositories", "", "Global", (*) => UA_GS_SyncAllFavorites(), "$")
    UA_Settings_Add("git_sync_repo", "Git Sync", "Sync repository...", "", "Global", (*) => UA_GS_SyncRepository(), "$")
    UA_Settings_Add("unified_settings", "", "Open Unified Assist Settings", "", "Global", (*) => UA_Settings_Show(), "$")
    UA_Settings_Add("monitor_off", "Window Management", "Turn off monitor", "", "Global", (*) => UA_TurnOffMonitor(), "$")
    UA_Settings_Add("quickadd_native", "Quick Capture Inbox", "Open Obsidian QuickAdd chooser", "#c", "Global", (*) => UA_QA_OpenNativePicker(), "$")
    UA_Settings_Add("inbox", "Quick Capture Inbox", "Open today's inbox", "#!o", "Global", (*) => UA_OpenTodayInbox())
    UA_Settings_Add("triage_start", "File Triage Mode", "Start file triage", "#!j", "Global", (*) => UA_StartFileTriage())
    UA_Settings_Add("idle_mouse_toggle", "Idle Mouse", "Toggle idle mouse movement", "#!m", "Global", UA_Idle_Toggle)
    UA_Settings_Add("input_lock", "Input Lock", "Open Input Lock", "#!l", "Global", UA_IL_Show)
    UA_Settings_Add("lock_keyboard", "Input Lock", "Lock keyboard", "^!+F9", "Global", UA_IL_Start.Bind("keyboard"))
    UA_Settings_Add("lock_mouse", "Input Lock", "Lock mouse", "^!+F10", "Global", UA_IL_Start.Bind("mouse"))
    UA_Settings_Add("lock_both", "Input Lock", "Lock keyboard and mouse", "^!+F11", "Global", UA_IL_Start.Bind("both"))
    UA_Settings_Add("terminal", "", "Open terminal here", "#!t", "Global", (*) => UA_ExecuteAction("terminal_here"))
    ; $ forces the keyboard hook and suppresses native Win+S (Windows Search).
    ; Do not use * (wildcard), which could intercept other Win+Shift/Alt+S shortcuts.
    UA_Settings_Add("palette", "Action Palette", "Open Action Palette", "#k", "Global", (*) => UA_ShowActionPalette(), "$")
    ; Intentionally unassigned by default. The user can bind both entry points
    ; through Settings > Shortcuts without introducing new global hotkeys.
    UA_Settings_Add("text_cleanup", "Text Cleanup", "Open Text Cleanup", "", "Global", (*) => UA_TC_Open(), "$")
    ; Factory clipboard presets have chord defaults only. Direct keys are blank.
    for presetName in ["Errors and Warnings", "Privacy Masking", "Smart Log Cleanup", "General Text", "Code Cleanup"] {
        presetActionKey := UA_TC_PresetActionKey(presetName)
        UA_Settings_Add(presetActionKey, "Text Cleanup", presetName " (clipboard)", "", "Global",
            UA_TC_RunClipboardPreset.Bind(presetActionKey), "$")
    }
    ; Keep previously assignable AI-ready bindings working on upgrade,
    ; but don't offer an obsolete preset on a fresh installation.
    legacyActionKey := UA_TC_PresetActionKey("AI-ready Logs")
    legacyChordPath := UA_GetConfigPath("ChordShortcuts.json")
    legacyBound := IniRead(UA_MM_ConfigFile, "Hotkeys", legacyActionKey, "") != ""
    if !legacyBound && FileExist(legacyChordPath) {
        try {
            legacyConfig := Json.parse(FileRead(legacyChordPath, "UTF-8"))
            legacyBound := legacyConfig.Get("chords", Map()).Has(legacyActionKey)
        }
    }
    if legacyBound
        UA_Settings_Add(legacyActionKey, "Text Cleanup", "AI-ready Logs (legacy clipboard)", "", "Global",
            UA_TC_RunClipboardPreset.Bind(legacyActionKey), "$")
    UA_Settings_Add("text_actions", "Text Actions", "Open Text Actions menu", "", "Global", (*) => UA_TX_ShowMenu(), "$")
    ; Direct actions share their existing dispatcher and module guard.
    ; All shortcuts are optional, so none captures keys until configured.
    UA_Settings_Add("text_upper", "Text Actions", "UPPERCASE selected text", "", "Global", (*) => UA_ExecuteAction("text_upper"), "$")
    UA_Settings_Add("text_lower", "Text Actions", "lowercase selected text", "", "Global", (*) => UA_ExecuteAction("text_lower"), "$")
    UA_Settings_Add("text_title", "Text Actions", "Title Case selected text", "", "Global", (*) => UA_ExecuteAction("text_title"), "$")
    UA_Settings_Add("text_sentence", "Text Actions", "Sentence case selected text", "", "Global", (*) => UA_ExecuteAction("text_sentence"), "$")
    UA_Settings_Add("text_whitespace", "Text Actions", "Clean selected text whitespace", "", "Global", (*) => UA_ExecuteAction("text_whitespace"), "$")
    UA_Settings_Add("text_markdown_inline", "Text Actions", "Wrap selection as Markdown inline code", "", "Global", (*) => UA_ExecuteAction("text_markdown_inline"), "$")
    UA_Settings_Add("text_markdown_code", "Text Actions", "Wrap selection as Markdown code block", "", "Global", (*) => UA_ExecuteAction("text_markdown_code"), "$")
    UA_Settings_Add("text_markdown_list", "Text Actions", "Turn selected lines into Markdown bullets", "", "Global", (*) => UA_ExecuteAction("text_markdown_list"), "$")
    UA_Settings_Add("text_saved_corrections", "Text Actions", "Apply saved typo corrections", "", "Global", (*) => UA_ExecuteAction("text_saved_corrections"), "$")
    UA_Settings_Add("text_spellcheck", "Text Actions", "Check spelling of selected text", "", "Global", (*) => UA_ExecuteAction("text_spellcheck"), "$")
    UA_Settings_Add("text_screen_spellcheck", "Text Actions", "Check spelling in screen region (OCR)", "", "Global", UA_SS_Start, "$")
    UA_Settings_Add("quick_lookup", "Quick Lookup", "Open Quick Lookup", "", "Global", (*) => UA_QL_Show(), "$")
    UA_Settings_Add("notes_hide", "Quick Capture Inbox", "Hide Quick Notes", "#!h", "Global", (*) => UA_HideQuickNotes())
    UA_Settings_Add("notes_show", "Quick Capture Inbox", "Show Quick Notes", "#!+h", "Global", (*) => UA_ShowQuickNotes())
    UA_Settings_Add("volume_up", "Wheel Volume", "Raise volume over tray", "WheelUp", "Tray", (*) => MouseWheelVolume("+8"), "~")
    UA_Settings_Add("volume_down", "Wheel Volume", "Lower volume over tray", "WheelDown", "Tray", (*) => MouseWheelVolume("-8"), "~")
    UA_Settings_Add("volume_mute", "Wheel Volume", "Toggle mute over sound icon", "MButton", "Tray sound", UA_Volume_ToggleMute, "$", false, true)
    UA_Settings_Add("note_word", "Quick Capture Inbox", "Delete previous word", "^Backspace", "Notes", (*) => Send("^+{Left}{Backspace}"), "", false, true)
    UA_Settings_Add("note_paragraph_up", "Quick Capture Inbox", "Select to previous paragraph", "^+Up", "Notes", UA_QN_ParagraphSelection.Bind(-1), "$", false, true)
    UA_Settings_Add("note_paragraph_down", "Quick Capture Inbox", "Select to next paragraph", "^+Down", "Notes", UA_QN_ParagraphSelection.Bind(1), "$", false, true)
    UA_Settings_Add("note_save", "Quick Capture Inbox", "Save Quick Note to Simple Capture and close", "^s", "Notes", (*) => UA_SaveActiveNote())
    UA_Settings_Add("note_quickadd", "Quick Capture Inbox", "Save Quick Note via QuickAdd", "^+s", "Notes", (*) => UA_QuickNote_ChooseQuickAdd())
    UA_Settings_Add("note_copy_close", "Quick Capture Inbox", "Copy text and close Quick Note", "^+x", "Notes", (*) => UA_QuickNote_CopyClose())
    UA_Settings_Add("note_zoom", "Quick Capture Inbox", "Zoom note in", "^=", "Notes", (*) => UA_ZoomNote(1), "", false, true)
    UA_Settings_Add("note_zoom_shift", "Quick Capture Inbox", "Zoom note in (alternate)", "^+=", "Notes", (*) => UA_ZoomNote(1), "", false, true)
    UA_Settings_Add("note_zoom_numpad", "Quick Capture Inbox", "Zoom note in (numpad)", "^NumpadAdd", "Notes", (*) => UA_ZoomNote(1), "", false, true)
    UA_Settings_Add("note_zoom_out", "Quick Capture Inbox", "Zoom note out", "^-", "Notes", (*) => UA_ZoomNote(-1), "", false, true)
    UA_Settings_Add("note_zoom_out_numpad", "Quick Capture Inbox", "Zoom note out (numpad)", "^NumpadSub", "Notes", (*) => UA_ZoomNote(-1), "", false, true)
    UA_Settings_Add("note_scroll_up", "Quick Capture Inbox", "Scroll note up", "WheelUp", "Notes mouse", (*) => UA_ScrollActiveNote(-3), "", false, true)
    UA_Settings_Add("note_scroll_down", "Quick Capture Inbox", "Scroll note down", "WheelDown", "Notes mouse", (*) => UA_ScrollActiveNote(3), "", false, true)
    UA_Settings_Add("note_escape", "Quick Capture Inbox", "Dismiss note", "Esc", "Notes", (*) => HK37_ESC(), "~", false, true)
    ; Explicit quick-add; suggestions never capture text unless invoked by the user.
    UA_Settings_Add("snippets_quick_add", "Text Snippets", "Save selected text as suggestion", "^!+s", "Global", (*) => UA_TS_QuickAdd(), "$")
    UA_Settings_Add("clipboard_append", "Clipboard Queue", "Append selected text to clipboard", "#!c", "Global", (*) => UA_ClipboardAppendSelected(), "$")
    UA_Settings_Add("queue_copy", "Clipboard Queue", "Queue selected files for copying", "^!c", "Files", (*) => UA_AddToQueue("copy"))
    UA_Settings_Add("queue_cut", "Clipboard Queue", "Queue selected files for moving", "^!x", "Files", (*) => UA_AddToQueue("cut"))
    UA_Settings_Add("queue_paste", "Clipboard Queue", "Paste queued files", "^!v", "Files", (*) => UA_PasteQueue())
    UA_Settings_Add("queue_clear", "Clipboard Queue", "Clear file queue", "^!Esc", "Files", (*) => UA_ClearQueue())
    UA_Settings_Add("pie_toggle", "Pie Launcher", "Show / hide pie menu", UA_Pie_Config["Hotkey"], "Global", (*) => UA_Pie_Toggle())
    UA_Settings_Add("pie_wheel", "Pie Launcher", "Show pie menu with wheel", UA_Pie_Config.Get("WinWheelHotkey", ""), "Global", (*) => UA_Pie_Show())
    qap := UA_QAP_Config.Get("settings", Map())
    UA_Settings_Add("qap_mouse", "Quick Access Popup", "Open popup (mouse)", qap.Get("mouseHotkey", "^MButton"), "Global", (*) => UA_QAP_Show("mouse"))
    UA_Settings_Add("qap_keyboard", "Quick Access Popup", "Open popup (keyboard)", qap.Get("keyboardHotkey", "#!Space"), "Global", (*) => UA_QAP_Show("keyboard"))
    UA_Settings_Add("qap_panel", "Quick Access Popup", "Show / hide context panel", "", "Global", (*) => UA_QAP_PanelToggle())
    ; Named menus participate in the existing shortcut registry. Their
    ; defaults are empty; assign independent hotkeys in UA Settings.
    for named in UA_QAP_Config.Get("menus", [])
        UA_Settings_Add("qap_named_" named["id"], "Quick Access Popup",
            "Open QAP: " named["label"], "", "Global",
            UA_QAP_ShowNamedMenu.Bind(named["id"]))
    ; These controls have intrinsic mouse/menu behavior. Show them in conflict
    ; checks without rebinding their existing module-local handlers.
    UA_Settings_Add("suspend", "", "Suspend / resume shortcuts", "ScrollLock", "Global", 0, "", true)
    UA_Settings_Add("input_unlock", "", "Emergency input unlock (also when suspended)", "^!F12", "Global", 0, "", true)
    UA_Settings_Add("scroll_drag", "Scroll Anywhere", "Drag to scroll", "RButton", "Scroll", 0, "", true, true)
    UA_Settings_Add("pie_close", "Pie Launcher", "Dismiss visible pie menu", "RButton", "Pie", 0, "", true, true)
    UA_Settings_Add("palette_enter", "Action Palette", "Run selected palette action", "Enter", "Palette", 0, "", true, true)
    UA_Settings_Add("palette_escape", "Action Palette", "Close palette", "Esc", "Palette", 0, "", true, true)
    for key, action in Map("a", "archive", "d", "delete", "p", "project", "r", "rename_later", "n", "rename", "s", "skip", "o", "open_folder")
        UA_Settings_Add("triage_" key, "File Triage Mode", "Triage: " StrReplace(action, "_", " "), key, "Triage", UA_TriageApplyAction.Bind(action))
    UA_Settings_Add("triage_Enter", "File Triage Mode", "Triage: Apply preview", "Enter", "Triage", UA_TriageApplyPending)
    UA_Settings_Add("triage_^z", "File Triage Mode", "Triage: Undo move/rename", "^z", "Triage", UA_TriageUndo)
    loop 6
        UA_Settings_Add("triage_destination_" A_Index, "File Triage Mode", "Triage: Preview destination " A_Index, String(A_Index), "Triage", UA_TriageDestination.Bind(A_Index))
    UA_Settings_Add("triage_suggest", "File Triage Mode", "Triage: Preview suggested destination", "f", "Triage", UA_TriageApplyAction.Bind("suggested"))
    UA_Settings_Add("triage_revisit", "File Triage Mode", "Triage: Revisit skipped items", "b", "Triage", UA_TriageRevisitSkipped)
    UA_Settings_Add("triage_previous", "File Triage Mode", "Triage: Previous unprocessed item", "Left", "Triage", UA_TriageWorkspace_Navigate.Bind(-1))
    UA_Settings_Add("triage_next", "File Triage Mode", "Triage: Next unprocessed item", "Right", "Triage", UA_TriageWorkspace_Navigate.Bind(1))
    UA_Settings_Add("triage_preview", "File Triage Mode", "Triage: Toggle preview panel", "Space", "Triage", UA_TriageWorkspace_TogglePreview)
    UA_Settings_Add("triage_find_destination", "File Triage Mode", "Triage: Find destination", "m", "Triage", UA_TriageWorkspace_Destinations)
    UA_Settings_Add("triage_rename_move", "File Triage Mode", "Triage: Rename and move", "+n", "Triage", UA_TriageWorkspace_RenameMove)
    for key, label in Map("^c", "Copy selection", "^x", "Cut selection", "^v", "Paste files or text", "^d", "Duplicate files to Cache", "^a", "Select all", "Delete", "Remove selection", "^f", "Focus search")
        UA_Settings_Add("shelf_control_" key, "Shelf", "Shelf: " label, key, "Shelf", 0, "", true, true)
    UA_Settings_Add("local_ai_settings", "Local AI", "Local AI settings", "", "Global", UA_AI_ShowSettings, "$")
    UA_Settings_Add("local_ai_refresh_models", "Local AI", "Refresh local models", "", "Global", UA_AI_RefreshDefaultModels, "$")
    UA_Settings_Add("triage_ai", "File Triage Mode", "AI organize folder", "", "Global", (*) => UA_TriageAI_Launch(), "$")
    UA_Settings_Add("text_snippets", "Text Snippets", "Edit text snippets", "", "Global", (*) => UA_ExecuteAction("text_snippets"), "$")
    UA_Settings_Add("resource_monitor", "Window Management", "Open resource monitor", "", "Global", (*) => UA_ExecuteAction("resource_monitor"), "$")
    UA_Settings_Add("idle_mouse_options", "Idle Mouse", "Idle mouse options", "", "Global", (*) => UA_ExecuteAction("idle_mouse_options"), "$")
    UA_Settings_Add("show_desktop", "Window Management", "Show desktop", "", "Global", (*) => UA_ExecuteAction("show_desktop"), "$")
    UA_Settings_Add("window_next_monitor", "Window Management", "Move window to next monitor", "", "Global", (*) => UA_ExecuteAction("window_next_monitor"), "$")
    UA_Settings_Add("window_previous_monitor", "Window Management", "Move window to previous monitor", "", "Global", (*) => UA_ExecuteAction("window_previous_monitor"), "$")
    UA_Settings_Add("obsidian_open_vault", "Quick Capture Inbox", "Open Obsidian vault", "", "Global", (*) => UA_ExecuteAction("obsidian_open_vault"), "$")
    UA_Settings_Add("obsidian_open_last", "Quick Capture Inbox", "Open last QuickAdd result", "", "Global", (*) => UA_ExecuteAction("obsidian_open_last"), "$")
    UA_Settings_Add("quickadd_open_archive", "Quick Capture Inbox", "Open QuickAdd archive", "", "Global", (*) => UA_ExecuteAction("quickadd_open_archive"), "$")
    UA_Settings_Add("open_explorer", "", "Open File Explorer", "", "Global", (*) => UA_ExecuteAction("open_explorer"), "$")
    UA_Settings_Add("terminal_open", "", "Open Windows Terminal", "", "Global", (*) => UA_ExecuteAction("terminal"), "$")
    UA_Settings_Add("paste_as_file_desktop", "", "Paste as file on desktop", "", "Global", (*) => UA_ExecuteAction("paste_as_file_desktop"), "$")
    ; Built-in AI triage presets have stable IDs. Custom presets can be
    ; selected through Add custom action without changing factory defaults.
    for aiPresetKey, aiPresetEntry in UA_TriageAI_BuiltinPresets()
        UA_Settings_Add(aiPresetKey, "File Triage Mode", "AI Triage: " aiPresetEntry["name"], "", "Global",
            UA_Settings_RunAIPreset.Bind(aiPresetKey), "$")
    UA_Chord_LoadRegistry()
}

UA_Settings_RunAIPreset(aiPresetKey, *) => UA_TriageAI_Launch(aiPresetKey)

UA_Settings_AppCanOverride(scope) => scope = "Global" || scope = "Explorer" || scope = "Files"

UA_Settings_Active(b, *) {
    global UA_Settings_Bindings
    if UA_Chord_Busy() || !UA_Settings_ScopeActive(b)
        return false
    ; HotIf evaluates variants in creation order. Explicitly yield a global or
    ; window-class binding to a matching application-specific variant,
    ; independent of order.
    if UA_Settings_AppCanOverride(b["Scope"]) && b.Get("RegisteredCanonical", "") != "" {
        for other in UA_Settings_Bindings {
            if UA_Chord_IsAppScope(other["Scope"])
                && other.Get("RegisteredCanonical", "") = b["RegisteredCanonical"]
                && UA_Settings_ScopeActive(other)
                return false
        }
    }
    ; Cursor-over-PiP bindings take precedence over other conditional scopes
    ; and app-specific captures while the pointer is over the PiP window.
    if b["Scope"] != "PiP" && b["Scope"] != "Global" && UA_Settings_PiPOwnsBinding(b)
        return false
    return true
}

UA_Settings_PiPOwnsBinding(b) {
    global UA_Settings_Bindings
    canonical := b.Get("RegisteredCanonical", "")
    if canonical = "" || !UA_ModuleEnabled("Picture in Picture")
        return false
    for pipBinding in UA_Settings_Bindings {
        if pipBinding["Scope"] != "PiP" || pipBinding.Get("RegisteredCanonical", "") != canonical
            continue
        if UA_Settings_ScopeActive(pipBinding)
            return true
    }
    return false
}

UA_Settings_ScopeActive(b) {
    global UA_Settings_Gui
    if IsObject(UA_Settings_Gui) && WinActive("ahk_id " UA_Settings_Gui.Hwnd)
        return false
    if b["Module"] != "" && !UA_ModuleEnabled(b["Module"])
        return false
    if !b.Get("Intrinsic", false) && UA_Chord_ExclusionActive(b["Id"])
        return false
    scope := b["Scope"]
    if scope = "Global"
        return true
    if scope = "PiP"
        return UA_PiP_ScopeActive()
    if UA_Chord_IsAppScope(scope) {
        try return StrLower(WinGetProcessName("A")) = SubStr(scope, 6)
        catch
            return false
    }
    ; Sound-icon middle-click takes precedence over taskbar/Explorer mouse shortcuts.
    if InStr("|Taskbar|Explorer|Files|", "|" scope "|")
        && b.Get("RegisteredCanonical", "") = UA_Settings_Canonical("MButton")
        && UA_ModuleEnabled("Wheel Volume") && UA_WheelOverSoundIcon()
        return false
    if scope = "Taskbar"
        return UA_QAP_IsTaskbarEmptyArea()
    if scope = "Tray"
        return UA_WheelOverTray()
    if scope = "Tray sound"
        return UA_WheelOverSoundIcon()
    if scope = "Notes" || scope = "Notes mouse"
        return WinActive("ahk_group NotesGroup") && (scope != "Notes mouse" || !UA_WheelOverTray())
    if scope = "Triage"
        return UA_TriageShortcutsActive()
    if scope = "Explorer" || scope = "Files"
        return !UA_QAP_IsTaskbarEmptyArea() && (WinActive("ahk_class CabinetWClass")
            || WinActive("ahk_class ExploreWClass") || WinActive("ahk_class #32770")
            || (scope = "Files" && (WinActive("ahk_class EVERYTHING_(1.5a)")
                || WinActive("ahk_class Progman") || WinActive("ahk_class WorkerW"))))
    return false
}

; Accept readable shortcuts as well as conventional AHK key syntax. Limit
; edits to a single key plus ordinary modifiers, so overlap is deterministic.
UA_Settings_Parse(value) {
    value := Trim(value)
    if value = ""
        return ""
    modifiers := "", key := value
    if RegExMatch(value, "^[\^!+#]") {
        while RegExMatch(key, "^[\^!+#]") {
            modifiers .= SubStr(key, 1, 1)
            key := SubStr(key, 2)
        }
    } else {
        parts := StrSplit(value, "+")
        key := Trim(parts.Pop())
        for part in parts {
            switch StrLower(Trim(part)) {
                case "ctrl", "control": modifiers .= "^"
                case "alt": modifiers .= "!"
                case "shift": modifiers .= "+"
                case "win", "windows": modifiers .= "#"
                default: throw ValueError("Unknown modifier: " part)
            }
        }
    }
    aliases := Map("middle mouse", "MButton", "right mouse", "RButton", "left mouse", "LButton",
        "mouse 4", "XButton1", "mouse 5", "XButton2", "wheel up", "WheelUp", "wheel down", "WheelDown",
        "escape", "Esc", "return", "Enter")
    if aliases.Has(StrLower(key))
        key := aliases[StrLower(key)]
    if key = "" || RegExMatch(key, "[\s&~*$<>+^!#]") || (!GetKeyVK(key) && !GetKeySC(key) && !RegExMatch(key, "i)^(LButton|RButton|MButton|XButton[12]|Wheel(Up|Down|Left|Right))$"))
        throw ValueError("Use one key or mouse button, for example Ctrl+Alt+P or Win+Middle mouse.")
    result := ""
    for modifierSymbol in ["^", "!", "+", "#"]
        if InStr(modifiers, modifierSymbol)
            result .= modifierSymbol
    return result key
}

UA_Settings_Pretty(key) {
    if key = ""
        return ""
    text := ""
    while RegExMatch(key, "^[\^!+#]") {
        text .= Map("^", "Ctrl+", "!", "Alt+", "+", "Shift+", "#", "Win+")[SubStr(key, 1, 1)]
        key := SubStr(key, 2)
    }
    names := Map("mbutton", "Middle mouse", "rbutton", "Right mouse", "lbutton", "Left mouse",
        "xbutton1", "Mouse 4", "xbutton2", "Mouse 5", "wheelup", "Wheel up", "wheeldown", "Wheel down")
    return text (names.Has(StrLower(key)) ? names[StrLower(key)] : (StrLen(key) = 1 ? StrUpper(key) : key))
}

; Palette action IDs and shortcut IDs sometimes differ. Only identities live
; here; key labels always come from the current settings/runtime registry.
UA_Settings_ShortcutLabels() {
    global UA_Settings_Bindings, UA_Settings_Ready
    labels := Map()
    for binding in UA_Settings_Bindings {
        key := UA_Settings_Ready && !binding["Fixed"] ? binding["Registered"] : binding["Key"]
        label := UA_Settings_Pretty(key)
        if label != "" && binding["Scope"] = "Taskbar"
            label .= " (taskbar)"
        else if label != "" && binding["Scope"] = "PiP"
            label .= " (PiP)"
        labels[binding["Id"]] := label
    }
    return labels
}

UA_Settings_ActionAliases() {
    static aliases := Map(
        "quick_capture", ["capture"], "quick_capture_screenshot", ["capture_screen"],
        "quickadd_native_picker", ["quickadd_native"],
        "open_inbox", ["inbox"], "triage_mode", ["triage_start"], "calc", ["calculator"],
        "mwt_hide", ["tray_hide"], "mwt_unhide_last", ["tray_restore"], "mwt_hide_mouse", ["tray_hide_mouse"],
        "tree", ["folder_tree"], "zoom_in_note", ["note_zoom", "note_zoom_shift", "note_zoom_numpad"],
        "zoom_out_note", ["note_zoom_out", "note_zoom_out_numpad"],
        "triage_archive", ["triage_a"], "triage_delete", ["triage_d"], "triage_project", ["triage_p"],
        "triage_rename_later", ["triage_r"], "triage_skip", ["triage_s"], "triage_open_folder", ["triage_o"],
        "terminal_here", ["terminal"], "terminal", ["terminal_open"], "action_palette", ["palette"],
        "quick_access_popup", ["qap_mouse", "qap_taskbar", "qap_keyboard", "qap_panel"],
        "pie_launcher", ["pie_toggle", "pie_wheel"], "open_shelf", ["shelf_toggle"], "running_programs", ["running_apps"],
        "pip_toggle", ["pip_toggle", "pip_toggle_mouse"])
    return aliases
}

UA_Settings_ActionShortcut(actionKey, fallback := "", labels := 0) {
    global UA_Settings_Ready
    aliases := UA_Settings_ActionAliases()
    if !IsObject(labels)
        labels := UA_Settings_ShortcutLabels()
    result := "", found := false, seen := Map()
    for id in aliases.Get(actionKey, [actionKey]) {
        if !labels.Has(id)
            continue
        found := true
        label := labels[id]
        if label = "" || seen.Has(StrLower(label))
            continue
        seen[StrLower(label)] := true
        result .= (result = "" ? "" : " / ") label
    }
    ; An explicitly cleared/unregistered binding stays blank. Startup calls
    ; before registry initialization, and native Windows actions, retain hints.
    return found || (UA_Settings_Ready && aliases.Has(actionKey)) ? result : fallback
}

UA_Settings_Canonical(key) {
    key := UA_Settings_Parse(key)
    modifiers := ""
    while RegExMatch(key, "^[\^!+#]") {
        modifiers .= SubStr(key, 1, 1)
        key := SubStr(key, 2)
    }
    if key = ""
        return ""
    vk := GetKeyVK(key)
    ; Numpad Enter shares a VK with Enter but has its own scan code.
    return modifiers ":" (vk ? "vk" vk (vk = 0x0D ? ":sc" GetKeySC(key) : "") : StrLower(key))
}

UA_Settings_Overlap(a, b) {
    if a = "Global" || b = "Global" || a = b
        return true
    ; PiP is a hover-local scope resolved with runtime precedence, so it can
    ; share keys with window, taskbar, tray and application contexts.
    if a = "PiP" || b = "PiP"
        return false
    if UA_Chord_IsAppScope(a) && UA_Chord_IsAppScope(b)
        return false
    if (a = "Tray sound" && InStr("|Taskbar|Explorer|Files|", "|" b "|"))
        || (b = "Tray sound" && InStr("|Taskbar|Explorer|Files|", "|" a "|"))
        return false
    if (a = "Taskbar" && (b = "Explorer" || b = "Files" || b = "Notes mouse"))
        || (b = "Taskbar" && (a = "Explorer" || a = "Files" || a = "Notes mouse"))
        || (a = "Tray" && b = "Notes mouse") || (b = "Tray" && a = "Notes mouse")
        return false
    windowScopes := Map("Explorer", "files", "Files", "files", "Notes", "notes", "Notes mouse", "notes", "Palette", "palette", "Triage", "triage", "Shelf", "shelf")
    if windowScopes.Has(a) && windowScopes.Has(b)
        return windowScopes[a] = windowScopes[b]
    return true ; Cursor-based and transient contexts can overlap windows.
}

UA_Settings_States() {
    global UA_MM_Modules
    states := Map()
    for name, module in UA_MM_Modules
        states[name] := module["Enabled"]
    return states
}

UA_Settings_FindConflicts(keys, states, bindings := 0, config := 0) {
    global UA_Settings_Bindings
    if !IsObject(bindings)
        bindings := UA_Settings_Bindings
    active := [], issues := []
    for b in bindings {
        key := b.Get("Intrinsic", false) ? b["Default"] : keys.Get(b["Id"], b["Key"])
        if key = "" || (b["Module"] != "" && !states.Get(b["Module"], true))
            continue
        canonical := UA_Settings_Canonical(key)
        for other in active {
            a := other["Binding"]
            ; Module-local controls already cooperate (e.g. right-click closes
            ; the pie before scrolling; Escape is passed through by notes).
            if a["Fixed"] && b["Fixed"]
                continue
            if canonical = other["Canonical"] && UA_Chord_ScopesOverlap(a["Scope"], a["Id"], b["Scope"], b["Id"], config) {
                if !UA_Settings_Locked(a) && !UA_Settings_Locked(b) && a["Id"] != "chord_leader" && b["Id"] != "chord_leader"
                    && ((UA_Chord_IsAppScope(a["Scope"]) && UA_Settings_AppCanOverride(b["Scope"]))
                        || (UA_Settings_AppCanOverride(a["Scope"]) && UA_Chord_IsAppScope(b["Scope"])))
                    continue
                issues.Push(Map("A", a, "B", b, "Text", UA_Settings_Pretty(key) ": " a["Label"] " conflicts with " b["Label"]))
            }
        }
        active.Push(Map("Binding", b, "Canonical", canonical))
    }
    return issues
}

UA_Settings_Register(b, key) {
    HotIf(b["Predicate"])
    try {
        if b["Registered"] != "" {
            Hotkey(b["Prefix"] b["Registered"], "Off")
            b["Registered"] := ""
            b["RegisteredCanonical"] := ""
        }
        if key != "" {
            canonical := UA_Settings_Canonical(key)
            Hotkey(b["Prefix"] key, UA_Diag_Hotkey.Bind(b), "On")
            b["Registered"] := key
            b["RegisteredCanonical"] := canonical
        }
    } finally HotIf()
}

; Stage all changed bindings before registering replacements, so swapping
; keys and clearing old shortcuts cannot leave stale runtime variants.
UA_Settings_ApplyRuntime(keys, bindings := 0, removed := 0) {
    global UA_Settings_Bindings
    if !IsObject(bindings)
        bindings := UA_Settings_Bindings
    changed := []
    if IsObject(removed) {
        for entry in removed
            if entry["Registered"] != ""
                changed.Push(Map("binding", entry, "before", entry["Registered"], "after", ""))
    }
    for binding in bindings {
        if UA_Settings_Locked(binding) || !keys.Has(binding["Id"])
            continue
        desired := keys[binding["Id"]]
        if binding["Registered"] != desired
            changed.Push(Map("binding", binding, "before", binding["Registered"], "after", desired))
    }
    try {
        for entry in changed
            UA_Settings_Register(entry["binding"], "")
        for entry in changed
            UA_Settings_Register(entry["binding"], entry["after"])
    } catch as err {
        UA_Settings_RestoreRuntime(changed)
        throw err
    }
    return changed
}

UA_Settings_RestoreRuntime(changed) {
    ; Best-effort rollback across all entries, recording individual failures.
    for entry in changed {
        try UA_Settings_Register(entry["binding"], "")
        catch as err
            UA_Diag_Record("Settings", "Clear shortcut during rollback: " entry["binding"]["Label"], err)
    }
    for entry in changed {
        try UA_Settings_Register(entry["binding"], entry["before"])
        catch as err
            UA_Diag_Record("Settings", "Restore shortcut: " entry["binding"]["Label"], err)
    }
}

UA_Settings_Init() {
    global UA_Settings_Bindings, UA_Settings_Ready
    UA_Settings_Define()
    keys := Map(), errors := [], blocked := Map()
    for b in UA_Settings_Bindings {
        try {
            b["Key"] := UA_Settings_Parse(b["Key"])
            if b["Id"] = "chord_leader"
                UA_Chord_ValidateLeader(b["Key"])
        } catch as err {
            UA_Diag_Record(b["Module"] = "" ? "Settings" : b["Module"], "Load shortcut: " b["Label"], err)
            errors.Push(b["Label"] ": " err.Message)
            b["Key"] := ""
        }
        keys[b["Id"]] := b["Key"]
    }
    for issue in UA_Settings_FindConflicts(keys, UA_Settings_States()) {
        UA_Diag_Record("Settings", "Check shortcuts", issue["Text"])
        errors.Push(issue["Text"])
        ; Reserve intrinsic controls; deactivate the conflicting editable key.
        if !issue["A"].Get("Intrinsic", false)
            blocked[issue["A"]["Id"]] := true
        if !issue["B"].Get("Intrinsic", false)
            blocked[issue["B"]["Id"]] := true
    }
    for b in UA_Settings_Bindings {
        if b["Fixed"] || blocked.Has(b["Id"])
            continue
        try UA_Settings_Register(b, b["Key"])
        catch as err {
            UA_Diag_Record(b["Module"] = "" ? "Settings" : b["Module"], "Register shortcut: " b["Label"], err)
            errors.Push(b["Label"] ": " err.Message)
        }
    }
    UA_Settings_Ready := true
    if errors.Length {
        MsgBox("Some shortcuts were left inactive. Open Unified Assist Settings to fix them.`n`n" UA_Settings_Join(errors), "Unified Assist shortcuts", 48)
        UA_Settings_Show()
    }
}

UA_Settings_Join(lines) {
    text := ""
    for line in lines
        text .= (text = "" ? "" : "`n") line
    return text
}

UA_Settings_QAPKeys(config) {
    global UA_MM_ConfigFile
    settings := config.Get("settings", Map()), keys := Map()
    for id, field in Map("qap_mouse", "mouseHotkey", "qap_keyboard", "keyboardHotkey")
        keys[id] := UA_Settings_Parse(IniRead(UA_MM_ConfigFile, "Hotkeys", id, settings.Get(field, id = "qap_mouse" ? "^MButton" : "#!Space")))
    return keys
}

UA_Settings_CheckQAP(config) {
    global UA_Settings_Ready
    if !UA_Settings_Ready
        return
    issues := UA_Settings_FindConflicts(UA_Settings_QAPKeys(config), UA_Settings_States())
    for issue in issues
        if InStr(issue["A"]["Id"], "qap_") = 1 || InStr(issue["B"]["Id"], "qap_") = 1
            throw ValueError(issue["Text"] ". Change shortcuts in Unified Assist Settings.")
}

UA_Settings_SyncQAP() {
    global UA_Settings_Ready, UA_Settings_Bindings, UA_QAP_Config
    if !UA_Settings_Ready
        return
    keys := UA_Settings_QAPKeys(UA_QAP_Config)
    UA_Settings_CheckQAP(UA_QAP_Config)
    changed := []
    try {
        for b in UA_Settings_Bindings {
            if !keys.Has(b["Id"]) || keys[b["Id"]] = b["Key"]
                continue
            changed.Push(b)
            UA_Settings_Register(b, keys[b["Id"]])
        }
    } catch as err {
        for b in changed
            UA_Settings_Register(b, b["Key"])
        throw err
    }
    for b in UA_Settings_Bindings {
        if keys.Has(b["Id"]) {
            b["Key"] := keys[b["Id"]]
            b["Default"] := UA_QAP_Config.Get("settings", Map()).Get(b["Id"] = "qap_mouse" ? "mouseHotkey" : "keyboardHotkey", b["Id"] = "qap_mouse" ? "^MButton" : "#!Space")
        }
    }
    UA_Settings_SyncNamedQAP()
}

UA_Settings_SyncNamedQAP() {
    global UA_Settings_Bindings, UA_Settings_Ready, UA_QAP_Config
    if !UA_Settings_Ready
        return
    wanted := Map()
    for named in UA_QAP_Config.Get("menus", [])
        wanted["qap_named_" named["id"]] := named
    index := UA_Settings_Bindings.Length
    while index >= 1 {
        entry := UA_Settings_Bindings[index]
        id := entry["Id"]
        if SubStr(id, 1, 10) = "qap_named_" && !wanted.Has(id) {
            try UA_Settings_Register(entry, "")
            UA_Settings_Bindings.RemoveAt(index)
        }
        index--
    }
    for id, named in wanted {
        existing := 0
        for entry in UA_Settings_Bindings
            if entry["Id"] = id {
                existing := entry
                break
            }
        if IsObject(existing) {
            existing["Label"] := "Open QAP: " named["label"]
            continue
        }
        UA_Settings_Add(id, "Quick Access Popup", "Open QAP: " named["label"],
            "", "Global", UA_QAP_ShowNamedMenu.Bind(named["id"]))
        added := UA_Settings_Bindings[UA_Settings_Bindings.Length]
        try {
            added["Key"] := UA_Settings_Parse(added["Key"])
            if added["Key"] != "" {
                ; Preserve the registry's conflict checker for restored binds.
                conflicts := UA_Settings_FindConflicts(Map(), UA_Settings_States())
                if conflicts.Length
                    throw ValueError("A named-menu shortcut conflicts with another action.")
                UA_Settings_Register(added, added["Key"])
            }
        } catch as err {
            added["Key"] := ""
            UA_Diag_Record("Quick Access Popup", "Register named menu shortcut", err)
        }
    }
}

UA_Settings_CanEnable(name) {
    global UA_Settings_Ready
    if !UA_Settings_Ready
        return true
    states := UA_Settings_States()
    states[name] := true
    for issue in UA_Settings_FindConflicts(Map(), states) {
        if issue["A"]["Module"] = name || issue["B"]["Module"] = name {
            MsgBox(issue["Text"] ".`n`nChange the shortcut in Unified Assist Settings before enabling this module.", "Shortcut conflict", 48)
            return false
        }
    }
    return true
}

UA_Settings_Show(*) {
    global UA_Settings_Gui, UA_Settings_ModuleList, UA_Settings_KeyList, UA_Settings_Input
    global UA_Settings_Status, UA_Settings_Draft, UA_Settings_Bindings, UA_Settings_ModuleNames, UA_Settings_Selection
    global UA_Settings_Search, UA_Settings_PSBypass, UA_Settings_ChordDraft, UA_Settings_EditBindings, UA_Chord_Config, UA_Settings_LoadedId
    global UA_Settings_ActionEditorBusy, UA_Settings_LiveSnapshot, UA_Chord_LoadError
    if IsObject(UA_Settings_Gui) {
        if !UA_Settings_ActionEditorBusy
            UA_Settings_Gui.Show()
        return
    }
    UA_Chord_Stop()
    UA_Settings_Draft := Map(), UA_Settings_ModuleNames := [], UA_Settings_Selection := 0
    UA_Settings_LoadedId := "", UA_Settings_ActionEditorBusy := false
    UA_Settings_ChordDraft := UA_Item_Clone(UA_Chord_Config)
    UA_Chord_PruneStale(UA_Settings_ChordDraft)
    UA_Settings_EditBindings := UA_Chord_BuildBindings(UA_Settings_ChordDraft)
    UA_Settings_LiveSnapshot := UA_Settings_RegistrySnapshot()
    for b in UA_Settings_EditBindings
        UA_Settings_Draft[b["Id"]] := b["Key"]
    g := UA_Settings_Gui := Gui(, "Unified Assist Settings")
    Theme.ApplyWindow(g)
    g.MarginX := 16, g.MarginY := 14
    g.OnEvent("Close", UA_Settings_Close)
    g.OnEvent("Escape", UA_Settings_Close)
    g.SetFont("s16 c" Theme.Get("TextPrimary"))
    g.Add("Text", "xm w820", "Unified Assist")
    g.SetFont("s10 c" Theme.Get("TextSecondary"))
    g.Add("Text", "xm y+6 w820", "Changes apply on Save. Module changes reload Unified Assist.")
    ; Tab3 is AHK v2's recommended tab control. Its child dialog owns
    ; page buttons, so shared button theming must subclass the actual parent.
    tabs := g.Add("Tab3", "xm y+14 w850 h448 vSettingsTabs Choose1 c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Background"), ["Modules", "Shortcuts", "Module options", "System integration"])
    tabs.UseTab(1)
    UA_Settings_ModuleList := g.Add("ListView", "x32 y132 w816 h320 Checked -Multi", ["Module", "After saving"])
    Theme.ApplyListView(UA_Settings_ModuleList.Hwnd)
    states := UA_Settings_States()
    for name in states
        UA_Settings_ModuleNames.Push(name)
    UA_MM_SortNames(UA_Settings_ModuleNames)
    for name in UA_Settings_ModuleNames
        UA_Settings_ModuleList.Add(states[name] ? "Check" : "", name, states[name] ? "Enabled" : "Disabled")
    UA_Settings_ModuleList.ModifyCol(1, 560), UA_Settings_ModuleList.ModifyCol(2, 210)
    UA_Settings_ModuleList.OnEvent("ItemCheck", UA_Settings_ModulesChanged)
    g.Add("Text", "x32 y+10 w810", "Check a module to enable it. Uncheck it to disable it after saving.")
    tabs.UseTab(2)
    g.Add("Text", "x32 y137 w88 h20", "Chord leader")
    g.Add("Text", "x124 y137 w230 h20 vSettingsLeaderSummary c" Theme.Get("TextPrimary"), "")
    g.Add("Button", "x364 y132 w106 h28", "Configure...").OnEvent("Click", UA_Settings_SelectLeader)
    g.Add("Text", "x476 y137 w176 c" Theme.Get("TextSecondary"), "Leader, then 1-3 keys.")
    g.Add("Button", "x660 y132 w188 h28 vSettingsSetupActions", "Setup actions...").OnEvent("Click", UA_Settings_ShowScenarios)
    g["SettingsSetupActions"].Enabled := UA_Chord_LoadError = ""
    g.Add("Edit", "x32 y174 w358 h28 vSettingsSearch c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
    UA_Settings_Search := g["SettingsSearch"]
    UA_Settings_Search.OnEvent("Change", UA_Settings_FilterChanged)
    DllCall("SendMessageW", "Ptr", UA_Settings_Search.Hwnd, "UInt", 0x1501, "Ptr", 1, "Str", "Search actions or shortcuts")
    g.Add("Button", "x398 y174 w66 h28", "Clear").OnEvent("Click", UA_Settings_ClearSearch)
    g.Add("DropDownList", "x474 y174 w176 vSettingsShortcutFilter Choose1", ["Recommended", "Built-in", "Custom", "Module-specific", "All actions"]).OnEvent("Change", UA_Settings_FilterChanged)
    g.Add("Button", "x660 y174 w188 h28 vSettingsAddCustom", "Add custom action...").OnEvent("Click", UA_Settings_AddCustom)
    g["SettingsAddCustom"].Enabled := UA_Chord_LoadError = ""
    UA_Settings_KeyList := g.Add("ListView", "x32 y212 w816 h214 -Multi", ["Action", "Direct", "Chord", "Context"])
    Theme.ApplyListView(UA_Settings_KeyList.Hwnd)
    UA_Settings_KeyList.OnEvent("ItemSelect", UA_Settings_Select)
    UA_Settings_KeyList.OnEvent("ItemFocus", UA_Settings_FocusRow)
    UA_Settings_KeyList.OnEvent("Click", UA_Settings_FocusRow)
    UA_Settings_KeyList.OnEvent("DoubleClick", UA_Settings_DoubleClick)
    g.Add("Text", "x32 y435 w816 h20 vSettingsSelectedLabel c" Theme.Get("TextSecondary"), "")
    g.Add("Text", "x32 y467 w48 h20", "Direct")
    UA_Settings_Input := g.Add("Edit", "x85 y462 w205 h28 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
    UA_Settings_Input.Enabled := false
    g.Add("Button", "x298 y462 w86 h28 vSettingsRecordShortcut", "Record...").OnEvent("Click", UA_Settings_RecordKey)
    g.Add("Text", "x402 y467 w48 h20", "Chord")
    g.Add("Edit", "x454 y462 w120 h28 vSettingsChordInput")
    g.Add("Button", "x582 y462 w86 h28 vSettingsRecordChord", "Record...").OnEvent("Click", UA_Settings_RecordChord)
    g.Add("Button", "x678 y462 w80 h28 vSettingsDefaultKey", "Default").OnEvent("Click", UA_Settings_DefaultKey)
    g.Add("Button", "x768 y462 w80 h28 vSettingsClearKey", "Clear").OnEvent("Click", UA_Settings_ClearKey)
    g.Add("Text", "x32 y501 w448 h20 c" Theme.Get("TextSecondary"), "Edits are staged automatically; Save applies them.")
    g.Add("Button", "x488 y496 w112 h28 vSettingsEditCustom", "Edit action").OnEvent("Click", UA_Settings_EditCustom)
    g.Add("Button", "x610 y496 w100 h28 vSettingsRemoveCustom", "Remove").OnEvent("Click", UA_Settings_RemoveCustom)
    g.Add("Button", "x720 y496 w128 h28 vSettingsAdvanced", "Advanced...").OnEvent("Click", UA_Settings_ShowAdvanced)
    tabs.UseTab(3)
    g.Add("Text", "x40 y145 w780", "Open the module editors for options beyond shortcuts.")
    g.Add("Button", "x40 y185 w260 h36", "Edit Hot Corners...").OnEvent("Click", (*) => UA_HC_ShowEditor())
    g.Add("Button", "x40 y239 w260 h36", "Edit Quick Access Popup...").OnEvent("Click", (*) => UA_QAP_ShowEditor())
    g.Add("Button", "x40 y293 w260 h36", "Open saved settings folder").OnEvent("Click", (*) => Run(A_MyDocuments "\UnifiedAssist"))
    g.Add("Button", "x330 y185 w260 h36", "Shelf options...").OnEvent("Click", (*) => UA_Shelf_Show())
    g.Add("Button", "x330 y239 w260 h36", "Edit text snippets...").OnEvent("Click", UA_TS_Show)
    g.Add("Button", "x330 y293 w260 h36", "Idle Mouse options...").OnEvent("Click", UA_Idle_Show)
    g.Add("Button", "x620 y185 w200 h36", "Input Lock...").OnEvent("Click", UA_IL_Show)
    g.Add("Button", "x620 y239 w200 h36", "Quick Capture settings...").OnEvent("Click", UA_QC_SettingsShow)
    g.Add("Button", "x620 y293 w200 h36", "External Run...").OnEvent("Click", UA_ER_Show)
    g.Add("Button", "x40 y347 w260 h36", "Scroll Anywhere options...").OnEvent("Click", UA_SA_Show)
    g.Add("Button", "x330 y347 w260 h36", "Picture in Picture options...").OnEvent("Click", UA_PiP_ShowOptions)
    g.Add("Text", "x40 y405 w780", "Changes made in module editors apply through those editors. Shortcut overrides in this window take priority over popup configuration defaults.")
    tabs.UseTab(4)
    g.SetFont("s11 c" Theme.Get("TextPrimary"))
    g.Add("Text", "x40 y140 w780", "PowerShell execution")
    g.SetFont("s9 c" Theme.Get("TextPrimary"))
    UA_Settings_PSBypass := g.Add("Checkbox", "x40 y171 w780 " (UA_PS_AllowBypass() ? "Checked" : ""),
        "Allow process-level bypass for trusted Unified Assist scripts")
    g.Add("Text", "x40 y199 w780 h48 c" Theme.Get("TextSecondary"),
        "Off by default. Applies only to approved bundled workers. Does not change Windows policy or override Group Policy. Save to apply.")
    g.Add("Button", "x40 y253 w245 h32", "Check PowerShell policy...").OnEvent("Click", UA_PS_Diagnostics)
    g.SetFont("s11 c" Theme.Get("TextPrimary"))
    g.Add("Text", "x40 y310 w780", "Explorer context menu")
    g.SetFont("s9 c" Theme.Get("TextPrimary"))
    g.Add("Text", "x40 y341 w780 h40 c" Theme.Get("TextSecondary"),
        "Install or refresh Unified Assist Explorer commands for this Windows user, or remove them. These actions apply immediately.")
    g.Add("Button", "x40 y391 w245 h34", "Install / refresh context menu").OnEvent("Click", UA_ECM_ShellInstall)
    g.Add("Button", "x297 y391 w245 h34", "Remove context menu").OnEvent("Click", (*) => UA_ECM_ShellRemove())
    g.Add("Button", "x554 y391 w245 h34", "Customize context menu...").OnEvent("Click", UA_ECM_Customize)
    tabs.UseTab()
    UA_Settings_Status := g.Add("Edit", "xm y558 w850 h46 ReadOnly -VScroll +Wrap -E0x200 c" Theme.Get("TextSecondary") " Background" Theme.Get("Input"))
    Theme.ApplyEditTheme(UA_Settings_Status.Hwnd)
    g.Add("Button", "xm y+12 w140 h32", "Check conflicts").OnEvent("Click", UA_Settings_SetKey)
    g.Add("Button", "x+10 w160 h32", "Restore shortcuts").OnEvent("Click", UA_Settings_RestoreKeys)
    g.Add("Button", "x+245 w150 h32", "Save").OnEvent("Click", UA_Settings_Save)
    g.Add("Button", "x+10 w125 h32", "Cancel").OnEvent("Click", UA_Settings_Close)
    UA_Settings_CheckDraft()
    g.Show("w882 h666")
    ; Apply native control theming after the window is visible so tab-page
    ; ListViews receive their initial paint instead of waiting for mouse hover.
    Theme.ApplyControls(g)
    Theme.ApplyTabControl(tabs.Hwnd)
    ; Populate once the editor exists; resolve an initial editable selection.
    UA_Settings_RefreshList()
    DllCall("RedrawWindow", "Ptr", g.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
}

UA_Settings_Close(*) {
    global UA_Settings_Gui, UA_Settings_ModuleList, UA_Settings_KeyList, UA_Settings_KeyRows
    global UA_Settings_Search, UA_Settings_Input, UA_Settings_Status, UA_Settings_Selection, UA_Settings_PSBypass
    global UA_Settings_EditBindings, UA_Settings_ChordDraft, UA_Settings_LoadedId, UA_Settings_ActionEditorBusy, UA_Settings_LoadedFields
    if UA_Settings_ActionEditorBusy
        return
    ; Invalidate child-control references before destroying their HWNDs. IsObject()
    ; alone is insufficient because a GuiCtrl object survives its native control.
    settingsWindowToClose := UA_Settings_Gui
    if IsObject(settingsWindowToClose)
        UA_KeyRecorder_CancelOwner(settingsWindowToClose.Hwnd)
    UA_Settings_Gui := 0
    UA_Settings_ModuleList := 0
    UA_Settings_KeyList := 0
    UA_Settings_KeyRows := []
    UA_Settings_Search := 0
    UA_Settings_Input := 0
    UA_Settings_Status := 0
    UA_Settings_PSBypass := 0
    UA_Settings_Selection := 0
    UA_Settings_EditBindings := [], UA_Settings_ChordDraft := Map(), UA_Settings_LoadedId := "", UA_Settings_LoadedFields := Map()
    if IsObject(settingsWindowToClose)
        try settingsWindowToClose.Destroy()
}

UA_Settings_RefreshList() {
    global UA_Settings_Gui, UA_Settings_KeyList, UA_Settings_KeyRows, UA_Settings_EditBindings, UA_Settings_Draft
    global UA_Settings_Search, UA_Settings_Selection, UA_Settings_ChordDraft, UA_Settings_Refreshing
    if UA_Settings_Refreshing || !IsObject(UA_Settings_Gui) || !IsObject(UA_Settings_KeyList)
        return
    UA_Settings_Refreshing := true
    try UA_Settings_RefreshListImpl()
    finally UA_Settings_Refreshing := false
}

; Module-local navigation and intrinsic controls are deliberately hidden
; in Recommended, but remain searchable and editable where allowed in All.
UA_Settings_IsModuleLocal(entry) {
    return entry["Fixed"] || InStr("|Notes|Notes mouse|Triage|Shelf|Palette|Pie|Scroll|PiP|", "|" entry["Scope"] "|") != 0
}

UA_Settings_FilterMatches(entry, filterMode) {
    if entry.Get("Intrinsic", false)
        return false
    isCustom := entry.Get("Custom", false)
    if filterMode = 1
        return !UA_Settings_IsModuleLocal(entry)
    if filterMode = 2
        return !isCustom
    if filterMode = 3
        return isCustom
    if filterMode = 4
        return UA_Settings_IsModuleLocal(entry)
    return true
}

UA_Settings_SelectLeader(*) {
    global UA_Settings_Gui, UA_Settings_Search, UA_Settings_EditBindings, UA_Settings_Selection
    if !UA_Settings_StageSelected(false)
        return
    UA_Settings_Gui["SettingsShortcutFilter"].Choose(1)
    UA_Settings_Search.Value := "Chord leader"
    for index, entry in UA_Settings_EditBindings
        if entry["Id"] = "chord_leader" {
            UA_Settings_Selection := index
            break
        }
    UA_Settings_RefreshList()
    UA_Settings_InputFocus()
}

UA_Settings_InputFocus() {
    global UA_Settings_Input
    if IsObject(UA_Settings_Input) && UA_Settings_Input.Enabled
        UA_Settings_Input.Focus()
}

UA_Settings_RefreshListImpl() {
    global UA_Settings_Gui, UA_Settings_KeyList, UA_Settings_KeyRows, UA_Settings_EditBindings, UA_Settings_Draft
    global UA_Settings_Search, UA_Settings_Selection, UA_Settings_ChordDraft
    query := StrLower(Trim(UA_Settings_Search.Value))
    filterMode := UA_Settings_Gui["SettingsShortcutFilter"].Value
    leaderKey := UA_Settings_Pretty(UA_Settings_Draft.Get("chord_leader", ""))
    UA_Settings_Gui["SettingsLeaderSummary"].Text := leaderKey = "" ? "Not configured" : leaderKey
    UA_Settings_KeyList.Delete()
    UA_Settings_KeyRows := []
    selectedRow := 0
    ; Keep the leader at the top without changing registry order/IDs.
    orderedIndices := []
    for index, entry in UA_Settings_EditBindings
        if entry["Id"] = "chord_leader"
            orderedIndices.Push(index)
    for index, entry in UA_Settings_EditBindings
        if entry["Id"] != "chord_leader"
            orderedIndices.Push(index)
    for index in orderedIndices {
        entry := UA_Settings_EditBindings[index]
        isCustom := entry.Get("Custom", false)
        if !UA_Settings_FilterMatches(entry, filterMode)
            continue
        id := entry["Id"]
        moduleName := isCustom ? "Custom" : (entry["Module"] = "" ? "General" : entry["Module"])
        shortcut := UA_Settings_Pretty(UA_Settings_Draft.Get(id, entry["Key"]))
        if UA_Settings_Locked(entry)
            shortcut .= " (built-in)"
        chord := UA_Settings_ChordDraft["chords"].Get(id, "")
        excludedApps := UA_Chord_Exclusions(id, UA_Settings_ChordDraft)
        scopeLabel := entry["Scope"] (excludedApps = "" ? "" : " except " StrReplace(excludedApps, ";", ", "))
        searchable := StrLower(entry["Label"] " " moduleName " " shortcut " " chord " " scopeLabel)
        if query != "" && !InStr(searchable, query)
            continue
        UA_Settings_KeyRows.Push(index)
        row := UA_Settings_KeyList.Add("", entry["Label"], shortcut, chord, scopeLabel)
        if index = UA_Settings_Selection
            selectedRow := row
    }
    for col, width in [340, 165, 85, 185]
        UA_Settings_KeyList.ModifyCol(col, width)
    if !selectedRow && UA_Settings_KeyRows.Length {
        for row, bindingIndex in UA_Settings_KeyRows {
            if !UA_Settings_Locked(UA_Settings_EditBindings[bindingIndex]) {
                selectedRow := row
                break
            }
        }
        if !selectedRow
            selectedRow := 1
    }
    if selectedRow {
        UA_Settings_Selection := UA_Settings_KeyRows[selectedRow]
        UA_Settings_KeyList.Modify(selectedRow, "Select Focus Vis")
    } else
        UA_Settings_Selection := 0
    UA_Settings_LoadFields()
}

UA_Settings_LoadFields() {
    global UA_Settings_Gui, UA_Settings_Input, UA_Settings_Selection, UA_Settings_EditBindings, UA_Settings_Draft
    global UA_Settings_ChordDraft, UA_Settings_LoadedId, UA_Chord_LoadError
    if !IsObject(UA_Settings_Gui)
        return
    entry := UA_Settings_Selection ? UA_Settings_EditBindings[UA_Settings_Selection] : 0
    id := IsObject(entry) ? entry["Id"] : ""
    UA_Settings_LoadedId := id
    editable := IsObject(entry) && !UA_Settings_Locked(entry)
    chordEligible := editable && UA_Chord_LoadError = "" && UA_Chord_Eligible(entry)
    custom := editable && UA_Chord_LoadError = "" && entry.Get("Custom", false)
    UA_Settings_Input.Value := id = "" ? "" : UA_Settings_Pretty(UA_Settings_Draft.Get(id, entry["Key"]))
    UA_Settings_Input.Enabled := editable
    UA_Settings_Gui["SettingsRecordShortcut"].Enabled := editable
    UA_Settings_Gui["SettingsChordInput"].Value := id = "" ? "" : UA_Settings_ChordDraft["chords"].Get(id, "")
    UA_Settings_Gui["SettingsChordInput"].Enabled := chordEligible
    UA_Settings_Gui["SettingsRecordChord"].Enabled := chordEligible
    UA_Settings_Gui["SettingsSelectedLabel"].Text := id = "" ? "No matching actions" : entry["Label"] (entry["Module"] != "" ? "  |  " entry["Module"] : "")
    for controlName in ["SettingsEditCustom", "SettingsRemoveCustom"] {
        UA_Settings_Gui[controlName].Visible := custom
        UA_Settings_Gui[controlName].Enabled := custom
    }
    UA_Settings_Gui["SettingsAdvanced"].Enabled := editable && UA_Chord_LoadError = ""
    UA_Settings_Gui["SettingsDefaultKey"].Enabled := editable
    UA_Settings_Gui["SettingsClearKey"].Enabled := editable
    UA_Settings_RememberFields()
}

UA_Settings_RememberFields() {
    global UA_Settings_Gui, UA_Settings_Input, UA_Settings_LoadedFields
    UA_Settings_LoadedFields := Map("direct", UA_Settings_Input.Value,
        "chord", UA_Settings_Gui["SettingsChordInput"].Value)
}

UA_Settings_RowDirty() {
    global UA_Settings_Gui, UA_Settings_Input, UA_Settings_LoadedId, UA_Settings_LoadedFields, UA_Settings_Selection, UA_Settings_EditBindings
    if !IsObject(UA_Settings_Gui) || !UA_Settings_Selection || UA_Settings_EditBindings[UA_Settings_Selection]["Id"] != UA_Settings_LoadedId
        || UA_Settings_Locked(UA_Settings_EditBindings[UA_Settings_Selection]) || !UA_Settings_LoadedFields.Has("direct")
        return false
    return UA_Settings_Input.Value != UA_Settings_LoadedFields["direct"]
        || UA_Settings_Gui["SettingsChordInput"].Value != UA_Settings_LoadedFields["chord"]

}

UA_Settings_FilterChanged(*) {
    global UA_Settings_Refreshing, UA_Settings_Gui
    if UA_Settings_Refreshing || !IsObject(UA_Settings_Gui)
        return
    if UA_Settings_RowDirty() {
        if !UA_Settings_StageSelected(false)
            return
        UA_Settings_CheckDraft()
    }
    UA_Settings_RefreshList()
}

UA_Settings_ClearSearch(*) {
    global UA_Settings_Search
    UA_Settings_Search.Value := ""
    UA_Settings_FilterChanged()
    UA_Settings_Search.Focus()
}

UA_Settings_FocusRow(ctrl, row, *) {
    if row
        UA_Settings_Select(ctrl, row, true)
}

UA_Settings_Select(ctrl, row, selected) {
    global UA_Settings_Selection, UA_Settings_Input, UA_Settings_KeyRows, UA_Settings_Refreshing, UA_Settings_EditBindings
    if UA_Settings_Refreshing || !selected || !IsObject(UA_Settings_Input) || row < 1 || row > UA_Settings_KeyRows.Length
        return
    nextIndex := UA_Settings_KeyRows[row]
    if nextIndex = UA_Settings_Selection
        return
    if UA_Settings_RowDirty() {
        nextId := UA_Settings_EditBindings[nextIndex]["Id"]
        if !UA_Settings_StageSelected(false) {
            UA_Settings_Refreshing := true
            try {
                ctrl.Modify(row, "-Select")
                for previousRow, bindingIndex in UA_Settings_KeyRows
                    if bindingIndex = UA_Settings_Selection {
                        ctrl.Modify(previousRow, "Select Focus Vis")
                        break
                    }
            } finally UA_Settings_Refreshing := false
            return
        }
        for index, entry in UA_Settings_EditBindings
            if entry["Id"] = nextId {
                UA_Settings_Selection := index
                break
            }
        UA_Settings_RefreshList()
        UA_Settings_CheckDraft()
        return
    }
    UA_Settings_Selection := nextIndex
    UA_Settings_LoadFields()
}

UA_Settings_DoubleClick(ctrl, row, *) {
    global UA_Settings_Input
    if row
        UA_Settings_Select(ctrl, row, true)
    if IsObject(UA_Settings_Input) && UA_Settings_Input.Enabled
        UA_Settings_Input.Focus()
}

UA_Settings_RecordKey(*) {
    global UA_Settings_Gui, UA_Settings_Selection, UA_Settings_EditBindings, UA_Settings_Input
    if !IsObject(UA_Settings_Gui) || !UA_Settings_Selection || !IsObject(UA_Settings_Input)
        return
    entry := UA_Settings_EditBindings[UA_Settings_Selection]
    if UA_Settings_Locked(entry)
        return
    mode := entry["Id"] = "chord_leader" ? "leader" : "direct"
    UA_KeyRecorder_Show(UA_Settings_Gui, mode, UA_Settings_Input.Value, UA_Settings_AcceptRecording.Bind(entry["Id"], "direct"))
}

UA_Settings_RecordChord(*) {
    global UA_Settings_Gui, UA_Settings_Selection, UA_Settings_EditBindings, UA_Chord_LoadError
    if UA_Chord_LoadError != "" || !IsObject(UA_Settings_Gui) || !UA_Settings_Selection
        return
    entry := UA_Settings_EditBindings[UA_Settings_Selection]
    if !UA_Chord_Eligible(entry)
        return
    UA_KeyRecorder_Show(UA_Settings_Gui, "chord", UA_Settings_Gui["SettingsChordInput"].Value,
        UA_Settings_AcceptRecording.Bind(entry["Id"], "chord"))
}

UA_Settings_AcceptRecording(id, kind, recordedValue) {
    global UA_Settings_Gui, UA_Settings_Selection, UA_Settings_EditBindings, UA_Settings_Input
    if !IsObject(UA_Settings_Gui) || !UA_Settings_Selection || UA_Settings_EditBindings[UA_Settings_Selection]["Id"] != id
        return
    if kind = "direct"
        UA_Settings_Input.Value := recordedValue
    else
        UA_Settings_Gui["SettingsChordInput"].Value := recordedValue
    UA_Settings_SetKey()
}

UA_Settings_SetKey(*) {
    if !UA_Settings_StageSelected()
        return false
    UA_Settings_CheckDraft()
    return true
}

UA_Settings_StageSelected(refreshAfter := true) {
    global UA_Settings_Selection, UA_Settings_EditBindings, UA_Settings_Input, UA_Settings_Draft, UA_Settings_Status
    global UA_Settings_Gui, UA_Settings_ChordDraft, UA_Settings_LoadedId
    if !UA_Settings_Selection
        return true
    entry := UA_Settings_EditBindings[UA_Settings_Selection]
    if UA_Settings_Locked(entry)
        return true
    id := entry["Id"]
    sequence := UA_Settings_ChordDraft["chords"].Get(id, "")
    try {
        key := UA_Settings_Parse(UA_Settings_Input.Value)
        if id = "chord_leader"
            UA_Chord_ValidateLeader(key)
        if UA_Settings_LoadedId = id && UA_Settings_Gui["SettingsChordInput"].Enabled
            sequence := UA_Chord_Parse(UA_Settings_Gui["SettingsChordInput"].Value)
    } catch as err {
        UA_Settings_Status.Value := err.Message
        return false
    }
    UA_Settings_Draft[id] := key
    if sequence != ""
        UA_Settings_ChordDraft["chords"][id] := sequence
    else if UA_Settings_ChordDraft["chords"].Has(id)
        UA_Settings_ChordDraft["chords"].Delete(id)
    UA_Settings_RememberFields()
    if refreshAfter
        UA_Settings_RefreshList()
    return true
}

UA_Settings_DefaultKey(*) {
    global UA_Settings_Selection, UA_Settings_EditBindings, UA_Settings_Input, UA_Settings_Gui, UA_Settings_LoadedId
    global UA_Settings_ChordDraft, UA_Chord_LoadError
    if !UA_Settings_Selection || UA_Settings_Locked(UA_Settings_EditBindings[UA_Settings_Selection])
        return
    entry := UA_Settings_EditBindings[UA_Settings_Selection]
    id := entry["Id"]
    UA_Settings_Input.Value := UA_Settings_Pretty(entry["Default"])
    sequence := UA_Chord_LoadError = "" ? UA_Chord_DefaultConfig()["chords"].Get(id, "") : ""
    if UA_Settings_LoadedId = id
        UA_Settings_Gui["SettingsChordInput"].Value := sequence
    else if sequence != ""
        UA_Settings_ChordDraft["chords"][id] := sequence
    else if UA_Settings_ChordDraft["chords"].Has(id)
        UA_Settings_ChordDraft["chords"].Delete(id)
    UA_Settings_SetKey()
}

UA_Settings_ClearKey(*) {
    global UA_Settings_Input, UA_Settings_Gui, UA_Settings_Selection, UA_Settings_EditBindings, UA_Settings_ChordDraft, UA_Settings_LoadedId
    if !UA_Settings_Selection || UA_Settings_Locked(UA_Settings_EditBindings[UA_Settings_Selection])
        return
    id := UA_Settings_EditBindings[UA_Settings_Selection]["Id"]
    UA_Settings_Input.Value := ""
    if UA_Settings_LoadedId = id
        UA_Settings_Gui["SettingsChordInput"].Value := ""
    else if UA_Settings_ChordDraft["chords"].Has(id)
        UA_Settings_ChordDraft["chords"].Delete(id)
    UA_Settings_SetKey()
}

UA_Settings_RestoreKeys(*) {
    global UA_Settings_EditBindings, UA_Settings_Draft, UA_Settings_Selection, UA_Settings_ChordDraft, UA_Chord_LoadError
    for entry in UA_Settings_EditBindings
        if !UA_Settings_Locked(entry)
            UA_Settings_Draft[entry["Id"]] := entry["Default"]
    if UA_Chord_LoadError = ""
        UA_Settings_ChordDraft["chords"] := UA_Chord_DefaultConfig()["chords"]
    UA_Settings_Selection := 0
    UA_Settings_RefreshList()
    UA_Settings_CheckDraft()
}

; Custom actions are staged in the same draft as direct and chord bindings.
UA_Settings_RebuildInventory(selectedId := "") {
    global UA_Settings_ChordDraft, UA_Settings_EditBindings, UA_Settings_Draft, UA_Settings_Selection
    UA_Settings_EditBindings := UA_Chord_BuildBindings(UA_Settings_ChordDraft)
    UA_Settings_Selection := 0
    for index, entry in UA_Settings_EditBindings {
        id := entry["Id"]
        if !UA_Settings_Draft.Has(id)
            UA_Settings_Draft[id] := entry["Key"]
        if id = selectedId
            UA_Settings_Selection := index
    }
}

UA_Settings_AddCustom(*) {
    global UA_Settings_ChordDraft, UA_Settings_ActionEditorBusy, UA_Chord_LoadError
    if UA_Chord_LoadError != "" || UA_Settings_ActionEditorBusy || !UA_Settings_StageSelected(false)
        return
    id := "custom_" A_Now "_" A_TickCount
    while UA_Settings_ChordDraft["custom"].Has(id)
        id .= "_1"
    UA_Settings_OpenActionEditor(id, Map("type", "shortcut", "label", "", "keys", ""))
}

UA_Settings_EditCustom(*) {
    global UA_Settings_ChordDraft, UA_Settings_EditBindings, UA_Settings_Selection, UA_Settings_ActionEditorBusy
    if UA_Settings_ActionEditorBusy || !UA_Settings_Selection || !UA_Settings_StageSelected(false)
        return
    id := UA_Settings_EditBindings[UA_Settings_Selection]["Id"]
    if UA_Settings_ChordDraft["custom"].Has(id)
        UA_Settings_OpenActionEditor(id, UA_Settings_ChordDraft["custom"][id])
}

UA_Settings_OpenActionEditor(id, item) {
    global UA_Settings_Gui, UA_Settings_ActionEditorBusy, UA_Settings_Status
    if !IsObject(UA_Settings_Gui) || UA_Settings_ActionEditorBusy
        return
    owner := UA_Settings_Gui
    UA_Settings_ActionEditorBusy := true
    owner.Opt("+Disabled")
    try UA_QI_Edit(item, UA_Settings_AcceptCustom.Bind(owner.Hwnd, id), owner.Hwnd,
        UA_Settings_FinishActionEditor.Bind(owner.Hwnd))
    catch as err {
        UA_Settings_FinishActionEditor(owner.Hwnd)
        UA_Settings_Status.Value := err.Message
    }
}

UA_Settings_FinishActionEditor(ownerHwnd, *) {
    global UA_Settings_Gui, UA_Settings_ActionEditorBusy
    UA_Settings_ActionEditorBusy := false
    if IsObject(UA_Settings_Gui) && UA_Settings_Gui.Hwnd = ownerHwnd {
        UA_Settings_Gui.Opt("-Disabled")
        UA_Settings_Gui.Show()
    }
}

UA_Settings_AcceptCustom(ownerHwnd, id, item) {
    global UA_Settings_Gui, UA_Settings_ChordDraft, UA_Settings_Draft, UA_Settings_Search
    if !IsObject(UA_Settings_Gui) || UA_Settings_Gui.Hwnd != ownerHwnd
        throw Error("The settings window has closed.")
    if !InStr("|ua_action|app_launch|app_switch|app_open|shortcut|text|run|command|", "|" item["type"] "|")
        throw ValueError("Choose a supported custom action (not legacy send).")
    UA_Chord_AppScope(item)
    UA_Items_Validate([item])
    if item["type"] = "ua_action" && !IsObject(UA_Action_Get(item["action"]))
        throw ValueError("Unknown built-in action: " item["action"])
    UA_Settings_ChordDraft["custom"][id] := UA_Item_Clone(item)
    if !UA_Settings_Draft.Has(id)
        UA_Settings_Draft[id] := ""
    UA_Settings_Search.Value := ""
    UA_Settings_Gui["SettingsShortcutFilter"].Choose(3)
    UA_Settings_RebuildInventory(id)
    UA_Settings_RefreshList()
    UA_Settings_CheckDraft()
}

UA_Settings_RemoveCustom(*) {
    global UA_Settings_Selection, UA_Settings_EditBindings, UA_Settings_ChordDraft, UA_Settings_Draft
    if !UA_Settings_Selection
        return
    id := UA_Settings_EditBindings[UA_Settings_Selection]["Id"]
    if !UA_Settings_ChordDraft["custom"].Has(id)
        return
    if MsgBox("Remove this custom action and its bindings? Changes apply on Save.", "Remove action", "YesNo Icon!") != "Yes"
        return
    UA_Settings_StageRemoveCustom(id)
}

UA_Settings_StageRemoveCustom(id) {
    global UA_Settings_ChordDraft, UA_Settings_Draft
    if !UA_Settings_ChordDraft["custom"].Has(id)
        return
    UA_Settings_ChordDraft["custom"].Delete(id)
    if UA_Settings_ChordDraft.Has("excludeApps") && UA_Settings_ChordDraft["excludeApps"].Has(id)
        UA_Settings_ChordDraft["excludeApps"].Delete(id)
    if UA_Settings_ChordDraft["chords"].Has(id)
        UA_Settings_ChordDraft["chords"].Delete(id)
    if UA_Settings_Draft.Has(id)
        UA_Settings_Draft.Delete(id)
    UA_Settings_RebuildInventory()
    UA_Settings_RefreshList()
    UA_Settings_CheckDraft()
}

; Application scenarios are ordinary app-scoped custom ua_action entries.
; Keeping them as custom actions makes add/edit/remove uniform while validation
; and Save still happen through the single staged settings transaction.
UA_Scenario_DefaultLabel(actionKey, exe) {
    action := UA_Action_Get(actionKey)
    name := IsObject(action) ? action.name : actionKey
    exe := Trim(exe)
    if exe = ""
        return name
    SplitPath(exe, &fileName, , , &stem)
    appName := stem != "" ? stem : RegExReplace(fileName, "i)\.exe$", "")
    if appName != ""
        appName := StrUpper(SubStr(appName, 1, 1)) SubStr(appName, 2)
    return appName = "" ? name : name " in " appName
}

UA_Scenario_IsDefaultLabel(actionKey, exe, text) {
    text := Trim(text)
    return text = "" || StrLower(text) = StrLower(UA_Scenario_DefaultLabel(actionKey, exe))
}

UA_Scenario_BuildItem(actionKey, exe, label, directKey, chord, original := 0) {
    if !IsObject(UA_Action_Get(actionKey))
        throw ValueError("Choose a built-in Unified Assist action.")
    exe := Trim(exe)
    if exe = ""
        throw ValueError("Choose the application where this scenario runs.")
    item := IsObject(original) ? UA_Item_Clone(original) : Map()
    item["type"] := "ua_action"
    item["action"] := actionKey
    item["label"] := Trim(label) = "" ? UA_Scenario_DefaultLabel(actionKey, exe) : Trim(label)
    item["exe"] := exe
    UA_Items_Validate([item])
    UA_Chord_AppScope(item)
    key := Trim(directKey) = "" ? "" : UA_Settings_Parse(directKey)
    sequence := Trim(chord) = "" ? "" : UA_Chord_Parse(chord)
    return Map("item", item, "key", key, "chord", sequence)
}

UA_Scenario_List() {
    global UA_Settings_ChordDraft, UA_Settings_Draft
    rows := []
    for id, item in UA_Settings_ChordDraft["custom"] {
        if item.Get("type", "") != "ua_action" || Trim(item.Get("exe", "")) = ""
            continue
        action := UA_Action_Get(item.Get("action", ""))
        key := UA_Settings_Draft.Get(id, "")
        rows.Push(Map("id", id, "action", IsObject(action) ? action.name : item.Get("action", ""),
            "application", item.Get("exe", ""), "label", item.Get("label", ""),
            "direct", UA_Settings_Pretty(key), "key", key,
            "chord", UA_Settings_ChordDraft["chords"].Get(id, "")))
    }
    index := 2
    while index <= rows.Length {
        current := rows[index], cursor := index - 1
        while cursor >= 1 && StrCompare(StrLower(rows[cursor]["label"]), StrLower(current["label"])) > 0 {
            rows[cursor + 1] := rows[cursor]
            cursor--
        }
        rows[cursor + 1] := current
        index++
    }
    return rows
}

UA_Scenario_SaveDraft(id, actionKey, exe, label, directKey, chord, original := 0) {
    global UA_Settings_ChordDraft, UA_Settings_Draft, UA_Settings_EditBindings, UA_Settings_Selection
    if !RegExMatch(id, "^custom_[a-z0-9_]+$")
        throw ValueError("Invalid scenario ID.")
    built := UA_Scenario_BuildItem(actionKey, exe, label, directKey, chord, original)
    snapshotCustom := UA_Item_Clone(UA_Settings_ChordDraft["custom"])
    snapshotChords := UA_Item_Clone(UA_Settings_ChordDraft["chords"])
    snapshotDraft := UA_Settings_Draft.Clone()
    snapshotBindings := UA_Settings_EditBindings
    snapshotSelection := UA_Settings_Selection
    try {
        UA_Settings_ChordDraft["custom"][id] := built["item"]
        UA_Settings_Draft[id] := built["key"]
        if built["chord"] != ""
            UA_Settings_ChordDraft["chords"][id] := built["chord"]
        else if UA_Settings_ChordDraft["chords"].Has(id)
            UA_Settings_ChordDraft["chords"].Delete(id)
        UA_Settings_RebuildInventory(id)
        UA_Chord_Validate(UA_Settings_ChordDraft)
        issues := UA_Settings_FindConflicts(UA_Settings_Draft, UA_Settings_DraftStates(),
            UA_Settings_EditBindings, UA_Settings_ChordDraft)
        if issues.Length
            throw ValueError(issues[1]["Text"])
    } catch as err {
        UA_Settings_ChordDraft["custom"] := snapshotCustom
        UA_Settings_ChordDraft["chords"] := snapshotChords
        UA_Settings_Draft := snapshotDraft
        UA_Settings_EditBindings := snapshotBindings
        UA_Settings_Selection := snapshotSelection
        throw err
    }
    return id
}

UA_Scenario_RemoveDraft(id) {
    global UA_Settings_ChordDraft, UA_Settings_Draft, UA_Settings_EditBindings, UA_Settings_Selection
    if !UA_Settings_ChordDraft["custom"].Has(id)
        return false
    snapshotCustom := UA_Item_Clone(UA_Settings_ChordDraft["custom"])
    snapshotChords := UA_Item_Clone(UA_Settings_ChordDraft["chords"])
    snapshotExclusions := UA_Settings_ChordDraft.Has("excludeApps") && UA_Settings_ChordDraft["excludeApps"] is Map
        ? UA_Item_Clone(UA_Settings_ChordDraft["excludeApps"]) : 0
    snapshotDraft := UA_Settings_Draft.Clone()
    snapshotBindings := UA_Settings_EditBindings
    snapshotSelection := UA_Settings_Selection
    try {
        UA_Settings_ChordDraft["custom"].Delete(id)
        if UA_Settings_ChordDraft.Has("excludeApps") && UA_Settings_ChordDraft["excludeApps"] is Map
            && UA_Settings_ChordDraft["excludeApps"].Has(id)
            UA_Settings_ChordDraft["excludeApps"].Delete(id)
        if UA_Settings_ChordDraft["chords"].Has(id)
            UA_Settings_ChordDraft["chords"].Delete(id)
        if UA_Settings_Draft.Has(id)
            UA_Settings_Draft.Delete(id)
        UA_Settings_RebuildInventory()
        UA_Chord_Validate(UA_Settings_ChordDraft)
        issues := UA_Settings_FindConflicts(UA_Settings_Draft, UA_Settings_DraftStates(),
            UA_Settings_EditBindings, UA_Settings_ChordDraft)
        if issues.Length
            throw ValueError(issues[1]["Text"])
    } catch as err {
        UA_Settings_ChordDraft["custom"] := snapshotCustom
        UA_Settings_ChordDraft["chords"] := snapshotChords
        if IsObject(snapshotExclusions)
            UA_Settings_ChordDraft["excludeApps"] := snapshotExclusions
        else if UA_Settings_ChordDraft.Has("excludeApps")
            UA_Settings_ChordDraft.Delete("excludeApps")
        UA_Settings_Draft := snapshotDraft
        UA_Settings_EditBindings := snapshotBindings
        UA_Settings_Selection := snapshotSelection
        throw err
    }
    return true
}

UA_Settings_ShowScenarios(*) {
    global UA_Settings_Gui, UA_Settings_ActionEditorBusy, UA_Chord_LoadError, UA_Settings_ChordDraft
    if !IsObject(UA_Settings_Gui) || UA_Settings_ActionEditorBusy || UA_KeyRecorder_IsOpen()
        || UA_Chord_LoadError != "" || !UA_Settings_StageSelected(false)
        return
    owner := UA_Settings_Gui
    UA_Settings_ActionEditorBusy := true
    owner.Opt("+Disabled")
    g := 0
    try {
        g := Gui("+Owner" owner.Hwnd " +ToolWindow", "Setup actions")
        Theme.ApplyWindow(g)
        g.MarginX := 16, g.MarginY := 14
        g.SetFont("s14 Bold c" Theme.Get("TextPrimary"))
        g.AddText("w780", "Application scenarios")
        g.SetFont("s9 c" Theme.Get("TextSecondary"))
        g.AddText("w780", "Each scenario runs a Unified Assist action only in the selected application and has its own shortcut. Changes are staged; use Save in Unified Assist Settings to apply or Cancel there to discard.")
        list := g.AddListView("xm y+12 w780 h270 -Multi", ["Action", "Application", "Label", "Direct", "Chord"])
        Theme.ApplyListView(list.Hwnd)
        list.ModifyCol(1, 175), list.ModifyCol(2, 140), list.ModifyCol(3, 205), list.ModifyCol(4, 125), list.ModifyCol(5, 95)
        status := g.AddText("xm y+8 w780 h36 c" Theme.Get("TextSecondary"), "")
        addButton := g.AddButton("xm y+8 w150 h30 Default", "Add scenario...")
        editButton := g.AddButton("x+8 w110 h30", "Edit...")
        removeButton := g.AddButton("x+8 w110 h30", "Remove")
        closeButton := g.AddButton("x+278 w116 h30", "Close")
        rowIds := [], selectedId := ""
        list.OnEvent("ItemSelect", (*) => SelectRow())
        list.OnEvent("DoubleClick", (*) => EditScenario())
        addButton.OnEvent("Click", (*) => AddScenario())
        editButton.OnEvent("Click", (*) => EditScenario())
        removeButton.OnEvent("Click", (*) => RemoveScenario())
        closeButton.OnEvent("Click", (*) => CloseScenarios())
        g.OnEvent("Close", (*) => CloseScenarios())
        g.OnEvent("Escape", (*) => CloseScenarios())
        RefreshList()
        g.Show("w812 h470")
        Theme.ApplyControls(g)
    } catch as err {
        if IsObject(g)
            try g.Destroy()
        UA_Settings_FinishActionEditor(owner.Hwnd)
        throw err
    }

    NewScenarioId() {
        id := "custom_scenario_" RegExReplace(A_Now "_" A_TickCount, "[^a-z0-9_]", "_")
        while UA_Settings_ChordDraft["custom"].Has(id)
            id .= "_1"
        return id
    }
    RefreshList() {
        rows := UA_Scenario_List()
        list.Delete()
        rowIds := []
        selectedRow := 0
        for index, row in rows {
            list.Add("", row["action"], row["application"], row["label"], row["direct"], row["chord"])
            rowIds.Push(row["id"])
            if row["id"] = selectedId
                selectedRow := index
        }
        if selectedRow
            list.Modify(selectedRow, "Select Focus Vis")
        else if selectedId != "" && !UA_Settings_ChordDraft["custom"].Has(selectedId)
            selectedId := ""
        if rows.Length = 0
            status.Text := "No application scenarios yet. Use Add scenario... to create one."
        else
            status.Text := "Select a scenario to edit or remove it. Changes are staged until Save in Unified Assist Settings."
    }
    SelectRow() {
        row := list.GetNext()
        selectedId := row && row <= rowIds.Length ? rowIds[row] : ""
    }
    ScenarioSaved(savedId) {
        selectedId := savedId
        RefreshList()
        status.Text := "Scenario staged. Use Save in Unified Assist Settings to apply it."
    }
    AddScenario() {
        UA_Scenario_EditDialog(NewScenarioId(), g, ScenarioSaved)
    }
    EditScenario() {
        if selectedId = "" || !UA_Settings_ChordDraft["custom"].Has(selectedId) {
            status.Text := "Select a scenario first."
            return
        }
        UA_Scenario_EditDialog(selectedId, g, ScenarioSaved)
    }
    RemoveScenario() {
        if selectedId = "" || !UA_Settings_ChordDraft["custom"].Has(selectedId) {
            status.Text := "Select a scenario first."
            return
        }
        label := UA_Settings_ChordDraft["custom"][selectedId].Get("label", "scenario")
        if MsgBox("Remove scenario '" label "' and its shortcuts?`n`nThis is staged until you choose Save in Unified Assist Settings.", "Remove scenario", "YesNo Icon!") != "Yes"
            return
        try UA_Scenario_RemoveDraft(selectedId)
        catch as err {
            status.Text := err.Message
            return
        }
        selectedId := ""
        RefreshList()
        status.Text := "Scenario removed in draft. Use Save in Unified Assist Settings to apply it."
    }
    CloseScenarios(*) {
        global UA_Settings_Gui
        if !IsObject(g) || !DllCall("IsWindow", "Ptr", g.Hwnd)
            return
        try g.Destroy()
        UA_Settings_FinishActionEditor(owner.Hwnd)
        if IsObject(UA_Settings_Gui) && UA_Settings_Gui.Hwnd = owner.Hwnd {
            UA_Settings_RefreshList()
            UA_Settings_CheckDraft()
        }
    }
}

UA_Scenario_EditDialog(id, ownerGui, onSaved) {
    global UA_Settings_ChordDraft, UA_Settings_Draft
    if !IsObject(ownerGui)
        return
    isNew := !UA_Settings_ChordDraft["custom"].Has(id)
    existing := isNew ? Map() : UA_Settings_ChordDraft["custom"][id]
    actionKey := existing.Get("action", "archive")
    action := UA_Action_Get(actionKey)
    if !IsObject(action) {
        actionKey := "archive"
        action := UA_Action_Get(actionKey)
    }
    actionName := IsObject(action) ? action.name : actionKey
    currentKey := isNew ? "" : UA_Settings_Draft.Get(id, "")
    currentChord := isNew ? "" : UA_Settings_ChordDraft["chords"].Get(id, "")
    ownerGui.Opt("+Disabled")
    closing := false
    g := 0
    try {
        g := Gui("+Owner" ownerGui.Hwnd " +ToolWindow", isNew ? "Add scenario" : "Edit scenario")
        Theme.ApplyWindow(g)
        g.MarginX := 16, g.MarginY := 14
        inputStyle := " c" Theme.Get("TextPrimary") " Background" Theme.Get("Input")
        g.SetFont("s11 Bold c" Theme.Get("TextPrimary"))
        g.AddText("w560", isNew ? "Add application scenario" : "Edit application scenario")
        g.SetFont("s9 c" Theme.Get("TextSecondary"))
        g.AddText("xm y+4 w560 h32", "Runs the action only while the chosen application is active. Enter an executable name, for example Everything.exe.")
        g.SetFont("s10 c" Theme.Get("TextPrimary"))
        g.AddText("xm y+8 w560", "Action")
        actionDisplay := g.AddEdit("xm y+4 w430 h26 ReadOnly" inputStyle, actionName)
        chooseAction := g.AddButton("x456 yp w120 h28", "Choose action...")
        g.AddText("xm y+10 w560", "Application (required)")
        app := g.AddEdit("xm y+4 w330 h26" inputStyle, existing.Get("exe", ""))
        running := g.AddButton("x342 yp w112 h28", "Running apps...")
        browse := g.AddButton("x460 yp w116 h28", "Browse EXE...")
        g.AddText("xm y+10 w560", "Label")
        label := g.AddEdit("xm y+4 w560 h26" inputStyle, existing.Get("label", ""))
        g.AddText("xm y+10 w560", "Direct shortcut")
        direct := g.AddEdit("xm y+4 w430 h26" inputStyle, UA_Settings_Pretty(currentKey))
        recordDirect := g.AddButton("x456 yp w120 h28", "Record...")
        g.AddText("xm y+10 w560", "Chord (leader + 1-3 keys)")
        chord := g.AddEdit("xm y+4 w430 h26" inputStyle, currentChord)
        recordChord := g.AddButton("x456 yp w120 h28", "Record...")
        status := g.AddText("xm y+12 w560 h38 c" Theme.Get("Warning"), "")
        saveButton := g.AddButton("xm y+8 w140 h30 Default", "Save scenario")
        cancelButton := g.AddButton("x+8 w104 h30", "Cancel")
        autoLabel := isNew || UA_Scenario_IsDefaultLabel(actionKey, app.Value, label.Value)

        chooseAction.OnEvent("Click", (*) => UA_QI_SelectBuiltIn(SelectAction, g.Hwnd, actionKey))
        running.OnEvent("Click", (*) => UA_QI_PickRunning(SetAppFromPath, g.Hwnd))
        browse.OnEvent("Click", (*) => BrowseExe())
        app.OnEvent("Change", (*) => SyncAutoLabel())
        label.OnEvent("Change", (*) => SyncLabelMode())
        recordDirect.OnEvent("Click", (*) => UA_KeyRecorder_Show(g, "direct", direct.Value, (value) => (direct.Value := value)))
        recordChord.OnEvent("Click", (*) => UA_KeyRecorder_Show(g, "chord", chord.Value, (value) => (chord.Value := value)))
        saveButton.OnEvent("Click", (*) => SaveScenario())
        cancelButton.OnEvent("Click", (*) => CloseEditor())
        g.OnEvent("Close", (*) => CloseEditor())
        g.OnEvent("Escape", (*) => CloseEditor())
        g.Show("w592 h482")
        Theme.ApplyControls(g)
    } catch as err {
        if IsObject(g)
            try g.Destroy()
        if DllCall("IsWindow", "Ptr", ownerGui.Hwnd)
            ownerGui.Opt("-Disabled")
        throw err
    }

    SyncAutoLabel() {
        if autoLabel
            label.Value := UA_Scenario_DefaultLabel(actionKey, app.Value)
    }
    SyncLabelMode() {
        autoLabel := UA_Scenario_IsDefaultLabel(actionKey, app.Value, label.Value)
    }
    SelectAction(key, name) {
        if UA_Scenario_IsDefaultLabel(actionKey, app.Value, label.Value)
            autoLabel := true
        actionKey := key
        actionDisplay.Value := name
        SyncAutoLabel()
    }
    SetApp(exeName) {
        if UA_Scenario_IsDefaultLabel(actionKey, app.Value, label.Value)
            autoLabel := true
        app.Value := exeName
        SyncAutoLabel()
    }
    SetAppFromPath(path) {
        SplitPath(path, &exeName)
        if exeName = ""
            return
        SetApp(exeName)
    }
    BrowseExe() {
        picked := FileSelect(1, , "Choose application", "Executables (*.exe)")
        if picked != ""
            SetAppFromPath(picked)
    }
    SaveScenario(*) {
        try UA_Scenario_SaveDraft(id, actionKey, app.Value, label.Value, direct.Value, chord.Value, existing)
        catch as err {
            status.Text := err.Message
            return
        }
        savedId := id
        CloseEditor()
        if IsObject(onSaved)
            onSaved.Call(savedId)
    }
    CloseEditor(*) {
        if closing
            return
        closing := true
        if IsObject(g) && DllCall("IsWindow", "Ptr", g.Hwnd) {
            UA_KeyRecorder_CancelOwner(g.Hwnd)
            try g.Destroy()
        }
        if DllCall("IsWindow", "Ptr", ownerGui.Hwnd)
            ownerGui.Opt("-Disabled")
    }
}

; Context editing uses the same staged configuration, not a second settings
; store. Cancel closes the owned dialog without mutating the parent draft.
UA_Settings_ShowAdvanced(*) {
    global UA_Settings_Gui, UA_Settings_EditBindings, UA_Settings_Selection, UA_Settings_ChordDraft
    global UA_Settings_AdvancedGui, UA_Settings_ActionEditorBusy, UA_Chord_LoadError
    if !IsObject(UA_Settings_Gui) || UA_Settings_ActionEditorBusy || UA_KeyRecorder_IsOpen()
        || UA_Chord_LoadError != "" || !UA_Settings_Selection || !UA_Settings_StageSelected(false)
        return
    entry := UA_Settings_EditBindings[UA_Settings_Selection]
    if UA_Settings_Locked(entry)
        return
    id := entry["Id"]
    custom := entry.Get("Custom", false)
    owner := UA_Settings_Gui
    g := UA_Settings_AdvancedGui := Gui("+Owner" owner.Hwnd " +ToolWindow", "Shortcut context")
    Theme.ApplyWindow(g)
    g.MarginX := 16, g.MarginY := 14
    g.SetFont("s12 Bold c" Theme.Get("TextPrimary"))
    g.AddText("w510", entry["Label"])
    g.SetFont("s9 Norm c" Theme.Get("TextSecondary"))
    g.AddText("w510", "Context applies to both direct and chord shortcuts.")
    g.SetFont("s10 c" Theme.Get("TextPrimary"))
    g.AddText("xm y+14 w510", "In application")
    includeField := g.AddEdit("xm y+5 w350 vContextInclude", custom ? UA_Settings_ChordDraft["custom"][id].Get("exe", "") : entry["Scope"])
    includeButton := g.AddButton("x+8 yp w152 h28", "Running apps...")
    includeField.Enabled := custom
    includeButton.Enabled := custom
    includeButton.OnEvent("Click", (*) => PickApp(false))
    g.SetFont("s9 c" Theme.Get("TextSecondary"))
    g.AddText("xm y+8 w510", custom ? "Leave empty for all applications. Use an executable name." : "Built-in context is determined by the action.")
    g.SetFont("s10 c" Theme.Get("TextPrimary"))
    g.AddText("xm y+15 w510", "Exclude applications")
    excludeField := g.AddEdit("xm y+5 w510 h82 vContextExclude", StrReplace(UA_Chord_Exclusions(id, UA_Settings_ChordDraft), ";", ", "))
    g.AddButton("xm y+8 w190 h28", "Add running app...").OnEvent("Click", (*) => PickApp(true))
    g.SetFont("s9 c" Theme.Get("TextSecondary"))
    g.AddText("xm y+8 w510", "Separate .exe names with commas, semicolons or new lines.")
    status := g.AddText("xm y+8 w510 h34 c" Theme.Get("Warning"), "")
    g.AddButton("xm y+8 w116 h30 Default", "Apply").OnEvent("Click", (*) => ApplyContext())
    g.AddButton("x+8 w100 h30", "Cancel").OnEvent("Click", (*) => CloseContext())
    g.OnEvent("Close", (*) => CloseContext())
    g.OnEvent("Escape", (*) => CloseContext())
    UA_Settings_ActionEditorBusy := true
    owner.Opt("+Disabled")
    try {
        g.Show()
        Theme.ApplyControls(g)
    } catch as err {
        CloseContext()
        throw err
    }
    PickApp(exclude) {
        UA_QI_PickRunning((exePath) => AcceptApp(exclude, exePath), g.Hwnd)
    }
    AcceptApp(exclude, exePath) {
        global UA_Settings_AdvancedGui
        if !IsObject(UA_Settings_AdvancedGui) || ObjPtr(UA_Settings_AdvancedGui) != ObjPtr(g)
            return
        SplitPath(exePath, &exeName)
        if exclude
            excludeField.Value := excludeField.Value = "" ? exeName : excludeField.Value ", " exeName
        else if custom
            includeField.Value := exeName
    }
    ApplyContext() {
        try UA_Settings_StageContext(id, custom ? includeField.Value : "", excludeField.Value)
        catch as err {
            status.Text := err.Message
            return
        }
        CloseContext()
        UA_Settings_RefreshList()
        UA_Settings_CheckDraft()
    }
    CloseContext() {
        global UA_Settings_AdvancedGui
        if !IsObject(UA_Settings_AdvancedGui) || ObjPtr(UA_Settings_AdvancedGui) != ObjPtr(g)
            return
        UA_Settings_AdvancedGui := 0
        try g.Destroy()
        finally UA_Settings_FinishActionEditor(owner.Hwnd)
    }
}

UA_Settings_StageContext(id, includeExe, excludeApps) {
    global UA_Settings_ChordDraft
    normalized := UA_Chord_ParseExclusions(excludeApps)
    item := 0
    if UA_Settings_ChordDraft["custom"].Has(id) {
        item := UA_Item_Clone(UA_Settings_ChordDraft["custom"][id])
        item["exe"] := Trim(includeExe)
        scope := UA_Chord_AppScope(item)
        if UA_Chord_IsAppScope(scope) && InStr(";" normalized ";", ";" SubStr(scope, 6) ";")
            throw ValueError("The included application cannot also be excluded.")
    }
    if IsObject(item)
        UA_Settings_ChordDraft["custom"][id] := item
    UA_Chord_SetExclusions(UA_Settings_ChordDraft, id, normalized)
    UA_Settings_RebuildInventory(id)
}

UA_Settings_DraftStates() {
    global UA_Settings_ModuleList, UA_Settings_ModuleNames
    states := Map()
    for name in UA_Settings_ModuleNames
        states[name] := false
    row := 0
    while row := UA_Settings_ModuleList.GetNext(row, "C")
        states[UA_Settings_ModuleNames[row]] := true
    return states
}

UA_Settings_ModulesChanged(ctrl, row, checked) {
    ctrl.Modify(row, "", , checked ? "Enabled" : "Disabled")
    UA_Settings_CheckDraft()
}

UA_Settings_CheckDraft(*) {
    global UA_Settings_Draft, UA_Settings_Status, UA_Settings_ModuleList, UA_Settings_ModuleNames
    global UA_Settings_ChordDraft, UA_Settings_EditBindings, UA_Chord_LoadError
    if !IsObject(UA_Settings_Status)
        return false
    states := UA_Settings_DraftStates()
    for row, name in UA_Settings_ModuleNames
        UA_Settings_ModuleList.Modify(row, "", , states[name] ? "Enabled" : "Disabled")
    try {
        UA_Chord_ValidateLeader(UA_Settings_Draft.Get("chord_leader", ""))
        UA_Chord_Validate(UA_Settings_ChordDraft)
        issues := UA_Settings_FindConflicts(UA_Settings_Draft, states, UA_Settings_EditBindings, UA_Settings_ChordDraft)
    } catch as err {
        UA_Settings_Status.Value := "Invalid shortcut: " err.Message
        return false
    }
    lines := []
    for issue in issues
        lines.Push(issue["Text"])
    if lines.Length
        UA_Settings_Status.Value := UA_Settings_Join(lines)
    else if UA_Chord_LoadError != ""
        UA_Settings_Status.Value := "Direct settings available. Chord/custom editing disabled until ChordShortcuts.json is repaired and reloaded: " UA_Chord_LoadError
    else
        UA_Settings_Status.Value := "No conflicts between enabled Unified Assist modules. Other apps' shortcuts cannot be checked."
    return issues.Length = 0
}

UA_Settings_RegistrySnapshot() {
    global UA_Settings_Bindings, UA_Chord_Config
    snapshot := []
    for entry in UA_Settings_Bindings
        snapshot.Push([entry["Id"], entry["Label"], entry["Scope"], entry["Key"], entry["Default"], entry.Get("Intrinsic", false)])
    return Json.stringify([snapshot, UA_Chord_Config, UA_Settings_States()])
}

UA_Settings_Save(*) {
    global UA_Settings_Draft, UA_Settings_Status, UA_Settings_PSBypass, UA_Settings_ChordDraft, UA_Settings_ActionEditorBusy, UA_Settings_LiveSnapshot
    if UA_Settings_ActionEditorBusy || UA_KeyRecorder_IsOpen()
        return
    if UA_Settings_RegistrySnapshot() != UA_Settings_LiveSnapshot {
        UA_Settings_Status.Value := "Shortcut or module configuration changed outside this window. Reopen settings before saving."
        return
    }
    if !UA_Settings_StageSelected(false) || !UA_Settings_CheckDraft()
        return
    states := UA_Settings_DraftStates()
    currentStates := UA_Settings_States()
    moduleChanges := false
    for name, enabled in states
        if currentStates.Get(name, false) != enabled
            moduleChanges := true
    try UA_Chord_CommitSettings(UA_Settings_ChordDraft, UA_Settings_Draft, states, UA_Settings_PSBypass.Value, moduleChanges)
    catch as err {
        UA_Settings_Status.Value := "Settings were not saved or applied: " err.Message
        UA_Diag_Record("Settings", "Save and apply shortcuts", err)
        return
    }
    if moduleChanges {
        Reload()
        UA_Settings_Status.Value := "Saved. Reload requested; if this window remains open, reload Unified Assist manually."
        return
    }
    UA_Settings_Close()
    ToolTip(A_IsSuspended ? "Shortcuts saved, but suspended. Press ScrollLock to resume." : "Shortcuts saved and applied.")
    SetTimer(() => ToolTip(), -2500)
}
