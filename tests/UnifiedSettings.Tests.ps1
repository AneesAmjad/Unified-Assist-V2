param(
    [string]$AhkPath = 'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe'
)
$ErrorActionPreference = 'Stop'
$repoPath = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$sourcePath = Join-Path $repoPath '1- Running'
$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('UnifiedAssist-settings-test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $testRoot
Copy-Item -LiteralPath (Join-Path $sourcePath 'Modules'), (Join-Path $sourcePath 'Lib') -Destination $testRoot -Recurse
$utf8 = [System.Text.UTF8Encoding]::new($false)

# Run the real code with an isolated data directory and a stub for Reload.
$sharedPath = Join-Path $testRoot 'Modules\sharedUtils.ahk'
$shared = [System.IO.File]::ReadAllText($sharedPath)
$shared = $shared.Replace('A_MyDocuments "\UnifiedAssist"', 'A_ScriptDir "\TestData"')
[System.IO.File]::WriteAllText($sharedPath, $shared, $utf8)
$settingsPath = Join-Path $testRoot 'Modules\settings.ahk'
$settings = [System.IO.File]::ReadAllText($settingsPath)
$settings = $settings.Replace('    Reload()', '    global UA_Settings_TestSaved := true')
[System.IO.File]::WriteAllText($settingsPath, $settings, $utf8)
# Count real catalogue builds in the isolated test copy, not production.
$actionPath = Join-Path $testRoot 'Modules\actionEngine.ahk'
$actionSource = [System.IO.File]::ReadAllText($actionPath)
$actionSource = "global UA_TestPaletteCatalogBuilds := 0`r`n" + $actionSource.Replace('UA_GetActions() {', "UA_GetActions() {`r`n    global UA_TestPaletteCatalogBuilds`r`n    UA_TestPaletteCatalogBuilds += 1")
[System.IO.File]::WriteAllText($actionPath, $actionSource, $utf8)
$main = [System.IO.File]::ReadAllText((Join-Path $sourcePath 'Unified-Assist-v2.ahk'))
$main = $main.Replace('#SingleInstance Force', '#SingleInstance Off')
$main = $main.Replace('Tray := A_TrayMenu', "UA_Settings_TestRun()`r`nExitApp()`r`nTray := A_TrayMenu")
$checks = @'

#Warn All, StdOut
UA_Settings_Assert(condition, description) {
    if !condition
        throw Error(description)
    FileAppend("PASS " description "`n", "*")
}

UA_Settings_TestRun() {
    global UA_Settings_Bindings, UA_Settings_Draft, UA_Settings_KeyList, UA_Settings_Input
    global UA_Settings_ModuleList, UA_Settings_ModuleNames, UA_Settings_Selection, UA_Settings_Gui
    global UA_Settings_Search, UA_Settings_KeyRows
    global UA_Settings_Ready, UA_Settings_TestSaved, UA_MM_ConfigFile, UA_MM_Modules, UA_QAP_Config
    global UA_MM_Menu, UA_MM_SettingsMenu
    try {
        ; Test the single settings location inside the isolated test directory.
        configProbeName := "ConfigLocationProbe.ini"
        DirCreate(A_ScriptDir "\Config")
        configProbeLegacy := A_ScriptDir "\Config\" configProbeName
        FileAppend("legacy", configProbeLegacy, "UTF-8")
        configProbeSaved := UA_GetConfigPath(configProbeName)
        UA_Settings_Assert(configProbeSaved = A_ScriptDir "\TestData\" configProbeName
            && DirExist(A_ScriptDir "\TestData") && !FileExist(configProbeSaved),
            "Settings resolve to the data directory without importing legacy files")
        FileAppend("saved", configProbeSaved, "UTF-8")
        UA_Settings_Assert(UA_GetConfigPath(configProbeName) = configProbeSaved
            && FileRead(configProbeSaved, "UTF-8") = "saved",
            "Existing saved settings remain unchanged")
        FileDelete(configProbeSaved)
        FileDelete(configProbeLegacy)
        DirDelete(A_ScriptDir "\Config")

        UA_QAP_Config := UA_QAP_DefaultConfig()
        longQapLabel := "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
        shortenedQapLabel := UA_QAP_TruncateLabel(longQapLabel)
        UA_Settings_Assert(StrLen(shortenedQapLabel) = 49
            && shortenedQapLabel = SubStr(longQapLabel, 1, 48) "…",
            "QAP truncates long labels to 49 visible characters")
        UA_Settings_Assert(UA_QAP_TruncateLabel("Normal name") = "Normal name",
            "QAP keeps short labels unchanged")
        numberedQapLabel := UA_QAP_TruncateLabel(longQapLabel, 49, " (2)")
        UA_Settings_Assert(StrLen(numberedQapLabel) = 49
            && SubStr(numberedQapLabel, -4) = " (2)",
            "QAP keeps duplicate-menu disambiguators inside the 49-character limit")
        UA_Settings_Assert(Trim(UA_QAP_PadLabel(longQapLabel)) = shortenedQapLabel,
            "QAP applies label truncation before its existing horizontal padding")
        ; Repository names are short in the picker but retain their full
        ; identities even when two owners have the same repository name.
        repoChoices := UA_GH_RepoChoices(["ownerB/Zeta", "ownerA/nomisFlow", "ownerB/AHK", "ownerA/AHK"])
        UA_Settings_Assert(repoChoices.names.Length = 4
            && repoChoices.names[1] = "AHK (ownerA)" && repoChoices.ids[1] = "ownerA/AHK"
            && repoChoices.names[2] = "AHK (ownerB)" && repoChoices.ids[2] = "ownerB/AHK"
            && repoChoices.names[3] = "nomisFlow" && repoChoices.ids[3] = "ownerA/nomisFlow"
            && repoChoices.names[4] = "Zeta" && repoChoices.ids[4] = "ownerB/Zeta",
            "Repository picker sorts short names and disambiguates duplicate owners")
        sampleIssue := Map("repo", "ownerA/AHK", "number", 42, "title", "Logo padding",
            "body", "Trim whitespace", "labels", ["bug", "area: themes"], "state", "open", "status", "Backlog")
        UA_Settings_Assert(UA_GHB_Matches(sampleIssue, "#42", "ownerA/AHK", "Open", "bug", "Backlog"),
            "Issue browser combines exact issue number, repo, state, label and status")
        UA_Settings_Assert(UA_GHB_Matches(sampleIssue, "logo whitespace", "", "All states", "All labels", "All statuses"),
            "Issue browser searches title and description together")
        UA_Settings_Assert(!UA_GHB_Matches(sampleIssue, "", "ownerB/AHK", "Open", "All labels", "All statuses")
            && !UA_GHB_Matches(sampleIssue, "", "", "Closed", "All labels", "All statuses")
            && !UA_GHB_Matches(sampleIssue, "", "", "Open", "feature", "All statuses"),
            "Issue browser filters do not conflate repositories or mismatched states and labels")
        UA_Settings_Define()
        ; New feature shortcuts are editable through the standard registry,
        ; but deliberately have no default global hotkeys.
        for featureId in ["quick_lookup", "text_actions", "github_issue_browser"] {
            foundFeature := false
            for featureBinding in UA_Settings_Bindings {
                if featureBinding["Id"] != featureId
                    continue
                UA_Settings_Assert(featureBinding["Default"] = ""
                    && !featureBinding["Fixed"] && featureBinding["Scope"] = "Global",
                    featureId " has an optional editable global shortcut")
                foundFeature := true
                break
            }
            UA_Settings_Assert(foundFeature, featureId " appears in shortcut settings")
        }
        ; Individual Text Actions are first-class editable bindings, not just
        ; entries in the Text Actions menu or Action Palette.
        for directId in ["text_upper", "text_lower", "text_title", "text_whitespace",
            "text_markdown_inline", "text_markdown_code", "text_markdown_list",
            "text_saved_corrections", "text_spellcheck"] {
            foundDirect := false
            for directBinding in UA_Settings_Bindings {
                if directBinding["Id"] != directId
                    continue
                UA_Settings_Assert(directBinding["Module"] = "Text Actions"
                    && directBinding["Scope"] = "Global"
                    && directBinding["Default"] = "" && !directBinding["Fixed"]
                    && IsObject(directBinding["Callback"]),
                    directId " is independently assignable, with no preset shortcut")
                foundDirect := true
                break
            }
            UA_Settings_Assert(foundDirect, directId " appears in shortcut settings")
        }
        UA_Settings_Assert(UA_Settings_ActionShortcut("text_spellcheck", "", Map("text_spellcheck", "Win+Alt+G"))
            = "Win+Alt+G", "Direct spelling shortcut label follows the shared registry")
        paletteChords := UA_AP_BuildChordLabels("Win+W", Map("N Q", Map("Id", "capture"),
            "F A O", Map("Id", "triage_ai"), "Z X", Map("Id", "custom_palette", "Custom", true)),
            Map("custom_palette", Map("type", "ua_action", "action", "triage_ai")))
        UA_Settings_Assert(UA_AP_ActionChord("quick_capture", paletteChords) = "N Q",
            "Palette chord uses shared action alias without the leader")
        UA_Settings_Assert(UA_AP_ActionChord("triage_ai", paletteChords) = "F A O / Z X"
            && UA_AP_PrimaryChord(UA_AP_ActionChord("triage_ai", paletteChords)) = "F A O",
            "Palette displays one compact sequence while retaining alternate chords for search")
        UA_Settings_Assert(UA_AP_ActionChord("text_upper", paletteChords) = "", "Unassigned chord stays blank")
        UA_Settings_Assert(UA_AP_BuildChordLabels("", Map(), Map()).Count = 0, "Unassigned leader hides chord labels")
        guideTestPosition := UA_Chord_GuidePosition([-1920, 0, 0, 1040], 600, 300, 16)
        UA_Settings_Assert(guideTestPosition[1] = -616 && guideTestPosition[2] = 724,
            "Guide stays within a negative-coordinate secondary monitor")
        UA_Settings_Assert(UA_Settings_ActionShortcut("text_actions", "", Map("text_actions", "Win+Alt+K"))
            = "Win+Alt+K", "Text Actions shortcut label follows the shared registry")
        UA_Settings_Assert(UA_Settings_ActionShortcut("quick_lookup", "", Map("quick_lookup", "Win+Alt+L"))
            = "Win+Alt+L", "Quick Lookup shortcut label follows the shared registry")
        for b in UA_Settings_Bindings
            if b["Module"] != "" && !UA_MM_Modules.Has(b["Module"])
                UA_MM_Register(b["Module"])
        UA_Settings_TestPaletteCache()
        ; Root tray should expose only module toggles under Modules and
        ; the registered editors and diagnostics under Settings.
        rootMenu := Menu()
        UA_MM_Init(rootMenu)
        UA_MM_AddMenuItem("Diagnostics...", (*) => 0)
        UA_MM_AddMenuItem("Unified Assist Settings...", (*) => 0)
        UA_MM_AddMenuItem("Edit Fixture...", (*) => 0)
        UA_MM_FinalizeMenu()
        UA_Settings_Assert(rootMenu.GetName(1) = "Modules"
            && rootMenu.GetName(2) = "Settings",
            "Tray exposes Modules and Settings as separate root submenus")
        UA_Settings_Assert(UA_MM_Menu.GetName(1) = "Enable All"
            && UA_MM_Menu.GetName(2) = "Disable All"
            && UA_MM_Menu.GetName(4) != "Diagnostics...",
            "Modules submenu contains only feature toggles")
        UA_Settings_Assert(UA_MM_SettingsMenu.GetName(1) = "Unified Assist Settings..."
            && UA_MM_SettingsMenu.GetName(2) = "Diagnostics..."
            && UA_MM_SettingsMenu.GetName(4) = "Edit Fixture...",
            "Settings submenu owns main settings, diagnostics and editors")
        ; Standard native input/table edges should be recolored using the
        ; existing theme border renderer rather than bright Windows edges.
        borderWindow := Gui()
        Theme.ApplyWindow(borderWindow)
        borderEdit := borderWindow.Add("Edit", "w180 h25 +E0x200")
        borderTable := borderWindow.Add("ListView", "w180 h75 +E0x200", ["Name"])
        borderWindow.Show("Hide")
        Theme.ApplyControls(borderWindow)
        for borderCtrl in [borderEdit, borderTable] {
            borderStyle := DllCall("GetWindowLongPtr", "Ptr", borderCtrl.Hwnd, "Int", -16, "Ptr")
            borderExStyle := DllCall("GetWindowLongPtr", "Ptr", borderCtrl.Hwnd, "Int", -20, "Ptr")
            UA_Settings_Assert((borderStyle & 0x00800000) != 0
                && (borderExStyle & 0x00000200) = 0,
                "Shared theme replaces bright client edge for " borderCtrl.Type)
        }
        borderWindow.Destroy()
        UA_Settings_Assert(UA_Settings_FindConflicts(Map(), UA_Settings_States()).Length = 0, "Existing defaults have no conflicts")
        for pipId, pipKey in Map("pip_toggle", "f", "pip_toggle_mouse", "MButton") {
            foundPip := false
            for pipBinding in UA_Settings_Bindings {
                if pipBinding["Id"] != pipId
                    continue
                UA_Settings_Assert(pipBinding["Module"] = "Picture in Picture"
                    && pipBinding["Scope"] = "PiP"
                    && pipBinding["Default"] = pipKey && !pipBinding["Fixed"]
                    && IsObject(pipBinding["Callback"]),
                    pipId " toggles PiP full screen in its hover scope")
                foundPip := true
                break
            }
            UA_Settings_Assert(foundPip, pipId " appears in shortcut settings")
        }
        UA_Settings_Assert(!UA_Settings_Overlap("PiP", "Triage")
            && !UA_Settings_Overlap("PiP", "Taskbar") && !UA_Settings_Overlap("PiP", "Tray sound")
            && UA_Settings_Overlap("PiP", "Global") && UA_Settings_Overlap("PiP", "PiP"),
            "PiP hover shortcuts coexist with window and cursor contexts but not global duplicates")
        UA_Settings_Assert(UA_Settings_ActionShortcut("pip_toggle", "",
            Map("pip_toggle", "F (PiP)", "pip_toggle_mouse", "Middle mouse (PiP)")) = "F (PiP) / Middle mouse (PiP)",
            "PiP action label shows both hover shortcuts")
        UA_Settings_Assert(UA_Settings_ActionShortcut("quickadd_native_picker") = "Win+C", "Native QuickAdd shortcut is Win+C")
        UA_Settings_Assert(UA_Settings_Parse("Win+Alt+P") = "!#P", "Readable modifiers normalize")
        UA_Settings_Assert(UA_Settings_Canonical("#!p") = UA_Settings_Canonical("Win+Alt+P"), "Modifier order and key case do not hide conflicts")
        UA_Settings_Assert(UA_Settings_Canonical("Escape") = UA_Settings_Canonical("Esc"), "Key aliases match")
        UA_Settings_Assert(UA_Settings_Canonical("Enter") != UA_Settings_Canonical("NumpadEnter"), "Numpad Enter remains distinct")
        rejected := false
        try UA_Settings_Parse("Ctrl+NotARealKey")
        catch
            rejected := true
        UA_Settings_Assert(rejected, "Invalid keys are rejected")
        for b in UA_Settings_Bindings
            UA_Settings_Assert(UA_Settings_Canonical(b["Key"]) = UA_Settings_Canonical(UA_Settings_Pretty(b["Key"])), "Shortcut round-trip: " b["Id"])
        states := UA_Settings_States()
        UA_Settings_Assert(UA_Settings_FindConflicts(Map("shelf_toggle", "^!#p"), states).Length > 0, "Global duplicate is detected")
        states["Running Programs"] := false
        UA_Settings_Assert(UA_Settings_FindConflicts(Map("shelf_toggle", "^!#p"), states).Length = 0, "Disabled module does not conflict")
        states["Running Programs"] := true
        UA_Settings_Assert(UA_Settings_FindConflicts(Map("note_save", "^!c"), states).Length = 0, "Separate Notes and Explorer contexts can share keys")
        UA_Settings_Assert(UA_Settings_FindConflicts(Map("shelf_toggle", "ScrollLock"), states).Length > 0, "Reserved controls participate in checks")
        UA_Settings_Assert(UA_Settings_FindConflicts(Map("new_note", "a"), states).Length > 0, "Triage controls participate in checks")
        UA_Settings_Assert(UA_Settings_FindConflicts(Map("note_escape", "ScrollLock"), states).Length > 0, "Pass-through shortcuts cannot bypass reserved controls")
        UA_Settings_Assert(UA_Settings_FindConflicts(Map("note_save", "^!#p"), states).Length > 0, "Global and window-specific shortcuts overlap")
        UA_Settings_Bindings := []
        UA_Settings_Init()
        registered := 0
        for b in UA_Settings_Bindings
            if !b["Fixed"] && b["Key"] != "" {
                UA_Settings_Assert(b["Registered"] = b["Key"], "Runtime registration: " b["Id"])
                registered++
            }
        UA_Settings_Assert(registered > 50, "All editable shortcuts register")
        rejected := false
        qap := UA_QAP_DefaultConfig()
        qap["settings"]["keyboardHotkey"] := "^!#p"
        try UA_Settings_CheckQAP(qap)
        catch
            rejected := true
        UA_Settings_Assert(rejected, "Popup reload rejects conflicts")
        qap["settings"]["keyboardHotkey"] := "^!F11"
        UA_QAP_Config := qap
        UA_Settings_SyncQAP()
        for b in UA_Settings_Bindings
            if b["Id"] = "qap_keyboard"
                UA_Settings_Assert(b["Registered"] = "^!F11", "Popup reload rebinds the shortcut")
        ; Exercise a real registered shortcut, not just its saved INI value.
        ; Replace only the test callback so no external GitHub call is made.
        githubBinding := 0
        for entry in UA_Settings_Bindings
            if entry["Id"] = "github_quick_issue"
                githubBinding := entry
        UA_Settings_Assert(IsObject(githubBinding), "GitHub capture has a registry binding")
        captureCalls := Map("count", 0)
        originalCallback := githubBinding["Callback"]
        githubBinding["Callback"] := (*) => captureCalls["count"]++
        UA_Settings_Show()
        UA_Settings_TestSaved := false
        UA_Settings_Draft["github_quick_issue"] := "^!F24"
        UA_Settings_Save()
        UA_Settings_Assert(!UA_Settings_TestSaved && !IsObject(UA_Settings_Gui)
            && githubBinding["Registered"] = "^!F24"
            && IniRead(UA_MM_ConfigFile, "Hotkeys", "github_quick_issue") = "^!F24",
            "Shortcut-only save persists and activates the binding without reload")
        ; SendEvent at a higher input level can exercise the AHK keyboard hook.
        previousSendLevel := A_SendLevel
        SendLevel(1)
        SendEvent("^!{F24}")
        SendLevel(previousSendLevel)
        Sleep(200)
        UA_Settings_Assert(captureCalls["count"] = 1, "Saved shortcut dispatches its callback")
        UA_Settings_Show()
        UA_Settings_Draft["github_quick_issue"] := ""
        UA_Settings_Save()
        UA_Settings_Assert(githubBinding["Registered"] = "" && githubBinding["Key"] = "",
            "Clearing a shortcut disables the live binding")
        githubBinding["Callback"] := originalCallback
        UA_Settings_Show()
        tabsControl := UA_Settings_Gui["SettingsTabs"]
        UA_Settings_Assert(tabsControl.Value = 1, "Settings opens with Modules selected in native Tab3")
        statusStyle := DllCall("GetWindowLongPtr", "Ptr", UA_Settings_Status.Hwnd, "Int", -16, "Ptr")
        UA_Settings_Assert((statusStyle & 0x00200000) = 0,
            "Conflict status Edit does not create a vertical scrollbar")
        tabCtrlParent := DllCall("GetParent", "Ptr", UA_Settings_KeyList.Hwnd, "Ptr")
        UA_Settings_Assert(tabCtrlParent != 0 && tabCtrlParent != UA_Settings_Gui.Hwnd,
            "Tab3 child controls are parented to its internal dialog")
        tabsControl.Value := 2
        UA_Settings_Assert(tabsControl.Value = 2, "Native Tab3 can select Shortcuts")
        tabsControl.Value := 3
        UA_Settings_Assert(tabsControl.Value = 3, "Native Tab3 can select Module options")
        tabsControl.Value := 1
        UA_Settings_Assert(UA_Settings_ModuleList.GetCount() = UA_MM_Modules.Count, "Settings lists every module")
        UA_Settings_Assert(UA_Settings_Gui["SettingsShortcutFilter"].Value = 1
            && UA_Settings_KeyList.GetCount() < UA_Settings_Bindings.Length, "Recommended filter hides module-local controls by default")
        UA_Settings_Assert(UA_Settings_KeyList.GetText(1, 1) = "Chord leader", "Leader is pinned at the top")
        for bindingIndex in UA_Settings_KeyRows
            UA_Settings_Assert(!UA_Settings_IsModuleLocal(UA_Settings_Bindings[bindingIndex]), "Recommended list excludes module-local binding")
        UA_Settings_Gui["SettingsShortcutFilter"].Choose(4)
        UA_Settings_FilterChanged()
        for bindingIndex in UA_Settings_KeyRows
            UA_Settings_Assert(UA_Settings_IsModuleLocal(UA_Settings_Bindings[bindingIndex]), "Module-specific filter shows only local or intrinsic controls")
        UA_Settings_Gui["SettingsShortcutFilter"].Choose(5)
        UA_Settings_FilterChanged()
        UA_Settings_Assert(UA_Settings_KeyList.GetCount() = UA_Settings_Bindings.Length, "All actions lists every shortcut")
        UA_Settings_Gui["SettingsShortcutFilter"].Choose(1)
        UA_Settings_FilterChanged()
        UA_Settings_Assert(UA_Settings_Selection > 0 && UA_Settings_Input.Enabled,
            "Shortcut editor selects an editable action when settings opens")
        ; Filtered rows must resolve back to the original binding before editing.
        UA_Settings_Search.Value := "Win+S"
        UA_Settings_FilterChanged()
        UA_Settings_Assert(UA_Settings_KeyList.GetCount() = 1
            && UA_Settings_Bindings[UA_Settings_KeyRows[1]]["Id"] = "palette"
            && !UA_Settings_Bindings[UA_Settings_KeyRows[1]]["Fixed"],
            "Action Palette shortcut is searchable and editable")
        UA_Settings_KeyList.Modify(1, "Select Focus Vis")
        UA_Settings_FocusRow(UA_Settings_KeyList, 1)
        UA_Settings_Assert(UA_Settings_Input.Enabled
            && UA_Settings_Selection = UA_Settings_KeyRows[1],
            "Focus on a shortcut row enables the editor")
        UA_Settings_Select(UA_Settings_KeyList, 1, true)
        UA_Settings_Input.Value := "Ctrl+Alt+F21"
        UA_Settings_SetKey()
        UA_Settings_Assert(UA_Settings_Draft["palette"] = "^!F21", "Filtered Action Palette edit targets its binding")
        UA_Settings_ClearSearch()
        for index, b in UA_Settings_Bindings
            if b["Id"] = "palette"
                UA_Settings_Selection := index
        UA_Settings_DefaultKey()
        UA_Settings_Assert(UA_Settings_Draft["palette"] = "#s", "Action Palette restores Win+S")
        UA_Settings_Search.Value := "Open Quick Note"
        UA_Settings_FilterChanged()
        UA_Settings_Assert(UA_Settings_KeyList.GetCount() = 1
            && UA_Settings_Bindings[UA_Settings_KeyRows[1]]["Id"] = "capture"
            && !UA_Settings_Bindings[UA_Settings_KeyRows[1]]["Fixed"],
            "Quick Note shortcut is searchable and editable")
        UA_Settings_KeyList.Modify(1, "Select Focus Vis")
        UA_Settings_Select(UA_Settings_KeyList, 1, true)
        UA_Settings_Input.Value := "Ctrl+Alt+F20"
        UA_Settings_SetKey()
        UA_Settings_Assert(UA_Settings_Draft["capture"] = "^!F20", "Filtered Quick Note edit targets its binding")
        UA_Settings_ClearSearch()
        for index, b in UA_Settings_Bindings
            if b["Id"] = "capture"
                UA_Settings_Selection := index
        UA_Settings_DefaultKey()
        UA_Settings_Assert(UA_Settings_Draft["capture"] = "#a", "Quick Note restores Win+A")
        UA_Settings_Gui["SettingsShortcutFilter"].Choose(5)
        UA_Settings_FilterChanged()
        UA_Settings_Assert(UA_Settings_KeyList.GetCount() = UA_Settings_Bindings.Length, "All actions restores all rows")
        UA_Settings_Assert(UA_Settings_CheckDraft(), "Window reports conflict-free defaults")
        IniWrite("preserved", UA_MM_ConfigFile, "Unrelated", "Sentinel")
        before := FileRead(UA_MM_ConfigFile)
        for index, b in UA_Settings_Bindings
            if b["Id"] = "shelf_toggle"
                UA_Settings_Selection := index
        UA_Settings_Input.Value := "Ctrl+NotARealKey"
        UA_Settings_TestSaved := false
        UA_Settings_Save()
        UA_Settings_Assert(!UA_Settings_TestSaved && FileRead(UA_MM_ConfigFile) = before, "Invalid pending input prevents saving")
        UA_Settings_Input.Value := "Ctrl+Alt+Win+P"
        UA_Settings_Save()
        UA_Settings_Assert(!UA_Settings_TestSaved && FileRead(UA_MM_ConfigFile) = before, "Conflicts prevent saving")
        UA_Settings_Input.Value := "Ctrl+Alt+F10"
        UA_Settings_SetKey()
        UA_Settings_Assert(UA_Settings_CheckDraft(), "Conflict can be resolved")
        for index, name in UA_Settings_ModuleNames
            if name = "Archive Files"
                UA_Settings_ModuleList.Modify(index, "-Check")
        UA_Settings_Save()
        UA_Settings_Assert(UA_Settings_TestSaved, "Valid settings trigger reload")
        UA_Settings_Assert(IniRead(UA_MM_ConfigFile, "Hotkeys", "shelf_toggle") = "^!F10", "Shortcut is persisted")
        UA_Settings_Assert(IniRead(UA_MM_ConfigFile, "Modules", "Archive Files") = "0", "Module state is persisted")
        UA_Settings_Assert(IniRead(UA_MM_ConfigFile, "Unrelated", "Sentinel") = "preserved", "Unrelated INI sections are preserved")
        UA_Settings_ClearKey()
        UA_Settings_Save()
        UA_Settings_Assert(IniRead(UA_MM_ConfigFile, "Hotkeys", "shelf_toggle", "unexpected") = "", "Cleared shortcut persists as unbound")
        UA_Settings_DefaultKey()
        UA_Settings_Assert(UA_Settings_Canonical(UA_Settings_Draft["shelf_toggle"]) = UA_Settings_Canonical("#!s"), "Restore selected default")
        UA_Settings_RestoreKeys()
        UA_Settings_Assert(UA_Settings_CheckDraft(), "Restore all defaults")
        DllCall("RedrawWindow", "Ptr", UA_Settings_Gui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
        Sleep(250)
        token := Gdip_Startup()
        bitmap := Gdip_BitmapFromHWND(UA_Settings_Gui.Hwnd)
        Gdip_SaveBitmapToFile(bitmap, A_ScriptDir "\settings-preview.png")
        Gdip_DisposeImage(bitmap)
        WinGetPos(&sx, &sy, &sw, &sh, "ahk_id " UA_Settings_Gui.Hwnd)
        bitmap := Gdip_BitmapFromScreen(sx "|" sy "|" sw "|" sh)
        Gdip_SaveBitmapToFile(bitmap, A_ScriptDir "\settings-screen.png")
        Gdip_DisposeImage(bitmap)
        tabsControl.Value := 2
        UA_Settings_KeyList.Modify(3, "Select Focus Vis")
        UA_Settings_Select(UA_Settings_KeyList, 3, true)
        DllCall("RedrawWindow", "Ptr", UA_Settings_Gui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
        bitmap := Gdip_BitmapFromHWND(UA_Settings_Gui.Hwnd)
        Gdip_SaveBitmapToFile(bitmap, A_ScriptDir "\shortcuts-preview.png")
        Gdip_DisposeImage(bitmap)
        tabsControl.Value := 3
        DllCall("RedrawWindow", "Ptr", UA_Settings_Gui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
        bitmap := Gdip_BitmapFromHWND(UA_Settings_Gui.Hwnd)
        Gdip_SaveBitmapToFile(bitmap, A_ScriptDir "\options-preview.png")
        Gdip_DisposeImage(bitmap)
        Gdip_Shutdown(token)
        UA_Settings_Close()
        UA_Settings_Assert(!IsObject(UA_Settings_Gui), "Cancel closes the settings window")
        UA_Settings_Assert(!IsObject(UA_Settings_Input) && !IsObject(UA_Settings_KeyList)
            && !IsObject(UA_Settings_Search) && !IsObject(UA_Settings_ModuleList)
            && !IsObject(UA_Settings_Status), "Closing settings clears child control references")
        UA_Settings_RefreshList()
        UA_Settings_Assert(true, "Late shortcut refresh after close safely no-ops")
        UA_Settings_TestChords()
        UA_Settings_TestUnifiedDraft()
        UA_Settings_TestUnifiedRollback()
        UA_Settings_TestAppExclusions()
        UA_Settings_TestKeyboardRecorder()
        FileAppend("ALL SETTINGS CHECKS PASSED`n", "*")
    } catch as err {
        FileAppend("FAIL " err.Message " at " err.File ":" err.Line "`n" err.Stack "`n", "*")
        ExitApp(1)
    }
}

; Exercise the real palette index and ListView with isolated, inert data.
UA_Settings_PaletteFind(matches, actionKey) {
    for apMatch in matches
        if apMatch.Get("action", "") = actionKey
            return apMatch
    return 0
}

UA_Settings_TestPaletteCache() {
    global UA_TestPaletteCatalogBuilds, UA_AP_SourceCache, UA_ClipQueue, UA_Providers, UA_Provider_Cache
    global UA_AP_Context, UA_AP_FilteredActions, ogcUA_AP_List
    apOldCache := UA_AP_SourceCache, apOldEntries := UA_ER_State.Entries, apOldQueue := UA_ClipQueue
    apOldProviders := UA_Providers, apOldProviderCache := UA_Provider_Cache
    apOldContext := UA_AP_Context, apOldFiltered := UA_AP_FilteredActions, apOldList := ogcUA_AP_List
    apGui := 0
    try {
        apScriptKey := "external_run_palette_fixture"
        apScript := Map("id", apScriptKey, "label", "Palette fixture", "path", A_ScriptFullPath,
            "bundled", false, "enabled", true, "runner", "", "workingDir", "", "context", "global")
        UA_ER_State.Entries := Map(apScriptKey, apScript)
        UA_ClipQueue := [{path: A_ScriptFullPath, mode: "copy"}]
        UA_Providers := UA_Providers.Clone()
        UA_Provider_Register("clipboard_queue", UA_Provider_ClipboardQueue, 0)
        UA_AP_SourceCache := Map()
        apChords := UA_AP_BuildChordLabels("Win+W", Map("N Q", Map("Id", "capture"),
            "Z X", Map("Id", "custom_palette", "Custom", true)),
            Map("custom_palette", Map("type", "ua_action", "action", "quick_capture")))
        apContext := Map("uaContext", "global", "chordLabels", apChords)
        UA_TestPaletteCatalogBuilds := 0
        apAll := UA_AP_SearchItems("", apContext)
        UA_Settings_Assert(UA_TestPaletteCatalogBuilds = 1 && apAll.Length > 0, "One action catalogue build per palette opening")
        UA_Settings_Assert(!IsObject(UA_Settings_PaletteFind(apAll, "tree")), "Explorer-specific actions stay hidden in global context")
        for apQuery in ["q", "qui", "QUICK NOTE", "Win+A", "N Q", "Z X", "@actions Z X"] {
            apFound := UA_Settings_PaletteFind(UA_AP_SearchItems(apQuery, apContext), "quick_capture")
            UA_Settings_Assert(IsObject(apFound) && apFound["chord"] = "N Q" && apFound["shortcut"] = "Win+A",
                "Palette retains action, direct shortcut and primary/alternate chord search: " apQuery)
        }
        UA_Settings_Assert(UA_AP_SearchItems("no-such-palette-action-xyz", apContext).Length = 0
            && UA_AP_SearchItems("", apContext).Length = apAll.Length, "No-match and backspace restore the same index")
        apAliases := UA_AP_SearchItems("@sc", apContext)
        UA_Settings_Assert(apAliases.Length = 1 && apAliases[1]["alias"] = "scripts", "Partial @ alias still navigates sources")
        apScripts := UA_AP_SearchItems("@scripts fixture", apContext)
        UA_Settings_Assert(apScripts.Length = 1 && apScripts[1]["action"] = apScriptKey, "@scripts reuses the index and shows only external scripts")
        SplitPath(A_ScriptFullPath, &apFileName)
        apQueue := UA_AP_SearchItems("@queue " apFileName, apContext)
        UA_Settings_Assert(apQueue.Length = 1 && apQueue[1]["target"] = A_ScriptFullPath
            && UA_AP_SearchItems("@queue missing-file-xyz", apContext).Length = 0, "@queue provider retains filtering and target")
        ; Exercise the real ListView update, including hidden row identities used
        ; after sorting, before checking that repeated queries did no catalogue work.
        apGui := Gui()
        ogcUA_AP_List := apGui.Add("ListView", "w400 h200 -Multi", ["Action", "Shortcut", "Chord", "ID"])
        UA_AP_Context := apContext
        UA_AP_Refresh("quick note")
        UA_Settings_Assert(ogcUA_AP_List.GetCount() = UA_AP_FilteredActions.Length && UA_AP_FilteredActions.Length > 0,
            "Palette refresh displays all matching rows")
        ogcUA_AP_List.ModifyCol(1, "SortDesc")
        Loop ogcUA_AP_List.GetCount() {
            apRowId := Integer(ogcUA_AP_List.GetText(A_Index, 4))
            UA_Settings_Assert(ogcUA_AP_List.GetText(A_Index, 1) = UA_AP_FilteredActions[apRowId]["label"],
                "Sorted row retains the correct dispatch identity")
        }
        UA_AP_Refresh("no-such-palette-action-xyz")
        UA_Settings_Assert(UA_AP_FilteredActions.Length = 0 && ogcUA_AP_List.GetCount() = 1
            && ogcUA_AP_List.GetText(1, 1) = "(No matching actions)", "Empty search results retain placeholder")
        UA_Settings_Assert(UA_TestPaletteCatalogBuilds = 1, "Typing, backspace, aliases, sources and redraw never rebuild the catalogue")
        apScript["enabled"] := false
        UA_ClipQueue := []
        UA_Settings_Assert(!UA_Action_Availability(apScriptKey, apContext)["available"],
            "Live execution availability rejects a script disabled after indexing")
        UA_AP_SourceCache := Map() ; the next palette opening uses a fresh context
        UA_TestPaletteCatalogBuilds := 0
        apContext := Map("uaContext", "explorer", "chordLabels", Map("capture", "Z P"))
        apAll := UA_AP_SearchItems("", apContext)
        apCapture := UA_Settings_PaletteFind(apAll, "quick_capture")
        UA_Settings_Assert(UA_TestPaletteCatalogBuilds = 1 && IsObject(UA_Settings_PaletteFind(apAll, "tree"))
            && !IsObject(UA_Settings_PaletteFind(apAll, "queue_clear"))
            && apCapture["chord"] = "Z P" && UA_AP_SearchItems("@scripts", apContext).Length = 0,
            "Reopening refreshes context, chord labels and external script availability")
    } finally {
        if IsObject(apGui)
            apGui.Destroy()
        UA_AP_Context := apOldContext, UA_AP_FilteredActions := apOldFiltered, ogcUA_AP_List := apOldList
        UA_AP_SourceCache := apOldCache, UA_ER_State.Entries := apOldEntries, UA_ClipQueue := apOldQueue
        UA_Providers := apOldProviders, UA_Provider_Cache := apOldProviderCache
    }
}

; Use the isolated test directory and real registry/input hook. No external
; apps, files or destructive actions are invoked.
UA_Settings_TestChords() {
    global UA_Chord_Config, UA_Chord_Session, UA_Settings_Bindings
    UA_Settings_Assert(UA_Chord_Parse(" t  u ") = "T U" && UA_Chord_Parse("9") = "9", "Chord sequences normalize")
    rejected := false
    UA_Settings_Assert(UA_Chord_Parse(" t  s  p ") = "T S P", "Three-key chords normalize")
    try UA_Chord_Parse("T U X Y")
    catch
        rejected := true
    UA_Settings_Assert(rejected, "Chord length is bounded")
    rejected := false
    try UA_Chord_ValidateLeader("j")
    catch
        rejected := true
    UA_Settings_Assert(rejected && UA_Chord_FindBinding("chord_leader")["Default"] = "#w", "Chord leader defaults to Win+W and requires modifiers")
    cleanupDefaults := UA_Chord_CleanupDefaults()
    factoryConfig := UA_Chord_DefaultConfig()
    UA_Chord_Validate(factoryConfig)
    for cleanupId, cleanupSequence in cleanupDefaults {
        cleanupBinding := UA_Chord_FindBinding(cleanupId)
        UA_Settings_Assert(IsObject(cleanupBinding) && cleanupBinding["Default"] = ""
            && factoryConfig["chords"][cleanupId] = cleanupSequence, "Cleanup chord default has no direct hotkey")
    }
    legacyConfig := Map("chords", Map("text_cleanup", "T C", "text_upper", "T G X"), "custom", Map())
    UA_Settings_Assert(UA_Chord_AddCleanupDefaults(legacyConfig), "Existing chord configuration upgraded")
    UA_Settings_Assert(legacyConfig["chords"]["text_upper"] = "T G X"
        && legacyConfig["chords"]["text_cleanup"] = "T C"
        && !legacyConfig["chords"].Has(UA_TC_PresetActionKey("AI-ready Logs"))
        && legacyConfig["chords"][UA_TC_PresetActionKey("Privacy Masking")] = "T P",
        "Migration preserves existing prefix conflicts and editor chord")
    legacyConfig["chords"].Delete(UA_TC_PresetActionKey("Privacy Masking"))
    UA_Settings_Assert(!UA_Chord_AddCleanupDefaults(legacyConfig)
        && !legacyConfig["chords"].Has(UA_TC_PresetActionKey("Privacy Masking")), "Cleared chords do not reappear")
    for expandedId, expandedSequence in UA_Chord_ExpandedDefaults() {
        expandedBinding := UA_Chord_FindBinding(expandedId)
        UA_Settings_Assert(IsObject(expandedBinding) && factoryConfig["chords"][expandedId] = expandedSequence,
            "Expanded chord resolves to a registered action: " expandedId)
    }
    expandedLegacy := Map("chords", Map("text_upper", "F A", "text_lower", "T K C", "calculator", "Q X"), "custom", Map())
    UA_Settings_Assert(UA_Chord_AddExpandedDefaults(expandedLegacy), "Expanded defaults migrate once")
    UA_Chord_Validate(expandedLegacy)
    UA_Settings_Assert(expandedLegacy["chords"]["calculator"] = "Q X"
        && !expandedLegacy["chords"].Has("triage_ai") && !expandedLegacy["chords"].Has("text_markdown_code")
        && expandedLegacy["chords"]["local_ai_settings"] = "I S", "Expanded migration preserves existing IDs, exact collisions and prefixes")
    expandedLegacy["chords"].Delete("local_ai_settings")
    UA_Settings_Assert(!UA_Chord_AddExpandedDefaults(expandedLegacy) && !expandedLegacy["chords"].Has("local_ai_settings"),
        "Cleared expanded chords do not return")
    legacyQap := Map("items", [Map("type", "ua_action", "label", "Existing", "action", "text_cleanup")])
    UA_Settings_Assert(UA_QAP_AddCleanupPresets(legacyQap) && legacyQap["items"].Length = 2
        && legacyQap["items"][1]["label"] = "Existing"
        && legacyQap["items"][2]["provider"] = "text_cleanup_presets"
        && legacyQap["items"][2]["limit"] = 0, "QAP upgrade preserves existing entries and includes all presets")
    UA_Settings_Assert(!UA_QAP_AddCleanupPresets(legacyQap), "QAP migration runs only once")
    originalConfig := UA_Item_Clone(UA_Chord_Config)
    fixtureGui := Gui(, "Chord test fixture")
    fixtureEdit := fixtureGui.AddEdit("w300")
    fixtureGui.Show()
    WinWaitActive("ahk_id " fixtureGui.Hwnd, , 2)
    fixtureEdit.Focus()
    fixtureExe := WinGetProcessName("ahk_id " fixtureGui.Hwnd)
    candidate := Map("chords", Map("custom_global", "Z X", "custom_app", "Z X", "custom_three", "Z Y P"),
        "custom", Map("custom_global", Map("type", "text", "text", "GLOBAL", "label", "Global text"),
            "custom_app", Map("type", "text", "text", "APP", "label", "Application text", "exe", fixtureExe),
            "custom_three", Map("type", "text", "text", "THREE", "label", "Three-key text")))
    leader := UA_Chord_FindBinding("chord_leader")
    try {
        UA_Chord_CommitSettings(candidate, Map(), UA_Settings_States(), UA_PS_AllowBypass())
        UA_Settings_Assert(UA_Chord_Candidates()["Z X"]["Id"] = "custom_app", "Application chord overrides global fallback")
        conflictConfig := UA_Item_Clone(candidate)
        conflictConfig["chords"]["custom_global"] := "Z"
        rejected := false
        try UA_Chord_CommitSettings(conflictConfig, Map(), UA_Settings_States(), UA_PS_AllowBypass())
        catch
            rejected := true
        UA_Settings_Assert(rejected && UA_Chord_Config["chords"]["custom_global"] = "Z X", "Prefix collision leaves saved config intact")
        conflictConfig := UA_Item_Clone(candidate)
        conflictConfig["chords"]["custom_global"] := "Z Y"
        rejected := false
        try UA_Chord_Validate(conflictConfig)
        catch
            rejected := true
        UA_Settings_Assert(rejected, "Two-key prefix cannot shadow a three-key chord")
        configPath := UA_GetConfigPath("ChordShortcuts.json")
        persistedChords := Json.parse(FileRead(configPath, "UTF-8"))["chords"]
        UA_Settings_Assert(persistedChords["custom_app"] = "Z X" && persistedChords["custom_three"] = "Z Y P", "Two- and three-key chord configuration persists")
        appEntry := UA_Chord_FindBinding("custom_app")
        globalEntry := UA_Chord_FindBinding("custom_global")
        UA_Settings_Assert(UA_Settings_FindConflicts(Map("custom_global", "^!F22", "custom_app", "^!F22"), UA_Settings_States()).Length = 0,
            "Application and global direct bindings can share a key")
        UA_Settings_Register(globalEntry, "^!F22")
        UA_Settings_Register(appEntry, "^!F22")
        UA_Settings_Assert(UA_Settings_Active(appEntry) && !UA_Settings_Active(globalEntry), "Direct fallback yields to active application")
        UA_Settings_Register(leader, "^!F23")
        priorLevel := A_SendLevel
        SendLevel(1)
        try {
            SendEvent("^!{F23}")
            Sleep(150)
            UA_Settings_Assert(IsObject(UA_Chord_Session), "Registered leader starts chord capture")
            UA_Chord_ShowGuide(UA_Chord_Session)
            UA_Settings_Assert(IsObject(UA_Chord_Session["guide"])
                && WinActive("ahk_id " fixtureGui.Hwnd), "Native chord guide does not activate or steal selection focus")
            guideHwnd := UA_Chord_Session["guide"].Hwnd
            guideRect := Buffer(16, 0)
            DllCall("GetWindowRect", "Ptr", guideHwnd, "Ptr", guideRect)
            guideWork := UA_Chord_GuideWorkArea(fixtureGui.Hwnd)
            UA_Settings_Assert(NumGet(guideRect, 0, "Int") >= guideWork[1]
                && NumGet(guideRect, 4, "Int") >= guideWork[2]
                && NumGet(guideRect, 8, "Int") <= guideWork[3]
                && NumGet(guideRect, 12, "Int") <= guideWork[4], "Native guide fits the target monitor work area")
            SendEvent("z")
            Sleep(100)
            UA_Settings_Assert(IsObject(UA_Chord_Session) && UA_Chord_Session["prefix"] = "Z", "First key advances prefix")
            SendEvent("x")
            Sleep(200)
            UA_Settings_Assert(!IsObject(UA_Chord_Session) && fixtureEdit.Value = "APP", "Chord executes external text once without leaking sequence")
            UA_Settings_Assert(!DllCall("IsWindow", "Ptr", guideHwnd), "Native guide is destroyed on sequence completion")
            fixtureEdit.Value := ""
            UA_Chord_Start()
            SendEvent("z")
            Sleep(80)
            SendEvent("y")
            Sleep(100)
            UA_Settings_Assert(IsObject(UA_Chord_Session) && UA_Chord_Session["prefix"] = "Z Y" && fixtureEdit.Value = "", "Three-key chord waits for final key")
            guideEntries := UA_Chord_GuideEntries(UA_Chord_Session)
            UA_Settings_Assert(guideEntries.Count = 1 && guideEntries["P"] = "Three-key text", "Guide resolves the third key from the two-key prefix")
            SendEvent("p")
            Sleep(200)
            UA_Settings_Assert(!IsObject(UA_Chord_Session) && fixtureEdit.Value = "THREE", "Three-key chord executes once after final release")
            fixtureEdit.Value := ""
            UA_Chord_Start()
            SendEvent("{Esc}")
            Sleep(100)
            UA_Settings_Assert(!IsObject(UA_Chord_Session) && fixtureEdit.Value = "", "Escape cancels without executing")
            UA_Chord_Start()
            if IsObject(UA_Chord_Session) {
                UA_Chord_LeaderReleased(UA_Chord_Session)
                UA_Chord_Session["last"] := A_TickCount - 3500
            }
            UA_Chord_Tick()
            UA_Settings_Assert(IsObject(UA_Chord_Session), "Chord remains active beyond the former three-second timeout")
            if IsObject(UA_Chord_Session)
                UA_Chord_Session["last"] := A_TickCount - UA_Chord_IdleTimeoutMs() - 100
            UA_Chord_Tick()
            UA_Settings_Assert(!IsObject(UA_Chord_Session), "Extended chord timeout releases capture")
            SendEvent("^!{F22}")
            Sleep(150)
            UA_Settings_Assert(fixtureEdit.Value = "APP", "Application-specific direct binding dispatches through shared item engine")
        } finally SendLevel(priorLevel)
    } finally {
        UA_Chord_Stop()
        UA_Settings_Register(leader, "")
        UA_Chord_CommitSettings(originalConfig, Map(), UA_Settings_States(), UA_PS_AllowBypass())
        fixtureGui.Destroy()
    }
}


; Both binding types and custom actions must share one draft and one Save.
UA_Settings_TestUnifiedDraft() {
    global UA_Settings_Gui, UA_Settings_Search, UA_Settings_Input, UA_Settings_Draft
    global UA_Settings_ChordDraft, UA_Settings_KeyList, UA_Chord_Config, UA_MM_ConfigFile
    jsonPath := UA_GetConfigPath("ChordShortcuts.json")
    originalIni := FileRead(UA_MM_ConfigFile)
    originalJson := FileRead(jsonPath)
    testId := "custom_unified_fixture"
    customItem := Map("type", "shortcut", "label", "Unified test action", "keys", "^+s")
    try {
        UA_Settings_Show()
        UA_Settings_Gui["SettingsTabs"].Value := 2
        UA_Settings_AcceptCustom(UA_Settings_Gui.Hwnd, testId, customItem)
        UA_Settings_Assert(UA_Settings_KeyList.GetCount() = 1 && UA_Settings_KeyList.GetText(1, 1) = customItem["label"],
            "New custom action appears in the unified list before Save")
        UA_Settings_Input.Value := "Ctrl+Alt+F20"
        UA_Settings_Gui["SettingsChordInput"].Value := "Z Y"
        UA_Settings_StageSelected(false)
        UA_Settings_StageContext(testId, "Notepad.exe", "")
        UA_Settings_RefreshList()
        ; Switching the filter stages valid pending row edits, without a second save.
        UA_Settings_Gui["SettingsShortcutFilter"].Choose(1)
        UA_Settings_FilterChanged()
        UA_Settings_Gui["SettingsShortcutFilter"].Choose(3)
        UA_Settings_FilterChanged()
        UA_Settings_Assert(UA_Settings_Draft[testId] = "^!F20" && UA_Settings_ChordDraft["chords"][testId] = "Z Y"
            && UA_Settings_ChordDraft["custom"][testId]["exe"] = "Notepad.exe", "Both shortcuts and application scope share one draft")
        UA_Settings_Assert(UA_Settings_KeyList.GetText(1, 2) = "Ctrl+Alt+F20"
            && UA_Settings_KeyList.GetText(1, 3) = "Z Y" && UA_Settings_KeyList.GetText(1, 4) = "App: notepad.exe",
            "Unified inventory displays direct, chord and application scope together")
        UA_Settings_Assert(!IsObject(UA_Chord_FindBinding(testId)) && !UA_Chord_Config["custom"].Has(testId)
            && FileRead(UA_MM_ConfigFile) = originalIni && FileRead(jsonPath) = originalJson,
            "Editing custom action does not register or persist before Save")
        UA_Settings_Close()
        UA_Settings_Assert(!IsObject(UA_Chord_FindBinding(testId)) && FileRead(jsonPath) = originalJson, "Cancel discards custom action and bindings")

        UA_Settings_Show()
        UA_Settings_Gui["SettingsTabs"].Value := 2
        UA_Settings_AcceptCustom(UA_Settings_Gui.Hwnd, testId, customItem)
        UA_Settings_Input.Value := "Ctrl+Alt+F20"
        UA_Settings_Gui["SettingsChordInput"].Value := "T"
        UA_Settings_StageSelected(false)
        UA_Settings_StageContext(testId, "Notepad.exe", "")
        UA_Settings_RefreshList()
        UA_Settings_Save()
        UA_Settings_Assert(IsObject(UA_Settings_Gui) && !IsObject(UA_Chord_FindBinding(testId))
            && FileRead(UA_MM_ConfigFile) = originalIni && FileRead(jsonPath) = originalJson,
            "Prefix conflict prevents both direct and chord changes from saving")
        UA_Settings_Gui["SettingsChordInput"].Value := "Z Y"
        UA_Settings_Save()
        entry := UA_Chord_FindBinding(testId)
        UA_Settings_Assert(!IsObject(UA_Settings_Gui) && IsObject(entry) && entry["Registered"] = "^!F20"
            && entry["Scope"] = "App: notepad.exe", "One Save activates the custom direct binding")
        UA_Settings_Assert(IniRead(UA_MM_ConfigFile, "Hotkeys", testId) = "^!F20"
            && Json.parse(FileRead(jsonPath, "UTF-8"))["chords"][testId] = "Z Y",
            "One Save persists direct and chord settings together")

        UA_Settings_Show()
        UA_Settings_StageRemoveCustom(testId)
        UA_Settings_Assert(IsObject(UA_Chord_FindBinding(testId)) && UA_Chord_Config["custom"].Has(testId),
            "Draft removal does not unregister a saved binding")
        UA_Settings_Close()
        UA_Settings_Assert(IsObject(UA_Chord_FindBinding(testId)), "Cancel preserves removed custom action")
        UA_Settings_Show()
        UA_Settings_StageRemoveCustom(testId)
        UA_Settings_Save()
        UA_Settings_Assert(!IsObject(UA_Settings_Gui) && !IsObject(UA_Chord_FindBinding(testId)) && entry["Registered"] = ""
            && !UA_Chord_Config["custom"].Has(testId) && IniRead(UA_MM_ConfigFile, "Hotkeys", testId, "missing") = "missing",
            "Save removes the custom action, runtime binding and stored direct override")
    } finally UA_Settings_Close()
}

; Lock only the INI destination against replacement. The JSON is staged and
; runtime changes applied, then a reported INI failure must roll them back.
UA_Settings_TestUnifiedRollback() {
    global UA_Chord_Config, UA_MM_ConfigFile
    jsonPath := UA_GetConfigPath("ChordShortcuts.json")
    originalIni := FileRead(UA_MM_ConfigFile)
    originalJson := FileRead(jsonPath)
    originalConfig := UA_Item_Clone(UA_Chord_Config)
    testId := "custom_rollback_fixture"
    candidate := UA_Item_Clone(originalConfig)
    candidate["custom"][testId] := Map("type", "shortcut", "label", "Rollback fixture", "keys", "^+s")
    candidate["chords"][testId] := "Z V"
    leader := UA_Chord_FindBinding("chord_leader")
    oldLeader := leader["Registered"]
    lockHandle := DllCall("CreateFileW", "Str", UA_MM_ConfigFile, "UInt", 0x80000000,
        "UInt", 3, "Ptr", 0, "UInt", 3, "UInt", 0x80, "Ptr", 0, "Ptr")
    UA_Settings_Assert(lockHandle != -1 && lockHandle != 0, "INI replacement lock fixture acquired")
    rejected := false
    try UA_Chord_CommitSettings(candidate, Map(testId, "^!F20", "chord_leader", "^#F21"),
        UA_Settings_States(), UA_PS_AllowBypass())
    catch
        rejected := true
    finally DllCall("CloseHandle", "Ptr", lockHandle)
    UA_Settings_Assert(rejected, "Combined save fails when INI cannot be replaced")
    UA_Settings_Assert(leader["Registered"] = oldLeader && !IsObject(UA_Chord_FindBinding(testId))
        && !UA_Chord_Config["custom"].Has(testId), "Failed combined save restores live shortcut registry")
    UA_Settings_Assert(FileRead(UA_MM_ConfigFile) = originalIni && FileRead(jsonPath) = originalJson,
        "Failed combined save restores previous INI and JSON")
}

UA_Settings_TestAppExclusions() {
    global UA_Chord_Config, UA_Settings_Gui, UA_Settings_Search, UA_Settings_ChordDraft, UA_Settings_KeyList, UA_MM_ConfigFile, UA_Settings_AdvancedGui, UA_Settings_ActionEditorBusy
    UA_Settings_Assert(UA_Chord_ParseExclusions(" Photoshop.exe, EXCEL.EXE;photoshop.exe ") = "photoshop.exe;excel.exe",
        "App exclusions normalize case, separators and duplicates")
    rejected := false
    try UA_Chord_ParseExclusions("C:\Windows\Notepad.exe")
    catch
        rejected := true
    UA_Settings_Assert(rejected, "App exclusion rejects paths rather than executable names")
    originalConfig := UA_Item_Clone(UA_Chord_Config)
    candidate := UA_Item_Clone(originalConfig)
    fixture := Gui(, "App exclusion fixture")
    fixture.AddEdit("w300")
    fixture.Show()
    WinWaitActive("ahk_id " fixture.Hwnd, , 2)
    fixtureExe := WinGetProcessName("ahk_id " fixture.Hwnd)
    id := "custom_excluded_fixture"
    candidate["custom"][id] := Map("type", "text", "label", "Excluded fixture", "text", "SHOULD NOT TYPE")
    candidate["chords"][id] := "Z V"
    UA_Chord_SetExclusions(candidate, id, fixtureExe)
    UA_Chord_SetExclusions(candidate, "chord_leader", fixtureExe)
    try {
        UA_Settings_Assert(!UA_Chord_ScopesOverlap("Global", id, "App: " StrLower(fixtureExe), "custom_other", candidate),
            "Global except app does not overlap that app's include scope")
        UA_Settings_Assert(UA_Chord_ScopesOverlap("Global", id, "Global", "custom_other", candidate),
            "Two global scopes still overlap outside excluded apps")
        UA_Chord_CommitSettings(candidate, Map(), UA_Settings_States(), UA_PS_AllowBypass())
        binding := UA_Chord_FindBinding(id)
        UA_Settings_Assert(!UA_Settings_Active(binding) && !UA_Chord_Candidates().Has("Z V"),
            "Excluded foreground app blocks direct shortcut and chord candidates")
        UA_Settings_Assert(!UA_Settings_ScopeActive(UA_Chord_FindBinding("chord_leader")), "Leader can be excluded from an application")
        UA_Settings_Assert(!UA_Chord_InvokeCustomTarget(id, fixture.Hwnd, WinGetPID("ahk_id " fixture.Hwnd)),
            "Custom dispatch rechecks excluded app")
        configPath := UA_GetConfigPath("ChordShortcuts.json")
        UA_Settings_Assert(UA_Chord_Excluded(id, fixtureExe, Json.parse(FileRead(configPath, "UTF-8"))),
            "App exclusion persists in configuration")
        UA_Settings_Show()
        UA_Settings_Gui["SettingsTabs"].Value := 2
        UA_Settings_Search.Value := "Excluded fixture"
        UA_Settings_FilterChanged()
        UA_Settings_Assert(InStr(UA_Settings_KeyList.GetText(1, 4), "except "), "Unified settings displays persisted exclusion summary")
        UA_Settings_ShowAdvanced()
        UA_Settings_Assert(IsObject(UA_Settings_AdvancedGui) && UA_Settings_ActionEditorBusy
            && !DllCall("IsWindowEnabled", "Ptr", UA_Settings_Gui.Hwnd), "Advanced context is an owned modal dialog")
        UA_Settings_Assert(UA_Settings_AdvancedGui["ContextExclude"].Value = StrLower(fixtureExe), "Advanced dialog loads saved exclusions")
        UA_Settings_AdvancedGui["ContextExclude"].Value := ""
        ; Escape must discard dialog-only edits and restore parent.
        WinWaitActive("ahk_id " UA_Settings_AdvancedGui.Hwnd, , 2)
        SendEvent("{Esc}")
        Sleep(150)
        UA_Settings_Assert(!IsObject(UA_Settings_AdvancedGui) && !UA_Settings_ActionEditorBusy
            && DllCall("IsWindowEnabled", "Ptr", UA_Settings_Gui.Hwnd)
            && UA_Chord_Excluded(id, fixtureExe, UA_Settings_ChordDraft), "Advanced Cancel restores owner and preserves draft")
        UA_Settings_StageContext(id, "", "")
        UA_Settings_RefreshList()
        UA_Settings_Assert(UA_Chord_Exclusions(id, UA_Settings_ChordDraft) = ""
            && UA_Chord_Excluded(id, fixtureExe), "Editing exclusion changes only the draft")
        UA_Settings_Close()
        UA_Settings_Assert(UA_Chord_Excluded(id, fixtureExe), "Cancel preserves saved exclusion")
    } finally {
        UA_Settings_Close()
        UA_Chord_CommitSettings(originalConfig, Map(), UA_Settings_States(), UA_PS_AllowBypass())
        fixture.Destroy()
    }
}

; Real native controls and InputHook events. A Windows interactive desktop is
; required; the fixture only modifies isolated settings and local GUI values.
UA_Settings_TestKeyboardRecorder() {
    global UA_KeyRecorder, UA_Settings_Gui, UA_Settings_Search, UA_Settings_Draft, UA_Settings_Input, UA_Settings_ChordDraft
    UA_Settings_Assert(UA_KeyRecorder_Modifier(0x5B) = "#" && UA_KeyRecorder_Modifier(0xA2) = "^", "Recorder recognizes Win and Ctrl")
    UA_Settings_Assert(UA_KeyRecorder_KeyName(0x0D, 0x11C) = "NumpadEnter", "Recorder preserves numpad Enter")
    UA_Settings_Assert(UA_KeyRecorder_SendValue("^+s") = "^+{s}", "Outgoing key recording uses Send syntax")
    priorLevel := A_SendLevel
    SendLevel(1)
    ownerFixture := Gui(, "Keyboard recording fixture")
    ownerFixture.AddEdit("w300", "Unchanged")
    captured := Map("value", "", "count", 0)
    try {
        UA_Settings_Show()
        UA_Settings_Gui["SettingsTabs"].Value := 2
        UA_Settings_Search.Value := "Chord leader"
        UA_Settings_RefreshList()
        UA_Settings_Assert(UA_Settings_Gui["SettingsRecordShortcut"].Enabled, "Leader exposes Record button")
        UA_Settings_RecordKey()
        UA_Settings_Assert(UA_KeyRecorder_IsOpen() && UA_KeyRecorder["mode"] = "leader", "Leader opens native keyboard recorder")
        WinWaitActive("ahk_id " UA_KeyRecorder["gui"].Hwnd, , 2)
        UA_KeyRecorder_Start()
        SendEvent("{Ctrl down}{F21 down}")
        Sleep(80)
        UA_Settings_Assert(UA_KeyRecorder["preview"].Value = "Ctrl+F21", "Recorder previews main key while held")
        SendEvent("{LWin down}")
        Sleep(80)
        UA_Settings_Assert(UA_KeyRecorder["preview"].Value = "Ctrl+Win+F21", "Modifier pressed after main key updates live preview")
        SendEvent("{F21 up}{LWin up}{Ctrl up}")
        Sleep(200)
        UA_Settings_Assert(UA_KeyRecorder["value"] = "Ctrl+Win+F21" && !IsObject(UA_KeyRecorder["hook"]), "Native recorder captures Win modifier and waits for release")
        UA_KeyRecorder_Close(true)
        UA_Settings_Assert(UA_Settings_Canonical(UA_Settings_Draft["chord_leader"]) = UA_Settings_Canonical("^#F21")
            && UA_Chord_FindBinding("chord_leader")["Registered"] = "", "Recording updates draft without registering until Save")
        UA_Settings_Search.Value := "UPPERCASE selected text"
        UA_Settings_RefreshList()
        UA_Settings_Assert(UA_Settings_Gui["SettingsRecordChord"].Enabled, "Built-in action exposes chord recording in the same tab")
        UA_Settings_RecordChord()
        WinWaitActive("ahk_id " UA_KeyRecorder["gui"].Hwnd, , 2)
        UA_KeyRecorder_Start()
        SendEvent("z")
        Sleep(80)
        SendEvent("u")
        Sleep(150)
        UA_KeyRecorder_Close(true)
        UA_Settings_Assert(UA_Settings_ChordDraft["chords"]["text_upper"] = "Z U", "Recording updates the unified chord draft")
        UA_Settings_Close()

        ownerFixture.Show()
        UA_KeyRecorder_Show(ownerFixture, "chord", "", (recorded) => (captured["value"] := recorded, captured["count"] += 1))
        WinWaitActive("ahk_id " UA_KeyRecorder["gui"].Hwnd, , 2)
        UA_Settings_Assert(!DllCall("IsWindowEnabled", "Ptr", ownerFixture.Hwnd), "Recording disables its owner while open")
        UA_KeyRecorder_Start()
        SendEvent("^s")
        Sleep(150)
        UA_Settings_Assert(IsObject(UA_KeyRecorder["hook"]) && !UA_KeyRecorder["use"].Enabled
            && InStr(UA_KeyRecorder["status"].Text, "Ready for another attempt"), "Invalid chord modifier gives specific guidance and automatically rearms")
        SendEvent("t")
        Sleep(80)
        UA_Settings_Assert(UA_KeyRecorder["preview"].Value = "T ..." && !UA_KeyRecorder["use"].Enabled, "Two-key recording previews first step")
        SendEvent("u")
        Sleep(160)
        UA_Settings_Assert(UA_KeyRecorder["value"] = "T U", "Two-key recorder captures sequence in order")
        UA_KeyRecorder_Close(true)
        UA_Settings_Assert(captured["value"] = "T U" && captured["count"] = 1
            && DllCall("IsWindowEnabled", "Ptr", ownerFixture.Hwnd), "Accept commits once and restores owner")

        UA_KeyRecorder_Show(ownerFixture, "chord", "T", (recorded) => (captured["value"] := recorded))
        WinWaitActive("ahk_id " UA_KeyRecorder["gui"].Hwnd, , 2)
        UA_KeyRecorder_Start()
        SendEvent("n")
        Sleep(140)
        UA_Settings_Assert(UA_KeyRecorder["value"] = "N", "One-key chord recording completes without a second key")
        UA_KeyRecorder_Close(false)
        UA_Settings_Assert(captured["value"] = "T U", "Cancel discards a complete recording")

        UA_KeyRecorder_Show(ownerFixture, "chord", "Z Y P", (recorded) => (captured["value"] := recorded))
        WinWaitActive("ahk_id " UA_KeyRecorder["gui"].Hwnd, , 2)
        UA_Settings_Assert(UA_KeyRecorder["count"].Value = 3, "Recorder preserves existing three-key length")
        UA_KeyRecorder_Start()
        SendEvent("t")
        Sleep(80)
        SendEvent("s")
        Sleep(100)
        UA_Settings_Assert(UA_KeyRecorder["preview"].Value = "T  >  S ..." && !UA_KeyRecorder["use"].Enabled, "Recorder waits for third key and previews two steps")
        SendEvent("p")
        Sleep(150)
        UA_Settings_Assert(UA_KeyRecorder["value"] = "T S P", "Three-key recording captures complete sequence")
        UA_KeyRecorder_Close(true)
        UA_Settings_Assert(captured["value"] = "T S P", "Three-key recorder accepts complete sequence")

        UA_KeyRecorder_Show(ownerFixture, "send", "", (recorded) => (captured["value"] := recorded))
        WinWaitActive("ahk_id " UA_KeyRecorder["gui"].Hwnd, , 2)
        UA_KeyRecorder_Start()
        SendEvent("^+s")
        Sleep(150)
        UA_Settings_Assert(UA_KeyRecorder["value"] = "^+{s}", "Outgoing shortcut records normalized Send syntax")
        UA_KeyRecorder_Close(true)
        UA_Settings_Assert(captured["value"] = "^+{s}", "External shortcut accepts the recording")

        UA_KeyRecorder_Show(ownerFixture, "direct", "", (recorded) => (captured["value"] := recorded))
        WinWaitActive("ahk_id " UA_KeyRecorder["gui"].Hwnd, , 2)
        UA_KeyRecorder_Start()
        SendEvent("{Esc}")
        Sleep(150)
        UA_Settings_Assert(UA_KeyRecorder_IsOpen() && !IsObject(UA_KeyRecorder["hook"])
            && !UA_KeyRecorder["use"].Enabled, "Escape cancels recording without altering draft")
        UA_KeyRecorder_Start()
        UA_KeyRecorder["last"] := A_TickCount - 11000
        UA_KeyRecorder_Tick()
        UA_Settings_Assert(!IsObject(UA_KeyRecorder["hook"]), "Recorder timeout stops keyboard capture")
        UA_KeyRecorder_Start()
        UA_KeyRecorder_CancelOwner(ownerFixture.Hwnd)
        UA_Settings_Assert(!UA_KeyRecorder_IsOpen() && DllCall("IsWindowEnabled", "Ptr", ownerFixture.Hwnd)
            && captured["value"] = "^+{s}", "Owner cancellation removes hook and preserves accepted value")
    } finally {
        UA_KeyRecorder_Close(false)
        UA_Settings_Close()
        ownerFixture.Destroy()
        SendLevel(priorLevel)
    }
}

'@
$harnessPath = Join-Path $testRoot 'UnifiedSettings.Check.ahk'
[System.IO.File]::WriteAllText($harnessPath, $main + $checks, $utf8)
$outputPath = Join-Path $testRoot 'checks.log'
$errorPath = Join-Path $testRoot 'errors.log'
$process = Start-Process -FilePath $AhkPath -ArgumentList '/ErrorStdOut', ('"' + $harnessPath + '"') -WindowStyle Hidden -RedirectStandardOutput $outputPath -RedirectStandardError $errorPath -PassThru
if (-not $process.WaitForExit(45000)) {
    Stop-Process -Id $process.Id -Force
    Get-Content -LiteralPath $outputPath, $errorPath
    throw "Settings checks timed out. Diagnostics: $testRoot"
}
Get-Content -LiteralPath $outputPath, $errorPath
Write-Output "Test artifacts: $testRoot"
if ($process.ExitCode -ne 0) { throw "Settings checks failed with exit code $($process.ExitCode)" }

# GUI callbacks must also be exercised from the event loop. Running all checks
# in the startup thread missed a theme hook that hung ExitApp after editing
# Hot Corners, which in production prevents Save & Reload from completing.
$lifecycleMain = $main.Replace("UA_Settings_TestRun()`r`nExitApp()", "SetTimer(UA_Settings_LifecycleStart, -100)`r`nreturn")
$lifecycleChecks = @'

#Warn All, StdOut
#Warn Unreachable, Off
UA_Settings_LifecycleStart() {
    global UA_Settings_Bindings, UA_MM_Modules, UA_QAP_Config
    try {
        UA_QAP_Config := UA_QAP_DefaultConfig()
        UA_Settings_Define()
        for b in UA_Settings_Bindings
            if b["Module"] != "" && !UA_MM_Modules.Has(b["Module"])
                UA_MM_Register(b["Module"])
        UA_Settings_Show()
        SetTimer(UA_Settings_LifecycleEdit, -150)
    } catch as err {
        FileAppend("FAIL " err.Message "`n", "*")
        ExitApp(1)
    }
}
UA_Settings_LifecycleEdit() {
    global UA_HC_Config, UA_Settings_TestSaved
    try {
        ; Run native painting callbacks while separate settings/editor windows
        ; exist, then destroy and recreate the editor before saving again.
        UA_HC_ShowEditor()
        UA_HC_Config["Enabled"] := false ; do not trigger actual desktop actions
        UA_HC_EditorSave()
        UA_HC_ShowEditor()
        UA_HC_EditorSave()
        UA_Settings_TestSaved := false
        UA_Settings_Save()
        if !UA_Settings_TestSaved
            throw Error("Lifecycle settings save did not complete")
        SetTimer(UA_Settings_LifecycleFinish, -200)
    } catch as err {
        FileAppend("FAIL " err.Message "`n", "*")
        ExitApp(1)
    }
}
UA_Settings_LifecycleFinish() {
    FileAppend("PASS Hot Corners editing and settings saving reached normal shutdown`n", "*")
    ExitApp()
}
'@
$lifecyclePath = Join-Path $testRoot 'UnifiedSettings.Lifecycle.ahk'
[System.IO.File]::WriteAllText($lifecyclePath, $lifecycleMain + $lifecycleChecks, $utf8)
$lifecycleOutput = Join-Path $testRoot 'lifecycle.log'
$lifecycleError = Join-Path $testRoot 'lifecycle-errors.log'
$lifecycleProcess = Start-Process -FilePath $AhkPath -ArgumentList '/ErrorStdOut', ('"' + $lifecyclePath + '"') -WindowStyle Hidden -RedirectStandardOutput $lifecycleOutput -RedirectStandardError $lifecycleError -PassThru
if (-not $lifecycleProcess.WaitForExit(8000)) {
    Stop-Process -Id $lifecycleProcess.Id -Force
    Get-Content -LiteralPath $lifecycleOutput, $lifecycleError
    throw "Settings shutdown hung after editing Hot Corners. Diagnostics: $testRoot"
}
Get-Content -LiteralPath $lifecycleOutput, $lifecycleError
if ($lifecycleProcess.ExitCode -ne 0) { throw "Settings lifecycle failed with exit code $($lifecycleProcess.ExitCode)" }
Write-Output 'PASS Process exited normally after asynchronous editor/save events'
