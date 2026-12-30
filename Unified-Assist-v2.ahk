#Warn Unreachable, Off
;=======================================================================
; UnifiedAssist Combined - Streamlined AutoHotkey master script (AHK v2.0)
; Features: Archive extraction, folder operations, window management, and more
;=======================================================================

#Requires Autohotkey v2.0
#Warn
SendMode("Input")
; Prevent AHK from injecting phantom LCtrl keystrokes to mask Win/Alt hotkeys,
; which is the #1 cause of stuck Ctrl/Win modifiers across focus switches.
A_MenuMaskKey := "vkE8"
SetWorkingDir(A_ScriptDir)
Global UA_StartupTick := A_TickCount
Global UA_StartupStarted := UA_Diag_NowMs(), UA_StartupStep := UA_StartupStarted
;#NoTrayIcon
#SingleInstance Force
; Keep short wheel/navigation hotkeys responsive under rapid input.
; File-mutating shortcuts are serialized separately in diagnostics.ahk.
#MaxThreadsPerHotkey 20
; Touchpads (two-finger scroll + inertia) emit far more wheel events per second
; than a physical mouse wheel; with the 70-per-2000ms default, wheel hotkeys
; (Wheel Volume, Sticky Notes scroll) trip the "triggered too many times in a
; short amount of time" warning dialog during normal trackpad scrolling.
A_MaxHotkeysPerInterval := 500
SetTitleMatchMode(2)

; Third-party rendering engine and Unified Assist feature modules.
#Include Lib\Radify\Radify.ahk
#Include Modules\moduleManager.ahk
#Include Modules\sharedUtils.ahk
#Include Modules\powerShellExecution.ahk
#Include Modules\localAI.ahk
#Include Modules\theme.ahk
#Include Modules\diagnostics.ahk
#Include Modules\settings.ahk
#Include Modules\shortcutManager.ahk
#Include Modules\shortcutRecorder.ahk
#Include Modules\automation.ahk
#Include Modules\automationRecordingData.ahk
#Include Modules\automationNativeTargets.ahk
#Include Modules\automationToolbar.ahk
#Include Modules\automationStepEditor.ahk
#Include Modules\automationScheduler.ahk
#Include Modules\automationActions.ahk
#Include Modules\automationEvents.ahk
#Include Modules\chordEngine.ahk
#Include Modules\chordGuide.ahk
#Include Modules\PieLauncher.ahk
#Include Modules\HotCorners.ahk
#include Modules\scrollAnywhere.ahk
#Include Modules\archivefiles.ahk
#Include Modules\actionEngine.ahk
#Include Modules\externalRun.ahk
#Include Modules\providerEngine.ahk
#Include Modules\actionChains.ahk
#Include Modules\processRecovery.ahk
#Include Modules\appWindowActions.ahk
#Include Modules\processPauseNative.ahk
#Include Modules\processPause.ahk
#Include Modules\processCleanup.ahk
#Include Modules\windowDock.ahk
#Include Modules\pictureInPicture.ahk
#Include Modules\quickItemEditor.ahk
#Include Modules\actionChainsEditor.ahk
#Include Modules\Floater.ahk
#Include Modules\floaterCharacters.ahk
#Include Modules\floaterArtwork.ahk
#Include Modules\floaterHover.ahk
#Include Modules\floaterHoverDock.ahk
#Include Modules\floaterDock.ahk
#Include Modules\floaterContainers.ahk
#Include Modules\floaterDropTargets.ahk
#Include Modules\floaterFileActions.ahk
#Include Modules\floaterInteractions.ahk
#Include Modules\floaterLayout.ahk
#Include Modules\floaterSurfaces.ahk
#Include Modules\floaterBubbles.ahk
#Include Modules\floaterProviders.ahk
#Include Modules\launcherEditor.ahk
#Include Modules\actionPalette.ahk
#Include Modules\quickAccessPopup.ahk
#Include Modules\qapPanel.ahk
#Include Modules\minimizeToTray.ahk
#Include Modules\clipboardQueue.ahk
#Include Modules\fileTriageMode.ahk
#Include Modules\triageWorkspace.ahk
#Include Modules\triageSorting.ahk
#Include Modules\triageAI.ahk
#Include Modules\idleMouse.ahk
#Include Modules\inputLock.ahk
#Include Modules\quickCaptureStorage.ahk
#Include Modules\quickAddCli.ahk
#Include Modules\githubQuickIssue.ahk
#Include Modules\githubIssueBrowser.ahk
#Include Modules\gitSync.ahk
#Include Modules\quickCaptureInbox.ahk
#Include Modules\treeView.ahk
#Include Modules\shelf.ahk
#Include Modules\ShelfDragDrop.ahk
#Include Modules\fileUndo.ahk
#Include Modules\textSnippets.ahk
#Include Modules\textActions.ahk
#Include Modules\nativeSpellcheck.ahk
#Include Modules\screenSpellcheck.ahk
#Include Modules\textCleanup.ahk
#Include Modules\quickLookup.ahk
#Include Modules\advMultiLineCalc.ahk
#Include Modules\stickyNotes.ahk
#Include Modules\folderManagement.ahk
#Include Modules\nativeFileOperations.ahk
#Include Modules\fileUtilities.ahk
#Include Modules\smartRename.ahk
#Include Modules\windowManagement.ahk
#Include Modules\explorerContextMenu.ahk
#Include Modules\wheelVolume.ahk
#Include Modules\runningPrograms.ahk
#Include Modules\instantSwitcher.ahk

;=======================================================================
; STICKY NOTE GLOBALS AND TRAY
;=======================================================================
Global LastX := ""
Global LastY := ""
Global NoteCount := 1
Global UA_ClipQueue := []
Global NoteFontSize := Map()
Global NoteGuis := Map()
Global NoteEdits := Map()
Global UA_InboxEntries := []
Global UA_InboxRowMap := []
Global UA_InboxListHwnd := 0
Global InboxGui := 0
Global ogcEditUA_InboxSearch := 0
Global ogcUA_InboxList := 0
Global ogcTextUA_InboxCount := 0
Global ogcTextUA_InboxDetailType := 0
Global ogcTextUA_InboxDetailTitle := 0
Global ogcTextUA_InboxDetailMeta := 0
Global ogcEditUA_InboxDetail := 0
Global UA_TriageQueue := []
Global UA_TriageIndex := 1
Global UA_TriageSourceDir := ""
Global UA_TriageProjectDir := ""
Global TriageGui := 0
Global ogcTextUA_TriageCounter := 0
Global ogcEditUA_TriageCurrentPath := 0
Global TreeViewGui := 0
Global ogcUA_TreeEdit := 0
Global ogcButtonUA_TreeBtnCopy := 0
Global ogcButtonUA_TreeBtnClose := 0
Global UA_AP_FilteredActions := []
Global UA_AP_Context := "global"
Global UA_AP_SourceHwnd := 0
Global UA_AP_ListHwnd := 0
Global ActionPalette := 0
Global ogcEditUA_AP_Search := 0
Global ogcUA_AP_List := 0
Global ScrollSpeed := 0.10
Global MinimumMove := 12
Global IsDragging := false
Global VelocityY := 0.0
Global FractionalY := 0.0
Global StartX := 0
Global StartY := 0
Global PrevY := 0
Global UA_AC_RowCount := 15
Global UA_AC_Hwnd := 0
Global AdvancedCalc := 0
Global UA_AC_Expressions := []
Global UA_AC_Results := []
Global UA_AC_Errors := []
Global UA_AC_States := []
Global UA_AC_ExprHwnds := []
Global UA_AC_ResultHwnds := []
Global UA_AC_TotalText := 0

; Shelf globals — floating file/text/link parking panel
Global UA_Shelf_Items     := []
Global UA_Shelf_Gui       := 0
Global UA_Shelf_ListHwnd  := 0
Global UA_Shelf_Visible   := false
; Unified Assist feature configuration. Actions are keys from UA_GetActions().
Global UA_Pie_Initialized := false
Global UA_Pie_GdipToken := 0
Global UA_Pie_Config := Map(
    "Enabled", true,
    "Hotkey", "^!Space",
    "WinWheelHotkey", "#WheelDown",
    "MenuId", "UA_MainPie",
    "ItemSize", 82,
    "CenterSize", 52,
    "RadiusScale", 0.90,
    "ContextBehavior", "default",
    "Items", [
        Map("Action", "calc", "Label", "Calculator", "Icon", A_WinDir . "\System32\calc.exe"),
        Map("Action", "quick_capture", "Label", "Quick Note", "Icon", A_WinDir . "\System32\shell32.dll|icon71"),
        Map("Action", "open_inbox", "Label", "Inbox", "Icon", A_WinDir . "\System32\imageres.dll|icon184"),
        Map("Action", "open_explorer", "Label", "Explorer", "Icon", A_WinDir . "\explorer.exe"),
        Map("Action", "terminal_here", "Label", "Terminal Here", "Icon", A_WinDir . "\System32\cmd.exe"),
        Map("Action", "triage_mode", "Label", "File Triage", "Icon", A_WinDir . "\System32\imageres.dll|icon54"),
        Map("Action", "quick_capture_screenshot", "Label", "Capture", "Icon", A_WinDir . "\System32\SnippingTool.exe"),
        Map("Action", "action_palette", "Label", "Actions", "Icon", A_WinDir . "\System32\imageres.dll|icon109")
    ]
)
Global UA_HC_State := 0

; Minimize-to-tray storage (HWNDs and tray-menu name mappings)
Global mwt_MaxWindows := 50
Global MWT_Stack := []            ; HWNDs in LIFO order; last element = most recently hidden
Global MWT_NameToHwnd := Map()    ; tray-item display name -> HWND
Global MWT_HwndToName := Map()    ; HWND -> tray-item display name

Tray := A_TrayMenu
Tray.Add()  ; Separator
Tray.Add("New Quick Note", (*) => CreateNewNote("", "", "", true))
Tray.Add()  ; Separator
Tray.Add("Unhide All Hidden Windows", MWT_RestoreAll)
Tray.Disable("Unhide All Hidden Windows")
Tray.Add("Hide Floater", UA_Floater_TrayToggle)
GitSyncTray := Menu()
GitSyncTray.Add("Status...", UA_GS_Show)
GitSyncTray.Add("Sync All Repositories", UA_GS_SyncAllFavorites)
GitSyncTray.Add("Sync Repository...", UA_GS_SyncRepository)
Tray.Add("Git Sync", GitSyncTray)
UA_MM_Init(Tray)
UA_Diag_Init()
UA_ECM_ShellInit()
UA_Diag_StartupStep("core")
UA_MM_AddMenuItem("Diagnostics...", UA_Diag_Show)
UA_MM_AddMenuItem("Archive settings...", UA_Archive_SettingsShow)
UA_MM_AddMenuItem("Smart Rename settings...", (*) => UA_SR_Open("settings"))
UA_MM_AddMenuItem("Unified Assist Settings...", UA_Settings_Show)
UA_MM_Register("Scroll Anywhere", true, 0, UA_ScrollAnywhere_Disable)
UA_SA_Init()
UA_MM_AddMenuItem("Scroll Anywhere options...", UA_SA_Show)
UA_MM_Register("Pie Launcher", UA_Pie_Config["Enabled"], UA_Pie_Enable, UA_Pie_Disable)
UA_MM_Register("Hot Corners", true, UA_HC_Enable, UA_HC_Disable)
UA_MM_Register("Floater", true, UA_Floater_Enable, UA_Floater_Disable)
UA_MM_Register("Window Dock", true, UA_WD_Enable, UA_WD_Disable)
UA_MM_AddMenuItem("Window Dock settings...", UA_WD_Settings)
UA_MM_AddMenuItem("Select window to pin...", UA_WD_Choose)
UA_MM_MapActions("Window Dock", "window_dock_toggle", "window_dock_choose", "window_dock_clear")
UA_MM_Register("Picture in Picture", true, UA_PiP_Enable, UA_PiP_Disable)
UA_MM_AddMenuItem("Picture in Picture options...", UA_PiP_ShowOptions)
UA_MM_MapActions("Picture in Picture", "pip_toggle")
UA_PiP_Init()
UA_MM_AddMenuItem("Edit Floater...", UA_Floater_ShowEditor)
UA_MM_AddMenuItem("Edit Hot Corners...", UA_HC_ShowEditor)
UA_MM_AddMenuItem("Edit Pie Menu...", UA_Pie_ShowEditor)
UA_MM_Register("Archive Files")
UA_MM_MapActions("Archive Files", "archive", "extract_here", "extract_folder")
UA_MM_Register("Action Palette")
UA_MM_Register("External Run")
UA_MM_AddMenuItem("External Run...", UA_ER_Show)
UA_ER_Init()
UA_Diag_StartupStep("registration and External Run")
UA_MM_Register("Action Chains", true, 0, UA_Chain_CancelAll)
UA_MM_AddMenuItem("Action Chains...", UA_Chain_ShowEditor)
UA_MM_AddMenuItem("Stop running Action Chain", UA_Chain_CancelAll)
UA_Chain_Init()
UA_Diag_StartupStep("chains")
UA_MM_Register("Automation", true, UA_Auto_Enable, UA_Auto_Disable)
Tray.Add("Recorder toolbar...", UA_Auto_OpenToolbar)
UA_MM_AddMenuItem("Automation...", (*) => UA_Auto_Show())
UA_MM_MapActions("Automation", "automation", "automation_record", "automation_play", "automation_stop", "automation_toolbar", "automation_pause")
UA_MM_Register("Quick Access Popup", true, UA_QAP_Enable, UA_QAP_Disable)
UA_MM_Register("Minimize To Tray", true, 0, MWT_RestoreAll)
UA_MM_Register("Clipboard Queue")
UA_MM_Register("File Triage Mode")
UA_MM_Register("Quick Capture Inbox", true, 0, UA_HideQuickNotes)
UA_MM_AddMenuItem("Quick Capture destination...", UA_QC_SettingsShow)
UA_MM_Register("Tree View")
UA_MM_Register("Shelf", true, UA_Shelf_Init, UA_Shelf_Hide)
UA_MM_Register("File Undo", true, UA_FileUndo_Init, UA_FileUndo_Hide)
UA_MM_AddMenuItem("File operation history...", (*) => UA_FileUndo_Show())
UA_MM_Register("Text Snippets", true, UA_TS_Enable, UA_TS_Disable)
UA_MM_AddMenuItem("Edit text snippets...", UA_TS_Show)
UA_MM_Register("Text Actions")
UA_MM_Register("Text Cleanup")
UA_MM_MapActions("Text Cleanup", "text_cleanup")
UA_MM_Register("Quick Lookup")
UA_MM_Register("GitHub Quick Issue", false, 0, UA_GH_Disable)
UA_MM_AddMenuItem("GitHub Quick Issue settings...", UA_GH_Settings)
UA_MM_Register("Git Sync", false, 0, UA_GS_Disable)
UA_MM_AddMenuItem("Git Sync status...", UA_GS_Show)
UA_MM_Register("Advanced Calculator")
UA_MM_Register("Folder Management")
UA_MM_Register("Window Management")
UA_MM_Register("Idle Mouse", true, UA_Idle_Enable, UA_Idle_Disable)
UA_MM_Register("Input Lock", true, UA_IL_Init, UA_IL_Disable)
UA_MM_Register("Local AI", true, UA_AI_Enable, UA_AI_Disable)
UA_MM_AddMenuItem("Local AI settings...", UA_AI_ShowSettings)
UA_MM_AddMenuItem("Idle Mouse options...", UA_Idle_Show)
UA_MM_AddMenuItem("Input Lock...", UA_IL_Show)
UA_MM_Register("Explorer Context Menu")
UA_MM_Register("Wheel Volume")
UA_MM_Register("Running Programs", true, 0, UA_Pause_SignalAll)
UA_MM_Register("Process Cleanup")
UA_MM_AddMenuItem("Process Cleanup...", UA_Cleanup_Show)
UA_MM_MapActions("Process Cleanup", "process_cleanup")
UA_MM_Register("Instant Switching", true, 0, UA_IS_Reset)
UA_MM_MapActions("Quick Capture Inbox", "new_note", "zoom_in_note", "zoom_out_note",
    "quick_capture", "scratchpad", "quick_capture_screenshot", "open_inbox",
    "quickadd_capture", "quickadd_native_picker", "obsidian_open_vault", "obsidian_open_last", "quickadd_open_archive")
UA_MM_MapActions("File Triage Mode", "triage_mode", "triage_ai", "triage_archive", "triage_delete", "triage_project", "triage_rename_later", "triage_skip", "triage_open_folder")
UA_MM_MapActions("Advanced Calculator", "calc", "advanced_calc")
UA_MM_MapActions("Window Management", "close_class", "window_last", "window_next",
    "window_previous", "window_next_monitor", "window_previous_monitor", "show_desktop", "task_view", "monitor_off", "modifier_recovery",
    "force_close_app", "resume_active_app", "restart_explorer", "resource_monitor")
UA_MM_MapActions("Minimize To Tray", "mwt_hide", "mwt_unhide_last", "mwt_hide_mouse")
UA_MM_MapActions("Tree View", "tree")
UA_MM_MapActions("Folder Management", "copy_file_info", "folder_templates", "compare_folders", "advanced_file_selection", "file_properties", "folder_sizes", "empty_folders", "duplicate_files", "file_checksum", "copy_file_content", "split_file", "join_file", "advanced_transfer", "link_pick", "link_paste", "link_inspect", "simplify_structure", "smart_rename", "rename_clean", "rename_simplify", "rename_translate", "rename_replace", "rename_csv", "rename_undo")
UA_MM_MapActions("Clipboard Queue", "queue_copy", "queue_cut", "queue_paste", "queue_clear", "clipboard_append")
UA_MM_MapActions("Action Palette", "action_palette")
UA_MM_MapActions("Quick Access Popup", "quick_access_popup")
UA_MM_MapActions("Pie Launcher", "pie_launcher")
UA_MM_MapActions("Shelf", "open_shelf", "shelf_show", "shelf_bubble", "shelf_add")
UA_MM_MapActions("File Undo", "file_undo", "file_undo_history")
UA_MM_MapActions("Text Snippets", "text_snippets")
UA_MM_MapActions("Text Actions", "text_actions", "text_upper", "text_lower", "text_title", "text_sentence", "text_whitespace",
    "text_markdown_inline", "text_markdown_code", "text_markdown_list", "text_saved_corrections", "text_spellcheck", "text_screen_spellcheck")
UA_MM_MapActions("Quick Lookup", "quick_lookup")
UA_MM_MapActions("GitHub Quick Issue", "github_quick_issue", "github_issue_browser")
UA_MM_MapActions("Git Sync", "git_sync", "git_sync_current", "git_sync_all", "git_sync_repo")
UA_MM_MapActions("Idle Mouse", "idle_mouse_toggle", "idle_mouse_options")
UA_MM_MapActions("Input Lock", "input_lock", "lock_keyboard", "lock_mouse", "lock_both")
UA_MM_MapActions("Running Programs", "running_programs", "suspend_active_app")
OnExit(UA_Pause_SignalAll)
OnMessage(0x218, UA_Pause_OnPower)
UA_MM_MapActions("Local AI", "local_ai_settings", "local_ai_refresh_models")
; Minimize-to-tray: ensure every hidden window is restored before the script exits.
OnExit(MWT_RestoreAllThenExit)
UA_Provider_Init()
UA_Diag_StartupStep("registration and providers")
UA_Auto_Init()
UA_Diag_StartupStep("automation")
UA_Pie_LoadConfig()
UA_Pie_Init()
UA_Diag_StartupStep("pie")
UA_HC_Init()
UA_Diag_StartupStep("corners")
UA_Shelf_Init()
UA_Diag_StartupStep("shelf")
UA_FileUndo_Init()
UA_Diag_StartupStep("undo")
UA_TS_Init()
UA_Diag_StartupStep("snippets")
UA_IL_Init()
UA_Idle_Init()
UA_Diag_StartupStep("input and idle")
UA_QAP_Init(Tray)
UA_Diag_StartupStep("QAP")
UA_Floater_Init()
UA_Diag_StartupStep("Floater")
if UA_ModuleEnabled("Window Dock")
    UA_WD_Enable()
UA_MM_FinalizeMenu()
UA_Floater_UpdateTrayMenu()
UA_Diag_StartupStep("dock and tray")
UA_Settings_Init()
UA_Diag_StartupStep("settings")
try UA_AI_Init()
catch as aiInitError {
    UA_AI_Config := UA_AI_DefaultConfig()
    UA_AI_ConfigError := aiInitError.Message
    UA_Diag_Record("Local AI", "Initialize", "Local AI initialization failed.")
}
UA_Diag_StartupStep("local AI")
UA_Diag_PerfRecord("Startup (ms)", UA_Diag_NowMs() - UA_StartupStarted)
SetTimer(UA_AI_CleanupStaleWorkDirs, -5000)
OnExit(UA_Archive_OnExit, -1)
return

; Keep the resume control available even while ordinary shortcuts are suspended.
#SuspendExempt True
ScrollLock::Suspend()
#SuspendExempt False

;=======================================================================
; All Shortcuts

; SCROLL LOCK - Toggle script suspension (enable/disable all hotkeys)
; PAUSE - Launch Calculator
; SHIFT + PAUSE - Open advanced multi-row calculator
; CTRL + SHIFT + RIGHT CLICK - Close active window by class
; XBUTTON2 - Alt+Tab window switcher
; XBUTTON1 - Open Windows Task View (Win+Tab)
; CTRL + XBUTTON2 - Activate Illustrator or open Windows Terminal
; CTRL + WIN + F12 - Run createEmptyRarFile.ahk script
; CTRL + WIN + H - Hide active window to tray (minimize to tray)
; CTRL + WIN + U - Restore the last window hidden to tray
; WIN + RIGHT CLICK - Send the window under the cursor to the tray
; WIN + A - Floating Quick Note (Simple Capture)
; WIN + SHIFT + A - Advanced Capture with screenshot
; WIN + C - Open native Obsidian QuickAdd chooser (replaces Windows Win+C when enabled)
; WIN + ALT + C - Append selected text to existing clipboard text
; WIN + ALT + J - Start file triage mode
; WIN + ALT + M - Toggle idle mouse movement
; WIN + ALT + L - Open Input Lock
; CTRL + ALT + SHIFT + F9/F10/F11 - Lock keyboard/mouse/both
; CTRL + ALT + F12 - Emergency input unlock (also when suspended)
; WIN + ALT + O - Open today's inbox
; WIN + ALT + T - Open Windows Terminal in the active Explorer/Desktop folder
; WIN + ALT + H - Hide all open Quick Notes
; WIN + ALT + SHIFT + H - Show all hidden Quick Notes
; WIN + S - Open Action Palette (replaces Windows Search while Unified Assist is active)
; WIN + WHEEL DOWN - Open pie launcher
; WIN + SHIFT + WHEEL - Cycle between running applications
; WIN + SHIFT + ALT + WHEEL - Cycle windows of the active application
; RIGHT CLICK (pie open) - Close pie menu
; CTRL + MIDDLE CLICK / WIN + ALT + SPACE - Open Quick Access Popup
; MIDDLE CLICK on empty taskbar area - Open Quick Access Popup
; Explorer/Dialog/Everything: CTRL + ALT + L - Open Column View
; SHIFT + ALT + ENTER - Create new sticky note
; ESC - Close active QuickNote window
; Notes only: CTRL + BACKSPACE - Delete previous word
; Notes only: CTRL + S - Save as Simple Capture Markdown and close
; Notes only: CTRL + SHIFT + S - Save via Obsidian QuickAdd choice
; Notes only: CTRL + (= / + / NumPadAdd) - Zoom in note text
; Notes only: CTRL + (- / NumPadSub) - Zoom out note text
; Notes only: MOUSE WHEEL - Scroll note text
; Explorer/Dialog: MIDDLE CLICK - Invoke the "Go to..." background context-menu item
; Explorer/Dialog: ALT + 1/2/3/4 - Switch Explorer view layouts
; Explorer/Dialog: ALT + G - Toggle Group By File Type
; Explorer/Dialog/Everything: WIN + SHIFT + U - Unpack folder contents
; Explorer/Dialog: Simplify Structure / Ungroup Levels via Win+K Action Palette (hotkey configurable)
; Explorer/Dialog/Everything/Desktop: WIN + SHIFT + Z - Archive selected files with WinRAR
; Explorer/Dialog/Everything/Desktop: WIN + SHIFT + E - Extract archives here
; Explorer/Dialog/Everything/Desktop: CTRL + WIN + SHIFT + E - Extract each archive to its own folder
; Explorer/Dialog/Everything: WIN + SHIFT + G - Create folder and move selected files
; Explorer/Dialog/Everything: CTRL + WIN + G - Move files to existing folder
; Explorer/Dialog/Everything: ALT + T - Show folder tree structure
; Explorer/Dialog/Everything: CTRL + ALT + C - Add selected files to copy queue
; Explorer/Dialog/Everything: CTRL + ALT + X - Add selected files to cut queue
; Explorer/Dialog/Everything: CTRL + ALT + V - Paste clipboard queue
; Explorer/Dialog/Everything: CTRL + ALT + ESC - Clear clipboard queue
; File Triage Mode: A Archive | D Delete | P Project | R Rename Later | S Skip | O Open Folder
; WIN + ALT + S - Toggle Shelf panel
; WIN + ALT + SHIFT + S - Shelf selected files from Explorer
; SHELF PANEL - drag and drop files onto it to shelve them
; Over a browser Picture-in-Picture window: F / MIDDLE CLICK - Toggle full-work-area view

;=======================================================================
; Shortcuts are defined and registered in Modules\settings.ahk.
; Change them from Tray > Settings > Unified Assist Settings.
