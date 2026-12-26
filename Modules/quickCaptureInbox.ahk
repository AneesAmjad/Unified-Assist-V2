;=======================================================================
; QUICK CAPTURE INBOX — fast, cancellable, Obsidian-compatible capture
; Source is snapshotted BEFORE GUI focus changes. Stored captures never alter the clipboard.
;=======================================================================
global UA_QC_Gui := 0
global UA_QC_Session := 0
global UA_QC_SettingsGui := 0

UA_QuickCaptureInbox(withScreenshot := false, forceDetailed := false, chooseQuickAdd := false) {
    global UA_QC_Gui, UA_QC_Session
    ; Win+A and legacy "quick_capture" actions now open the floating QuickNote.
    ; Advanced Capture remains a separate full editor, not a second quick UI.
    if !withScreenshot && !forceDetailed && !chooseQuickAdd {
        CreateNewNote("", "", "", true)
        return
    }
    if IsObject(UA_QC_Gui) && WinExist("ahk_id " UA_QC_Gui.Hwnd) {
        UA_QC_Gui.Show()
        WinActivate("ahk_id " UA_QC_Gui.Hwnd)
        return
    }
    try {
        session := UA_QC_NewSession(withScreenshot, forceDetailed)
        UA_QC_Session := session
        UA_QC_OpenDetailedWindow(session)
        if chooseQuickAdd
            UA_QC_PickWorkflow()
    } catch as err {
        UA_QC_ReleaseScreenshot(UA_QC_Session)
        UA_QC_Session := 0
        UA_Diag_Record("Quick Capture Inbox", "Open Quick Capture", err)
        ToolTip("Quick Capture could not open: " err.Message)
        SetTimer(() => ToolTip(), -2500)
    }
}

UA_QC_NewSession(withScreenshot := false, forceDetailed := false) {
    source := UA_Context_Capture("quick_capture")
    clipboardText := ""
    ; Clipboard content can be large or slow to retrieve. Quick mode never
    ; includes it, so only read it for the explicit detailed-mode checkbox.
    if withScreenshot || forceDetailed {
        try clipboardText := A_Clipboard
        if StrLen(clipboardText) > 16384
            clipboardText := SubStr(clipboardText, 1, 16384)
    }
    session := Map("source", source, "when", FormatTime(, "yyyy-MM-dd HH:mm:ss"),
        "mode", (withScreenshot || forceDetailed) ? "detailed" : "quick", "saving", false,
        "preferences", UA_QC_ReadSettings(false),
        "quickAdd", 0,
        "selected", "", "clipboard", clipboardText, "bitmap", 0, "token", 0,
        "screenError", "", "controls", Map())
    ; Capture the original screen before the capture dialog appears. The bitmap
    ; is encoded only if the user actually saves the screenshot.
    if withScreenshot {
        try {
            session["token"] := Gdip_Startup()
            bitmap := Gdip_BitmapFromScreen()
            if !bitmap || bitmap < 0
                throw Error("Windows did not provide a screen bitmap.")
            session["bitmap"] := bitmap
        } catch as err {
            session["screenError"] := err.Message
            UA_QC_ReleaseScreenshot(session)
        }
    }
    ; Explorer selection is already available without clipboard changes.
    if source["uaContext"] != "explorer" && source.Get("hwnd", 0)
        session["selected"] := UA_QC_ReadSelectedText(source)
    return session
}

UA_QC_ReadSelectedText(source, maxChars := 32768, waitSeconds := 0.18) {
    hwnd := source.Get("hwnd", 0)
    if !hwnd || !WinActive("ahk_id " hwnd) || source.Get("pid", 0) != WinGetPID("ahk_id " hwnd)
        return ""
    ; Never invoke Copy on a native password field. Unrecognizable custom
    ; controls remain subject to the usual user-invoked capture shortcut.
    focus := 0
    try focus := ControlGetFocus("ahk_id " hwnd)
    if focus {
        focusedClass := ""
        try focusedClass := StrLower(WinGetClass("ahk_id " focus))
        if focusedClass = "edit" || InStr(focusedClass, "richedit") {
            try {
                if ControlGetStyle(focus) & 0x20 ; ES_PASSWORD
                    return ""
            }
        }
    }
    text := ""
    saved := 0
    try {
        saved := ClipboardAll()
        A_Clipboard := ""
        Send("^c")
        if ClipWait(waitSeconds)
            text := A_Clipboard
        if maxChars > 0 && StrLen(text) > maxChars
            text := SubStr(text, 1, maxChars)
    } catch as err
        UA_Diag_Record("Quick Capture Inbox", "Read selected text", err)
    finally {
        if IsObject(saved)
            try A_Clipboard := saved
    }
    return text
}

UA_QC_OpenDetailedWindow(session) {
    global UA_QC_Gui
    g := UA_QC_Gui := Gui(, "Quick Capture")
    Theme.ApplyWindow(g)
    g.MarginX := 16, g.MarginY := 14
    g.SetFont("s9", "Segoe UI")
    g.Add("Text", "x16 y14 w535", "Capture from " session["source"].Get("exe", "active window"))
    editorControl := g.Add("Edit", "x16 y39 w540 h145 Multi WantTab +VScroll c"
        Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
    selected := g.Add("CheckBox", "x16 y199 w180", "Include selected text")
    selected.Enabled := Trim(session["selected"]) != ""
    selected.Value := selected.Enabled && session["preferences"]["advancedSelected"] = "1"
    clipboard := g.Add("CheckBox", "x210 y199 w175", "Include clipboard text")
    clipboard.Enabled := Trim(session["clipboard"]) != ""
    clipboard.Value := clipboard.Enabled && session["preferences"]["advancedClipboard"] = "1"
    files := g.Add("CheckBox", "x16 y228 w180", "Include selected files")
    files.Enabled := session["source"]["selectionCount"] > 0
    files.Value := files.Enabled && session["preferences"]["advancedFiles"] = "1"
    screenshot := g.Add("CheckBox", "x210 y228 w175", "Include screenshot")
    screenshot.Enabled := !!session["bitmap"]
    screenshot.Value := screenshot.Enabled && session["preferences"]["advancedScreenshot"] = "1"
    dest := g.Add("Text", "x16 y266 w410 h22", "Destination: " UA_QC_DestinationLabel("detailed"))
    g.Add("Button", "x433 y259 w124 h29", "Destination...").OnEvent("Click", (*) => UA_QC_SettingsShow("advanced"))
    route := g.Add("Text", "x16 y307 w362 h24", "Route: Save to Inbox")
    g.Add("Button", "x383 y299 w174 h29", "Choose QuickAdd...").OnEvent("Click", UA_QC_PickWorkflow)
    status := g.Add("Text", "x16 y338 w540 h34", session["screenError"] = ""
        ? "Ctrl+Enter saves; Esc cancels. Choose QuickAdd to apply vault templates."
        : "Screenshot unavailable: " session["screenError"])
    g.Add("Button", "x16 y381 w125 h31 Default", "Save capture").OnEvent("Click", UA_QC_Save)
    g.Add("Button", "x150 y381 w95 h31", "Cancel").OnEvent("Click", UA_QC_Close)
    g.OnEvent("Close", UA_QC_Close)
    g.OnEvent("Escape", UA_QC_Close)
    session["controls"] := Map("edit", editorControl, "selected", selected, "clipboard", clipboard,
        "files", files, "screenshot", screenshot, "dest", dest,
        "route", route, "status", status)
    g.Show("w572 h427")
    Theme.ApplyControls(g)
    editorControl.Focus()
}

UA_QC_PickWorkflow(*) {
    global UA_QC_Session, UA_QC_Gui
    if !(UA_QC_Session is Map) || UA_QC_Session["mode"] != "detailed"
        return
    session := UA_QC_Session
    UA_QA_ShowPicker((choice) => UA_QC_SetWorkflow(session, choice), UA_QC_Gui.Hwnd, true)
}

UA_QC_SetWorkflow(session, choice) {
    global UA_QC_Session
    if !(UA_QC_Session is Map) || ObjPtr(session) != ObjPtr(UA_QC_Session)
        return
    session["quickAdd"] := choice
    controls := session["controls"]
    controls["route"].Text := choice is Map ? "Route: QuickAdd / " choice["name"]
        : "Route: Save to Inbox"
    if choice is Map
        controls["status"].Text := "QuickAdd runs after a safe local backup. Screenshots stay in the backup."
    else
        controls["status"].Text := "Save to the configured Inbox as a Markdown note."
}

UA_QC_DestinationLabel(captureMode := "quick") {
    try {
        settings := UA_QC_ReadSettings(false)
        if captureMode = "detailed" || captureMode = "advanced"
            selectedMode := settings["advancedMode"]
        else
            selectedMode := settings["simpleMode"]
        if selectedMode = "obsidian" {
            if captureMode = "detailed" || captureMode = "advanced"
                relativeFolder := settings["advancedInbox"]
            else
                relativeFolder := settings["simpleInbox"]
            return "Obsidian / " relativeFolder
        }
        SplitPath(settings["localFolder"], &folderName)
        return "Unified Assist / " (folderName != "" ? folderName : settings["localFolder"])
    } catch as err
        return "Needs configuration (" err.Message ")"
}

UA_QC_Save(*) {
    global UA_QC_Gui, UA_QC_Session
    if !IsObject(UA_QC_Session) || !IsObject(UA_QC_Gui)
        return
    session := UA_QC_Session, controls := session["controls"]
    if session["saving"]
        return
    includeSelected := controls["selected"].Value
    includeFiles := controls["files"].Value
    includeClipboard := controls["clipboard"].Value
    capture := Map("when", session["when"], "source", session["source"],
        "note", controls["edit"].Value,
        "selected", includeSelected ? session["selected"] : "",
        "clipboard", includeClipboard ? session["clipboard"] : "",
        "paths", includeFiles ? session["source"]["selection"].Clone() : [])
    bitmap := controls["screenshot"].Value ? session["bitmap"] : 0
    if Trim(capture["note"]) = "" && Trim(capture["selected"]) = ""
        && Trim(capture["clipboard"]) = "" && !capture["paths"].Length && !bitmap {
        UA_QC_Feedback(controls, "Nothing to capture. Type a note or select source content.")
        return
    }
    session["saving"] := true
    if controls.Has("status")
        controls["status"].Text := "Saving capture..."
    try {
        quickAdd := session.Get("quickAdd", 0)
        if quickAdd is Map {
            ; Persist first: a missing CLI, timeout, cancelled template or
            ; uncertain outcome never discards the user’s captured content.
            backup := UA_QC_Store(capture, bitmap, UA_QA_BackupFolder())
            UA_QC_Close()
            try UA_FB_ProviderChanged("inbox")
            UA_QA_RunCapture(quickAdd, capture, backup, !!bitmap)
            return
        }
        destination := UA_QC_Store(capture, bitmap, "", session["mode"])
        UA_QC_Close()
        try UA_FB_ProviderChanged("inbox")
        ToolTip("Capture saved: " destination)
        SetTimer(() => ToolTip(), -2600)
    } catch as err {
        session["saving"] := false
        UA_QC_Feedback(controls, "Not saved: " err.Message, 4500)
        UA_Diag_Record("Quick Capture Inbox", "Save capture", err)
    }
}

UA_QC_Feedback(controls, message, duration := 2600) {
    ; The Advanced Capture editor retains inline failure feedback.
    if controls.Has("status") {
        controls["status"].Text := message
        return
    }
    ToolTip(message)
    SetTimer(() => ToolTip(), -duration)
}

UA_QC_Close(*) {
    global UA_QC_Gui, UA_QC_Session
    captureGui := UA_QC_Gui, session := UA_QC_Session
    UA_QC_Gui := 0, UA_QC_Session := 0
    if IsObject(captureGui)
        try captureGui.Destroy()
    UA_QC_ReleaseScreenshot(session)
}

UA_QC_ReleaseScreenshot(session) {
    if !(session is Map)
        return
    if session.Get("bitmap", 0) {
        try Gdip_DisposeImage(session["bitmap"])
        session["bitmap"] := 0
    }
    if session.Get("token", 0) {
        try Gdip_Shutdown(session["token"])
        session["token"] := 0
    }
}

UA_QC_IsActive() {
    global UA_QC_Gui
    return IsObject(UA_QC_Gui) && WinActive("ahk_id " UA_QC_Gui.Hwnd)
}

UA_QC_SettingsShow(preferredPage := "simple", *) {
    global UA_QC_SettingsGui, UA_QC_Gui, UA_QC_Session
    if !(preferredPage is String)
        preferredPage := "simple"
    if IsObject(UA_QC_SettingsGui) && WinExist("ahk_id " UA_QC_SettingsGui.Hwnd) {
        UA_QC_SettingsGui.Show()
        WinActivate("ahk_id " UA_QC_SettingsGui.Hwnd)
        return
    }
    settings := UA_QC_DefaultSettings(), settingsLoadError := ""
    ; Display existing values even when the configured vault is temporarily
    ; unavailable. Strict validation still applies before saving.
    try settings := UA_QC_ReadSettings(false)
    catch as err
        settingsLoadError := err.Message
    owner := IsObject(UA_QC_Gui) ? "+Owner" UA_QC_Gui.Hwnd : ""
    g := UA_QC_SettingsGui := Gui(owner, "Quick Capture settings")
    Theme.ApplyWindow(g)
    g.MarginX := 16, g.MarginY := 12
    g.SetFont("s9", "Segoe UI")
    g.Add("Text", "x16 y15 w598", "Configure each capture mode independently; folders and QuickAdd are shared.")
    captureTabs := g.Add("Tab3", "x16 y46 w610 h461 Choose1 c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Background"), ["Simple capture", "Advanced capture", "Folders && QuickAdd", "Scratchpad"])
    captureTabs.UseTab(1)
    g.Add("Text", "x30 y98 w565", "Save simple captures to")
    simpleDestination := g.Add("DropDownList", "x30 y122 w560", ["Unified Assist", "Obsidian"])
    simpleDestination.Choose(settings["simpleMode"] = "obsidian" ? 2 : 1)
    g.Add("Text", "x30 y160 w565", "Obsidian folder for Simple Capture (relative to vault)")
    simpleInbox := g.Add("Edit", "x30 y181 w466 c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Input"), settings["simpleInbox"])
    g.Add("Button", "x505 y180 w104 h28", "Browse...").OnEvent("Click",
        (*) => BrowseInbox(simpleInbox, "Simple"))
    simpleInbox.Enabled := simpleDestination.Value = 2
    simpleDestination.OnEvent("Change", (*) => (simpleInbox.Enabled := simpleDestination.Value = 2))
    simpleSelected := g.Add("CheckBox", "x30 y237 w565", "Automatically include selected text")
    simpleSelected.Value := settings["simpleSelected"] = "1"
    simpleFiles := g.Add("CheckBox", "x30 y269 w565", "Automatically include selected Explorer files")
    simpleFiles.Value := settings["simpleFiles"] = "1"
    simpleCloseAfterSave := g.Add("CheckBox", "x30 y302 w565", "Close Quick Note after saving to Inbox")
    simpleCloseAfterSave.Value := settings["simpleCloseAfterSave"] = "1"
    rememberNotePosition := g.Add("CheckBox", "x30 y334 w565", "Remember the last Quick Note window position")
    rememberNotePosition.Value := settings["simpleRememberPosition"] = "1"
    g.Add("Text", "x30 y382 w560 h54",
        "Win+A opens Quick Note. Ctrl+S saves to Inbox; Ctrl+Shift+S opens QuickAdd choices. Enter inserts a line; Tab inserts a tab.")

    captureTabs.UseTab(2)
    g.Add("Text", "x30 y98 w565", "Save advanced captures to")
    advancedDestination := g.Add("DropDownList", "x30 y122 w560", ["Unified Assist", "Obsidian"])
    advancedDestination.Choose(settings["advancedMode"] = "obsidian" ? 2 : 1)
    g.Add("Text", "x30 y160 w565", "Obsidian folder for Advanced Capture (relative to vault)")
    advancedInbox := g.Add("Edit", "x30 y181 w466 c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Input"), settings["advancedInbox"])
    g.Add("Button", "x505 y180 w104 h28", "Browse...").OnEvent("Click",
        (*) => BrowseInbox(advancedInbox, "Advanced"))
    advancedInbox.Enabled := advancedDestination.Value = 2
    advancedDestination.OnEvent("Change", (*) => (advancedInbox.Enabled := advancedDestination.Value = 2))
    advancedSelected := g.Add("CheckBox", "x30 y236 w565", "Include selected text by default")
    advancedSelected.Value := settings["advancedSelected"] = "1"
    advancedFiles := g.Add("CheckBox", "x30 y268 w565", "Include selected Explorer files by default")
    advancedFiles.Value := settings["advancedFiles"] = "1"
    advancedClipboard := g.Add("CheckBox", "x30 y300 w565", "Include clipboard text by default")
    advancedClipboard.Value := settings["advancedClipboard"] = "1"
    advancedScreenshot := g.Add("CheckBox", "x30 y332 w565", "Include a screenshot by default")
    advancedScreenshot.Value := settings["advancedScreenshot"] = "1"
    g.Add("Text", "x30 y405 w560 h54",
        "Win+Shift+A opens the detailed editor. You can adjust each source at capture time and optionally choose a QuickAdd workflow.")

    captureTabs.UseTab(3)
    g.Add("Text", "x30 y92 w565", "Unified Assist Inbox folder")
    localFolder := g.Add("Edit", "x30 y114 w466 c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Input"), settings["localFolder"])
    g.Add("Button", "x505 y113 w104 h28", "Browse...").OnEvent("Click", (*) => BrowseLocal())

    g.Add("Text", "x30 y159 w565", "Obsidian vault folder")
    vault := g.Add("Edit", "x30 y181 w466 c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Input"), settings["vault"])
    g.Add("Button", "x505 y180 w104 h28", "Browse...").OnEvent("Click", (*) => BrowseVault())

    g.Add("Text", "x30 y231 w565", "Obsidian CLI executable (Obsidian.com; blank = automatic)")
    cli := g.Add("Edit", "x30 y253 w466 c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Input"), settings.Get("quickAddCli", ""))
    g.Add("Button", "x505 y252 w104 h28", "Browse...").OnEvent("Click", (*) => BrowseCli())

    g.Add("Text", "x30 y294 w565", "QuickAdd vault name or ID (blank = vault folder name)")
    vaultSelector := g.Add("Edit", "x30 y316 w579 c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Input"), settings.Get("quickAddVault", ""))
    g.Add("Text", "x30 y358 w565", "Vault template folder (blank = Obsidian Templates setting)")
    templatesFolder := g.Add("Edit", "x30 y380 w579 c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Input"), settings.Get("quickAddTemplates", ""))

    captureTabs.UseTab(4)
    g.Add("Text", "x30 y98 w565", "Docked panel width (200–1000 px)")
    scratchWidth := g.Add("Edit", "x30 y122 w145 Number c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Input"), settings["scratchWidth"])
    g.Add("Text", "x30 y164 w565", "Screen edge")
    scratchEdge := g.Add("DropDownList", "x30 y188 w260", ["Auto (left-edge trigger or right by default)", "Left", "Right"])
    scratchEdge.Choose(settings["scratchEdge"] = "left" ? 2 : settings["scratchEdge"] = "right" ? 3 : 1)
    scratchAutoHide := g.Add("CheckBox", "x30 y239 w565", "Automatically hide when the pointer leaves the panel")
    scratchAutoHide.Value := settings["scratchAutoHide"] = "1"
    g.Add("Text", "x30 y275 w565", "Auto-hide delay (100–5000 ms)")
    scratchHideDelay := g.Add("Edit", "x30 y299 w145 Number c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Input"), settings["scratchHideDelay"])
    scratchPinned := g.Add("CheckBox", "x30 y348 w565", "Pin Scratchpad by default")
    scratchPinned.Value := settings["scratchPinned"] = "1"
    scratchHideDelay.Enabled := scratchAutoHide.Value = 1
    scratchAutoHide.OnEvent("Click", (*) => (scratchHideDelay.Enabled := scratchAutoHide.Value = 1))
    g.Add("Text", "x30 y393 w565 h75",
        "Pinning overrides auto-hide. The right-click Pin/Unpin command changes the current session. Assign Scratchpad to a Hot Zone or shortcut to configure its activation; draft text is saved locally.")

    captureTabs.UseTab()
    status := g.Add("Text", "x16 y515 w605 h34", settingsLoadError = ""
        ? "Changes affect new captures. Existing files are not moved or deleted."
        : "Review settings: " settingsLoadError)
    g.Add("Button", "x16 y556 w126 h30 Default", "Save settings").OnEvent("Click", (*) => Save())
    g.Add("Button", "x151 y556 w94 h30", "Cancel").OnEvent("Click", (*) => Close())
    g.OnEvent("Close", (*) => Close())
    g.OnEvent("Escape", (*) => Close())
    captureTabs.Choose(preferredPage = "advanced" ? 2 : preferredPage = "locations" ? 3 : preferredPage = "scratchpad" ? 4 : 1)
    g.Show("w642 h602")
    Theme.ApplyControls(g)
    Theme.ApplyTabControl(captureTabs.Hwnd)

    BrowseLocal() {
        startFolder := DirExist(localFolder.Value) ? localFolder.Value : A_MyDocuments
        selectedFolder := DirSelect("*" startFolder, 3, "Select Unified Assist Inbox folder")
        if selectedFolder != ""
            localFolder.Value := selectedFolder
    }
    BrowseVault() {
        startFolder := DirExist(vault.Value) ? vault.Value : A_MyDocuments
        selectedFolder := DirSelect("*" startFolder, 3, "Select Obsidian vault")
        if selectedFolder != ""
            vault.Value := selectedFolder
    }
    BrowseCli() {
        selectedExe := FileSelect(1, , "Select Obsidian.com", "Console programs (*.com)")
        if selectedExe != ""
            cli.Value := selectedExe
    }
    BrowseInbox(targetControl, modeName) {
        vaultRootPath := RTrim(Trim(vault.Value), "\")
        if vaultRootPath = "" || !DirExist(vaultRootPath "\.obsidian") {
            status.Text := "Choose an existing Obsidian vault in Folders & QuickAdd first."
            return
        }
        startFolder := vaultRootPath
        try {
            candidatePath := vaultRootPath "\" UA_QC_InboxSubfolder(targetControl.Value)
            if DirExist(candidatePath)
                startFolder := candidatePath
        } catch {
            ; Invalid saved relative paths do not affect the picker start path.
        }
        pickedVaultFolder := DirSelect(startFolder, 3, "Select " modeName " Capture folder inside vault")
        if pickedVaultFolder = ""
            return
        pickedVaultFolder := RTrim(pickedVaultFolder, "\")
        if StrLower(SubStr(pickedVaultFolder, 1, StrLen(vaultRootPath) + 1)) != StrLower(vaultRootPath "\") {
            status.Text := "Choose a folder inside the configured Obsidian vault."
            return
        }
        try {
            targetControl.Value := UA_QC_InboxSubfolder(
                SubStr(pickedVaultFolder, StrLen(vaultRootPath) + 2))
        } catch as err
            status.Text := "Invalid destination: " err.Message
    }

    Save() {
        try {
            selectedSimpleMode := simpleDestination.Value = 2 ? "obsidian" : "local"
            selectedAdvancedMode := advancedDestination.Value = 2 ? "obsidian" : "local"
            nextSettings := Map("mode", selectedSimpleMode,
                "simpleMode", selectedSimpleMode, "advancedMode", selectedAdvancedMode,
                "simpleSelected", String(simpleSelected.Value),
                "simpleFiles", String(simpleFiles.Value),
                "simpleCloseAfterSave", String(simpleCloseAfterSave.Value),
                "simpleRememberPosition", String(rememberNotePosition.Value),
                "advancedSelected", String(advancedSelected.Value),
                "advancedFiles", String(advancedFiles.Value),
                "advancedClipboard", String(advancedClipboard.Value),
                "advancedScreenshot", String(advancedScreenshot.Value),
                "localFolder", localFolder.Value, "vault", vault.Value,
                "inbox", simpleInbox.Value, "simpleInbox", simpleInbox.Value,
                "advancedInbox", advancedInbox.Value,
                "quickAddCli", cli.Value, "quickAddVault", vaultSelector.Value,
                "quickAddTemplates", templatesFolder.Value,
                "scratchWidth", scratchWidth.Value, "scratchEdge", ["auto", "left", "right"][scratchEdge.Value],
                "scratchAutoHide", String(scratchAutoHide.Value), "scratchHideDelay", scratchHideDelay.Value,
                "scratchPinned", String(scratchPinned.Value))
            UA_QC_SaveSettings(nextSettings)
            try UA_QN_ApplyScratchSettings(nextSettings)
            catch as applyErr {
                UA_Diag_Record("Quick Capture Inbox", "Apply Scratchpad settings", applyErr)
                status.Text := "Settings saved, but could not update the panel: " applyErr.Message
                return
            }
            if UA_QC_Session is Map {
                UA_QC_Session["preferences"] := UA_QC_ReadSettings(false)
                if UA_QC_Session["controls"].Has("dest")
                    UA_QC_Session["controls"]["dest"].Text := "Destination: " UA_QC_DestinationLabel("detailed")
            }
            Close()
        } catch as err
            status.Text := "Not saved: " err.Message
    }
    Close() {
        global UA_QC_SettingsGui
        UA_QC_SettingsGui := 0
        try g.Destroy()
    }
}
#HotIf UA_QC_IsActive()
^Enter::UA_QC_Save()
#HotIf

UA_OpenTodayInbox() {
    UA_viewerTitle := "Unified Inbox Viewer"
    if WinExist(UA_viewerTitle) {
        WinActivate()
        return
    }
    UA_viewerScript := A_ScriptDir . "\Unified-Inbox-Viewer.ahk"
    if FileExist(UA_viewerScript)
        Run(UA_viewerScript)
    else
        MsgBox("Inbox Viewer script not found:`n" UA_viewerScript, "Unified Assist", 48)
}

; Standalone Inbox Viewer is the normal entry point. Keep the embedded
; viewer safe when invoked directly or closed during an event/timer callback.
UA_Inbox_IsLive(expectedGui := 0) {
    global InboxGui, ogcUA_InboxList, ogcEditUA_InboxSearch
    if !IsObject(InboxGui) || !IsObject(ogcUA_InboxList)
        || !IsObject(ogcEditUA_InboxSearch)
        return false
    if IsObject(expectedGui) && ObjPtr(expectedGui) != ObjPtr(InboxGui)
        return false
    try return DllCall("user32\IsWindow", "Ptr", InboxGui.Hwnd, "Int")
        && DllCall("user32\IsWindow", "Ptr", ogcUA_InboxList.Hwnd, "Int")
        && DllCall("user32\IsWindow", "Ptr", ogcEditUA_InboxSearch.Hwnd, "Int")
    return false
}

UA_ShowInbox() {
    Global UA_InboxListHwnd
    Global InboxGui
    Global UA_InboxCaption, UA_InboxTitle, UA_InboxCount, UA_InboxSearch, UA_InboxList
    Global UA_InboxDetailType, UA_InboxDetailTitle, UA_InboxDetailMeta, UA_InboxDetail
    Global ogcEditUA_InboxSearch, ogcUA_InboxList, ogcTextUA_InboxCount
    Global ogcTextUA_InboxDetailType, ogcTextUA_InboxDetailTitle, ogcTextUA_InboxDetailMeta, ogcEditUA_InboxDetail

    if UA_Inbox_IsLive() {
        InboxGui.Show()
        try WinActivate("ahk_id " InboxGui.Hwnd)
        return
    }
    UA_LoadInboxEntries()
    if IsObject(InboxGui)
        try InboxGui.Destroy()
    InboxGui := Gui("+Resize +MinSize760x480"), UA_inboxHwnd := InboxGui.Hwnd
    InboxGui.OnEvent("Close", InboxGuiClose)
    InboxGui.OnEvent("Size", InboxGuiSize)
    Theme.ApplyWindow(InboxGui)
    InboxGui.MarginX := 0, InboxGui.MarginY := 0

    InboxGui.SetFont("s9 c" Theme.Get("TextSecondary"), "Segoe UI")
    ogcTextUA_InboxCaption := InboxGui.Add("Text", "x20 y19 vUA_InboxCaption", "UNIFIED ASSIST  /  INBOX")
    InboxGui.SetFont("s20 c" Theme.Get("TextPrimary"), "Segoe UI Semibold")
    ogcTextUA_InboxTitle := InboxGui.Add("Text", "x20 y39 vUA_InboxTitle", "All captures")
    InboxGui.SetFont("s9 c" Theme.Get("TextSecondary"), "Segoe UI")
    ogcTextUA_InboxCount := InboxGui.Add("Text", "x20 y75 vUA_InboxCount", "Loading entries...")

    InboxGui.SetFont("s10 c" Theme.Get("TextPrimary"), "Segoe UI")
    ogcEditUA_InboxSearch := InboxGui.Add("Edit", "x20 y101 w535 h30 vUA_InboxSearch -E0x200 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
    ogcEditUA_InboxSearch.OnEvent("Change", UA_InboxFilter.Bind("Normal"))
    ogcUA_InboxList := InboxGui.Add("ListView", "x20 y143 w535 h440 vUA_InboxList AltSubmit -Multi -Hdr", ["Type", "When", "Preview"]), UA_InboxListHwnd := ogcUA_InboxList.hwnd
    ogcUA_InboxList.OnEvent("DoubleClick", UA_InboxListHandler.Bind("DoubleClick"))

    InboxGui.SetFont("s9 c" Theme.Get("Accent"), "Segoe UI Semibold")
    ogcTextUA_InboxDetailType := InboxGui.Add("Text", "x580 y102 vUA_InboxDetailType", "SELECT AN ENTRY")
    InboxGui.SetFont("s10 c" Theme.Get("TextPrimary"), "Segoe UI")
    ogcTextUA_InboxDetailTitle := InboxGui.Add("Text", "x580 y127 w390 h22 vUA_InboxDetailTitle", "Inbox detail")
    InboxGui.SetFont("s9 c" Theme.Get("TextSecondary"), "Segoe UI")
    ogcTextUA_InboxDetailMeta := InboxGui.Add("Text", "x580 y152 w390 h20 vUA_InboxDetailMeta", "Search or select a capture to read it here.")
    ogcEditUA_InboxDetail := InboxGui.Add("Edit", "x580 y184 w390 h399 vUA_InboxDetail ReadOnly +VScroll -E0x200 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"))

    InboxGui.Title := "Unified Inbox"
    InboxGui.Show("w1000 h620")
    Theme.ApplyNative(InboxGui)
    UA_InboxLayout(1000, 620)
    UA_InboxPopulate()
    ogcEditUA_InboxSearch.Focus()
}

UA_LoadInboxEntries() {
    global UA_InboxEntries
    UA_InboxEntries := []
    files := ""
    for folder in UA_QC_StorageDirs() {
        if !DirExist(folder)
            continue
        Loop Files, folder "\*.md", "F" {
            if StrLower(A_LoopFileName) = "inbox.md"
                || RegExMatch(A_LoopFileName, "^Inbox-\d{4}-\d{2}-\d{2}\.md$")
                || RegExMatch(A_LoopFileName, "^Capture-\d{8}-\d{6}-\d{3}-\d{5}\.md$")
                files .= A_LoopFileFullPath "`n"
        }
    }
    for path in StrSplit(Sort(files, "R"), "`n", "`r") {
        if path = ""
            continue
        try content := UA_QC_NormalizeText(FileRead(path, "UTF-8"))
        catch
            continue
        SplitPath(path, &name)
        if StrLower(name) = "inbox.md" {
            modifiedTime := FileGetTime(path, "M")
            when := SubStr(modifiedTime, 1, 4) "-" SubStr(modifiedTime, 5, 2) "-"
                . SubStr(modifiedTime, 7, 2) " " SubStr(modifiedTime, 9, 2) ":"
                . SubStr(modifiedTime, 11, 2)
            UA_InboxEntries.Push({path: path, type: "Inbox", when: when,
                title: "Inbox.md", preview: UA_InboxPreview(content), content: content})
            continue
        }
        if RegExMatch(name, "^Capture-(\d{4})(\d{2})(\d{2})-(\d{2})(\d{2})(\d{2})-", &date) {
            when := date[1] "-" date[2] "-" date[3] " " date[4] ":" date[5] ":" date[6]
            if RegExMatch(content, "m)^created:\s*(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})", &created)
                when := StrReplace(created[1], "T", " ")
            body := RegExReplace(content, "s)^---`n.*?`n---`n*", "")
            UA_InboxEntries.Push({path: path, type: "Capture", when: when,
                title: "Quick Capture - " when, preview: UA_InboxPreview(body), content: body})
            continue
        }
        fileDate := RegExMatch(name, "Inbox-(\d{4}-\d{2}-\d{2})", &date) ? date[1] : ""
        blocks := [], collecting := false, block := ""
        for line in StrSplit(content, "`n") {
            if line = "---" {
                if collecting && Trim(block, "`n `t") != ""
                    blocks.Push(block)
                collecting := true, block := ""
            } else if collecting
                block .= line "`n"
        }
        if collecting && Trim(block, "`n `t") != ""
            blocks.Push(block)
        Loop blocks.Length {
            text := Trim(blocks[blocks.Length - A_Index + 1], "`n `t")
            if !RegExMatch(text, "m)^## ([^`n]+)", &titleMatch)
                continue
            title := titleMatch[1]
            entryKind := InStr(title, "Sticky Note -") = 1 ? "Sticky Note" : "Capture"
            when := RegExMatch(title, " - (.+)$", &timeMatch) ? timeMatch[1] : fileDate
            if entryKind = "Sticky Note" && RegExMatch(text, "m)^- \*\*Updated:\*\* (.+)$", &updated)
                when := updated[1]
            body := RegExReplace(text, "m)^<!--.*?-->`n?", "")
            UA_InboxEntries.Push({path: path, type: entryKind, when: when,
                title: title, preview: UA_InboxPreview(body), content: body})
        }
    }
}

UA_InboxPreview(UA_block) {
    Loop Parse, UA_block, "`n", "`r"
    {
        UA_line := Trim(A_LoopField, " `t")
        if (UA_line = "")
            continue
        if RegExMatch(UA_line, "^(#{1,3} |<!--|- \*\*(Created|Updated|Captured|Window|App|Folder|Explorer Path|Screenshot):)")
            continue
        UA_line := RegExReplace(UA_line, "^[-*] ", "")
        if (StrLen(UA_line) > 100)
            UA_line := SubStr(UA_line, 1, 97) . "..."
        return UA_line
    }
    return "No text preview"
}

UA_InboxPopulate(UA_query := "") {
    Global UA_InboxEntries, UA_InboxRowMap
    Global ogcUA_InboxList, ogcTextUA_InboxCount, ogcTextUA_InboxDetailType
    Global ogcTextUA_InboxDetailTitle, ogcTextUA_InboxDetailMeta, ogcEditUA_InboxDetail
    ;Gui, InboxGui:Default ; V1toV2: removed, but applied
    V1toV2_LineFill := true ; remove me after inspection
    ;Gui, ListView, UA_InboxList ; V1toV2: removed, but applied
    V1toV2_LineFill := true ; remove me after inspection
    ogcUA_InboxList.Delete()
    UA_InboxRowMap := []
    UA_queryLower := UA_ToLower(UA_query)
    UA_visibleCount := 0

    for UA_entryIndex, UA_entry in UA_InboxEntries {
        UA_searchText := UA_entry.type . " " . UA_entry.when . " " . UA_entry.title . " " . UA_entry.preview . " " . UA_entry.content
        UA_searchText := UA_ToLower(UA_searchText)
        if (UA_queryLower != "" && !InStr(UA_searchText, UA_queryLower))
            continue
        UA_visibleCount++
        UA_InboxRowMap[UA_visibleCount] := UA_entryIndex ;  V1toV2: Invalid Index errors?, try 'UA_InboxRowMap.Push(<val>)'
        ogcUA_InboxList.Add("", UA_entry.type, UA_entry.when, UA_entry.preview)
    }

    ogcUA_InboxList.ModifyCol(1, 92)
    ogcUA_InboxList.ModifyCol(2, 138)
    ogcUA_InboxList.ModifyCol(3, "AutoHdr")
    ogcTextUA_InboxCount.Value := UA_visibleCount " captures  Â·  Ctrl+F to search  Â·  Esc to close"
    ogcTextUA_InboxDetailType.Value := "SELECT AN ENTRY"
    ogcTextUA_InboxDetailTitle.Value := "Inbox detail"
    ogcTextUA_InboxDetailMeta.Value := "Search or select a capture to read it here."
    ogcEditUA_InboxDetail.Value := ""
}

UA_InboxShowSelected() {
    Global UA_InboxEntries, UA_InboxRowMap
    Global ogcUA_InboxList, ogcTextUA_InboxDetailType, ogcTextUA_InboxDetailTitle
    Global ogcTextUA_InboxDetailMeta, ogcEditUA_InboxDetail
    if !UA_Inbox_IsLive()
        return
    ;Gui, InboxGui:Default ; V1toV2: removed, but applied
    V1toV2_LineFill := true ; remove me after inspection
    ;Gui, ListView, UA_InboxList ; V1toV2: removed, but applied
    V1toV2_LineFill := true ; remove me after inspection
    UA_row := ogcUA_InboxList.GetNext(0)
    if (!UA_row)
        return
    UA_entry := UA_InboxEntries[UA_InboxRowMap[UA_row]]
    ogcTextUA_InboxDetailType.Value := UA_entry.type
    ogcTextUA_InboxDetailTitle.Value := UA_entry.title
    ogcTextUA_InboxDetailMeta.Value := UA_entry.when . "  Â·  " . UA_entry.path
    ogcEditUA_InboxDetail.Value := UA_entry.content
}

UA_InboxLayout(UA_width, UA_height) {
    Global ogcEditUA_InboxSearch, ogcUA_InboxList, ogcTextUA_InboxDetailType
    Global ogcTextUA_InboxDetailTitle, ogcTextUA_InboxDetailMeta, ogcEditUA_InboxDetail
    if !UA_Inbox_IsLive()
        return
    UA_leftWidth := Floor(UA_width * 0.55)
    UA_rightX := UA_leftWidth + 40
    UA_rightWidth := UA_width - UA_rightX - 20
    UA_listHeight := UA_height - 163
    UA_detailHeight := UA_height - 221
    ogcEditUA_InboxSearch.Move(, , UA_leftWidth)
    ogcUA_InboxList.Move(, , UA_leftWidth, UA_listHeight)
    ogcTextUA_InboxDetailType.Move(UA_rightX, , UA_rightWidth)
    ogcTextUA_InboxDetailTitle.Move(UA_rightX, , UA_rightWidth)
    ogcTextUA_InboxDetailMeta.Move(UA_rightX, , UA_rightWidth)
    ogcEditUA_InboxDetail.Move(UA_rightX, , UA_rightWidth, UA_detailHeight)
}

UA_InboxFilter(A_GuiEvent := "", A_GuiControl := "", Info := "", *) {
    Global ogcEditUA_InboxSearch
    if !UA_Inbox_IsLive()
        return
    UA_inboxQuery := ogcEditUA_InboxSearch.Value
    UA_InboxPopulate(UA_inboxQuery)
}

UA_InboxListHandler(A_GuiEvent := "", A_GuiControl := "", Info := "", *) {
    if (A_GuiEvent = "DoubleClick")
        UA_InboxShowSelected()
}

InboxGuiSize(thisGui := "", MinMax := "", A_GuiWidth := "", A_GuiHeight := "") {
    if (MinMax != 1) && UA_Inbox_IsLive(thisGui)
        UA_InboxLayout(A_GuiWidth, A_GuiHeight)
}

InboxGuiClose(*) {
    global InboxGui, ogcUA_InboxList, ogcEditUA_InboxSearch
    oldGui := InboxGui
    InboxGui := 0, ogcUA_InboxList := 0, ogcEditUA_InboxSearch := 0
    if IsObject(oldGui)
        try oldGui.Destroy()
}
