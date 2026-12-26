; File Triage: inspect an exact destination before applying a change.
; Undo covers successful moves/renames in this session, not Delete.
global UA_TriagePending := 0
global UA_TriageUndoRecord := 0
global UA_TriageHistory := []
global UA_TriageOutcomes := Map()
global UA_TriageSlot := 1
global UA_TriageSortMode := "Smart"
global UA_TriageBusy := false
global UA_TriageControls := Map()
global UA_TriageStatusMessage := ""
global UA_TriageInfoGui := 0
global UA_TriageRenameMode := false
global UA_TriageRenameVisible := true
global UA_TriageLayout := []
global UA_TriageShown := false

UA_StartFileTriage() {
    sourceDir := ""
    if WinActive("ahk_class CabinetWClass") || WinActive("ahk_class #32770") || WinActive("ahk_class EVERYTHING_(1.5a)")
        sourceDir := UA_getCurrentExplorerPath()
    else {
        userProfile := EnvGet("USERPROFILE")
        sourceDir := userProfile "\Downloads"
        if userProfile = "" || !DirExist(sourceDir)
            sourceDir := A_Desktop
    }
    return UA_TriageStartFolder(sourceDir)
}

UA_TriageStartFolder(sourceDir) {
    global UA_TriageQueue, UA_TriageIndex, UA_TriageSourceDir, UA_TriageProjectDir
    global UA_TriagePending, UA_TriageUndoRecord, UA_TriageBusy, UA_TriageControls, UA_TriageStatusMessage
    global UA_TriageHistory, UA_TriageOutcomes
    global UA_TriageSlot, UA_TriageSortMode
    global UA_TriageRenameMode, UA_TriageRenameVisible, UA_TriageLayout, UA_TriageShown
    global TriageGui, ogcTextUA_TriageCounter, ogcEditUA_TriageCurrentPath
    if UA_TriageBusy || UA_TriageBatchRunning
        return false
    if !DirExist(sourceDir) {
        MsgBox("Could not determine a valid triage folder.", "File Triage", 48)
        return false
    }
    queue := []
    loop files sourceDir "\*.*", "FD"
        if A_LoopFileName != "_Archive" && A_LoopFileName != "_RenameLater" && A_LoopFileName != "_Sorted"
            queue.Push(A_LoopFilePath)
    TriageGuiGuiClose()
    UA_TriageQueue := queue, UA_TriageIndex := 1, UA_TriageSourceDir := RTrim(sourceDir, "\")
    UA_TriageProjectDir := IniRead(UA_GetConfigPath("Triage.ini"), "Destinations", "Project", "")
    if DirExist(UA_TriageProjectDir) && IniRead(UA_GetConfigPath("Triage.ini"), "Destinations", "Slot1", "") = ""
        IniWrite(UA_TriageProjectDir, UA_GetConfigPath("Triage.ini"), "Destinations", "Slot1")
    UA_TriagePending := 0, UA_TriageUndoRecord := 0, UA_TriageHistory := [], UA_TriageOutcomes := Map()
    UA_TriageControls := Map(), UA_TriageStatusMessage := "Choose an action or destination."
    UA_TriageRenameMode := false, UA_TriageRenameVisible := true, UA_TriageLayout := [], UA_TriageShown := false
    UA_TriageSlot := 1
    UA_TriageWorkspace_Init()
    UA_TriageWorkspace_Resume(queue)
    if !UA_TriageQueue.Length {
        ToolTip("No items to triage in " sourceDir)
        SetTimer(UA_RemoveToolTip, -2000)
        return false
    }
    UA_TriageSortInit()
    UA_TriageSortMode := IniRead(UA_GetConfigPath("Triage.ini"), "Sorting", "Mode", "Smart")
    if !UA_TriageSortModes().Has(UA_TriageSortMode)
        UA_TriageSortMode := "Smart"
    UA_TriageBuildNameGroups()
    ; Use the standard Windows caption and close button (ToolWindow uses a compact caption).
    g := TriageGui := Gui("+AlwaysOnTop", "File Triage Mode")
    g.MarginX := 12, g.MarginY := 8
    Theme.ApplyWindow(g)
    g.OnEvent("Close", TriageGuiGuiClose)
    g.OnEvent("Escape", TriageGuiGuiClose)
    ogcTextUA_TriageCounter := g.Add("Text", "xm w590 h38")
    ogcEditUA_TriageCurrentPath := g.Add("Edit", "xm y+8 w700 h28 ReadOnly c" Theme.Get("TextSecondary") " Background" Theme.Get("Input"))
    g.SetFont("s10 c" Theme.Get("TextPrimary"))
    UA_TriageWorkspace_AddHeader(g)
    UA_TriageControls["Archive"] := g.Add("Button", "xm y+6 w82 h30", "Archive")
    UA_TriageControls["Delete"] := g.Add("Button", "x+8 w82 h30", "Delete")
    UA_TriageControls["Project"] := g.Add("Button", "x+8 w82 h30", "Project")
    UA_TriageControls["RenameLater"] := g.Add("Button", "x+8 w100 h30", "Rename later")
    UA_TriageControls["Rename"] := g.Add("Button", "x+8 w82 h30", "Rename")
    UA_TriageControls["Skip"] := g.Add("Button", "x+8 w66 h30", "Skip")
    UA_TriageControls["Open"] := g.Add("Button", "x+8 w106 h30", "Open folder")
    for label, action in Map("Archive", "archive", "Delete", "delete", "Project", "project", "RenameLater", "rename_later", "Rename", "rename", "Skip", "skip", "Open", "open_folder")
        UA_TriageControls[label].OnEvent("Click", UA_TriageApplyAction.Bind(action))
    g.Add("Text", "xm y+8 w700", "Next action")
    UA_TriageControls["Preview"] := g.Add("Edit", "xm y+6 w700 h48 ReadOnly Multi c" Theme.Get("TextSecondary") " Background" Theme.Get("Input"))
    UA_TriageControls["NameLabel"] := g.Add("Text", "xm y+6 w90 h28 Hidden", "New name:")
    UA_TriageControls["Name"] := g.Add("Edit", "x+8 w602 h28 Hidden Disabled c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
    UA_TriageControls["Name"].OnEvent("Change", UA_TriageRenameChanged)
    UA_TriageControls["Apply"] := g.Add("Button", "xm y+8 w160 h32 Default", "Apply")
    UA_TriageControls["Undo"] := g.Add("Button", "x+8 w200 h32", "Undo")
    UA_TriageControls["ChooseProject"] := g.Add("Button", "x+8 w190 h32", "Find destination...")
    g.Add("Button", "x+8 w90 h32", "Close").OnEvent("Click", TriageGuiGuiClose)
    UA_TriageControls["Apply"].OnEvent("Click", UA_TriageApplyPending)
    UA_TriageControls["Undo"].OnEvent("Click", UA_TriageUndo)
    UA_TriageControls["ChooseProject"].OnEvent("Click", UA_TriageWorkspace_Destinations)
    UA_TriageControls["Revisit"] := g.Add("Button", "xm y+6 w190 h30", "Revisit skipped items")
    UA_TriageControls["Revisit"].OnEvent("Click", UA_TriageRevisitSkipped)
    UA_TriageControls["Summary"] := g.Add("Text", "x+12 w498 h26 +0x4000 c" Theme.Get("TextSecondary"))
    destinationHint := g.Add("Text", "xm y+8 w700", "Destinations")
    destinationHint.GetPos(, &destinationY, , &destinationHeight)
    destinationY += destinationHeight + 6
    loop 6 {
        slot := A_Index
        columnX := 12 + Mod(slot - 1, 2) * 354
        rowY := destinationY + Floor((slot - 1) / 2) * 32
        UA_TriageControls["Destination" slot] := g.Add("Button", "x" columnX " y" rowY " w346 h28", "")
        UA_TriageControls["Destination" slot].OnEvent("Click", UA_TriageDestinationClick.Bind(slot))
    }
    UA_TriageRefreshDestinations()
    UA_TriageControls["SortMode"] := g.Add("DropDownList", "xm y+8 w168", ["Smart", "Category", "File type", "Size", "Name pattern", "AI"])
    UA_TriageControls["SortMode"].Choose(UA_TriageSortMode)
    UA_TriageControls["SortMode"].OnEvent("Change", UA_TriageSortModeChanged)
    UA_TriageControls["SortCurrent"] := g.Add("Button", "x+6 w166 h30", "Suggest current")
    UA_TriageControls["SortCurrent"].OnEvent("Click", UA_TriageApplyAction.Bind("suggested"))
    UA_TriageControls["SortBatch"] := g.Add("Button", "x+6 w174 h30", "Batch review...")
    UA_TriageControls["SortBatch"].OnEvent("Click", UA_TriageBatchReview)
    g.Add("Button", "x+6 w174 h30", "Sorting rules...").OnEvent("Click", UA_TriageRulesShow)
    UA_TriageControls["Suggestion"] := g.Add("Edit", "xm y+6 w700 h26 ReadOnly -Multi -TabStop c" Theme.Get("TextSecondary") " Background" Theme.Get("Input"))
    UA_TriageWorkspace_AddFooter(g)
    UA_TriageControls["Status"] := g.Add("Text", "xm y+8 w700 h44 c" Theme.Get("TextSecondary"))
    UA_TriageControls["Info"] := g.Add("Button", "x624 y8 w88 h28", "Info...")
    UA_TriageControls["Info"].OnEvent("Click", UA_TriageShowInfo)
    UA_TriageControls["Name"].GetPos(, &renameY, , &renameHeight)
    for ctrl in g {
        ctrl.GetPos(&x, &y, &width, &height)
        if y >= renameY + renameHeight
            UA_TriageLayout.Push([ctrl, x, y, width, height])
    }
    UA_TriageRefreshView()
    Theme.ApplyControls(g)
    g.Show("AutoSize")
    UA_TriageShown := true
    if UA_TriageWorkspace.Expanded
        UA_TriageWorkspace_ShowPreview()
    return true
}

UA_TriageStatus(message) {
    global UA_TriageControls, UA_TriageStatusMessage
    UA_TriageStatusMessage := message
    if UA_TriageControls.Has("Status")
        UA_TriageControls["Status"].Value := message
    return false
}

UA_TriageCurrent() {
    global UA_TriageQueue, UA_TriageIndex
    return UA_TriageIndex >= 1 && UA_TriageIndex <= UA_TriageQueue.Length ? UA_TriageQueue[UA_TriageIndex] : ""
}

UA_TriageRefreshView() {
    global UA_TriageQueue, UA_TriageIndex, UA_TriageSourceDir, UA_TriagePending, UA_TriageUndoRecord
    global UA_TriageControls, UA_TriageBusy, UA_TriageStatusMessage
    global UA_TriageHistory, UA_TriageOutcomes
    global TriageGui, ogcTextUA_TriageCounter, ogcEditUA_TriageCurrentPath
    UA_TriageWorkspace_NormalizeIndex()
    if !IsObject(TriageGui)
        return
    current := UA_TriageCurrent()
    if current != "" {
        SplitPath(current, &name)
        ogcTextUA_TriageCounter.Value := "Item " UA_TriageIndex " of " UA_TriageQueue.Length "`n" name
        ogcEditUA_TriageCurrentPath.Value := current
    } else {
        ogcTextUA_TriageCounter.Value := "No matching remaining items"
        ogcEditUA_TriageCurrentPath.Value := "Clear filters, revisit skipped items or undo a move to continue."
        UA_TriagePending := 0
    }
    validPlan := IsObject(UA_TriagePending) && UA_TriagePending["Source"] = current
    if validPlan
        UA_TriageControls["Preview"].Value := "Action: " UA_TriagePending["Label"] "`r`nDestination: " UA_TriagePending["Destination"]
    else
        UA_TriageControls["Preview"].Value := current = "" ? "Triage complete." : "Choose an action or destination."
    for label in ["Archive", "Delete", "Project", "RenameLater", "Rename", "Skip", "Open", "ChooseProject"]
        UA_TriageControls[label].Enabled := current != "" && !UA_TriageBusy
    UA_TriageControls["Apply"].Enabled := validPlan && !UA_TriageBusy
    UA_TriageControls["Apply"].Text := !validPlan ? "Apply & Next" : UA_TriagePending["Action"] = "delete" ? "Recycle item" : "Apply & Next"
    UA_TriageControls["Undo"].Enabled := IsObject(UA_TriageUndoRecord) && UA_TriageUndoRecord["Identity"] != "" && !UA_TriageBusy
    UA_TriageControls["Undo"].Text := UA_TriageHistory.Length ? "Undo (" UA_TriageHistory.Length ")" : "Undo"
    UA_TriageSetRenameVisible(UA_TriageRenameMode && current != "")
    UA_TriageControls["Status"].Value := UA_TriageStatusMessage
    skipped := 0, completed := 0, unavailable := 0
    for path in UA_TriageQueue {
        if UA_TriageOutcomes.Has(path) {
            if UA_TriageOutcomes[path] = "skip"
                skipped++
            else
                completed++
        } else if !FileExist(path)
            unavailable++
    }
    if UA_TriageControls.Has("Summary") {
        percent := Round(100 * (completed + skipped + unavailable) / Max(1, UA_TriageQueue.Length))
        UA_TriageControls["Revisit"].Enabled := skipped > 0 && !UA_TriageBusy
        detail := current != "" ? UA_TriageDetails(current, true) : "Complete"
        UA_TriageControls["Summary"].Value := percent "% | " completed " done | " skipped " skipped | " (UA_TriageQueue.Length - completed - skipped - unavailable) " remaining" (unavailable ? " | " unavailable " missing" : "") " | " detail
        if UA_TriageControls.Has("SortCurrent") {
            UA_TriageControls["SortCurrent"].Text := UA_TriageSortMode = "AI" ? "AI current..." : "Suggest current"
            UA_TriageControls["SortBatch"].Text := UA_TriageSortMode = "AI" ? "AI organize..." : "Batch review..."
        }
        if UA_TriageControls.Has("Suggestion") {
            try {
                suggestion := current != "" ? UA_TriageSuggest(current) : 0
                UA_TriageControls["Suggestion"].Value := IsObject(suggestion) ? suggestion["Reason"] (suggestion["Folder"] != "" ? " | " suggestion["Folder"] : "") : "No current item."
            } catch as err
                UA_TriageControls["Suggestion"].Value := err.Message
        }
        UA_TriageControls["Status"].Value := UA_TriageStatusMessage
    }
    UA_TriageWorkspace_Refresh(current)
}

UA_TriageSetRenameVisible(visible) {
    global UA_TriageRenameVisible, UA_TriageControls, UA_TriageLayout, UA_TriageShown, TriageGui, UA_TriageBusy
    UA_TriageControls["Name"].Visible := visible
    UA_TriageControls["NameLabel"].Visible := visible
    UA_TriageControls["Name"].Enabled := visible && !UA_TriageBusy
    if UA_TriageRenameVisible = visible
        return
    UA_TriageRenameVisible := visible
    for item in UA_TriageLayout
        item[1].Move(item[2], item[3] - (visible ? 0 : 34), item[4], item[5])
    if UA_TriageShown {
        TriageGui.GetPos(&x, &y)
        TriageGui.Show("AutoSize NA x" x " y" y)
    }
}

UA_TriageDestinationClick(slot, *) {
    return GetKeyState("Shift", "P") ? UA_TriageChooseSlot(slot) : UA_TriageDestination(slot)
}

UA_TriagePickFolder(initial, title, owner := unset) {
    global TriageGui
    dialogOwner := IsSet(owner) ? owner : TriageGui
    if IsObject(dialogOwner)
        dialogOwner.Opt("+OwnDialogs")
    try return FileSelect("D2", initial, title)
    finally {
        if IsObject(dialogOwner)
            dialogOwner.Opt("-OwnDialogs")
    }
}

UA_TriageShowInfo(*) {
    global UA_TriageInfoGui, UA_TriageHistory, UA_TriageUndoRecord, TriageGui
    UA_TriageCloseInfo()
    if !IsObject(TriageGui)
        return
    labels := UA_Settings_ShortcutLabels(), text := "SHORTCUTS`r`n"
    for action in [["triage_archive", "Archive"], ["triage_delete", "Delete to Recycle Bin"], ["triage_project", "Project"], ["triage_rename_later", "Rename later"], ["triage_n", "Rename"], ["triage_skip", "Skip"], ["triage_open_folder", "Open folder"], ["triage_Enter", "Apply selected action"], ["triage_^z", "Undo (repeat for earlier moves)"], ["triage_suggest", "Suggest current"], ["triage_revisit", "Revisit skipped items"], ["triage_previous", "Previous item"], ["triage_next", "Next item"], ["triage_preview", "Toggle preview"], ["triage_find_destination", "Find destination"], ["triage_rename_move", "Rename and move"]] {
        key := UA_Settings_ActionShortcut(action[1], "", labels)
        text .= (key != "" ? key : "No shortcut") "  —  " action[2] "`r`n"
    }
    text .= "`r`nDESTINATIONS`r`nClick a folder button to choose it. Shift+click changes its folder using the Windows folder picker (address bar and search).`r`n"
    loop 6 {
        key := labels.Get("triage_destination_" A_Index, "")
        text .= (key != "" ? key : "No shortcut") "  —  Destination " A_Index "`r`n"
    }
    text .= "`r`nUNDO AND SORTING`r`nMoves and renames can be undone across resumed sessions when the item identity is still valid. Deleted items are restored through the Recycle Bin.`r`n"
    text .= "Batch review opens a preview of remaining top-level items matching the active filters. Sort all confident moves every high-confidence file in one reviewed batch; items needing attention and subfolders remain untouched. Sort selected applies only to visible checked files. Repeat Ctrl+Z to undo successful moves."
    if IsObject(UA_TriageUndoRecord)
        text .= "`r`n`r`nNext undo restores: " UA_TriageUndoRecord["Source"] "`r`n" UA_TriageHistory.Length " move(s)/rename(s) in history."
    if UA_TriageCurrent() != ""
        text .= "`r`n`r`nCurrent file: " UA_TriageDetails(UA_TriageCurrent())
    g := UA_TriageInfoGui := Gui("+Owner" TriageGui.Hwnd, "File Triage — Info")
    Theme.ApplyWindow(g)
    helpText := g.Add("Edit", "xm w580 h350 ReadOnly Multi -TabStop c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"), text)
    closeButton := g.Add("Button", "xm y+10 w100 h30 Default", "Close")
    closeButton.OnEvent("Click", UA_TriageCloseInfo)
    g.OnEvent("Close", UA_TriageCloseInfo), g.OnEvent("Escape", UA_TriageCloseInfo)
    Theme.ApplyControls(g), g.Show()
    SendMessage(0xB1, 0, 0, , "ahk_id " helpText.Hwnd)
    closeButton.Focus()
}

UA_TriageCloseInfo(*) {
    global UA_TriageInfoGui
    if IsObject(UA_TriageInfoGui)
        UA_TriageInfoGui.Destroy()
    UA_TriageInfoGui := 0
}

UA_TriageCategory(path) {
    if DirExist(path)
        return "Folders"
    SplitPath(path, , , &ext)
    ext := StrLower(ext)
    for category, extensions in Map("Images", "png jpg jpeg gif bmp webp tif tiff heic svg", "Documents", "pdf doc docx xls xlsx ppt pptx txt md csv rtf odt", "Video", "mp4 mkv mov avi webm", "Audio", "mp3 wav flac m4a ogg", "Archives", "zip rar 7z tar gz", "Code", "ahk ps1 py js ts html css json xml yaml yml ini")
        if InStr(" " extensions " ", " " ext " ") && ext != ""
            return category
    return "Other"
}

UA_TriageRefreshDestinations() {
    global UA_TriageControls
    loop 6 {
        path := IniRead(UA_GetConfigPath("Triage.ini"), "Destinations", "Slot" A_Index, "")
        if UA_TriageControls.Has("Destination" A_Index) {
            SplitPath(RTrim(path, "\"), &name)
            UA_TriageControls["Destination" A_Index].Text := A_Index ": " (path != "" ? (name != "" ? name : path) : "Not configured")
        }
    }
}

UA_TriageRememberSlot(slot, path) {
    if slot < 1 || slot > 6 || !DirExist(path)
        throw Error("Choose an existing folder for destination slots 1-6.")
    IniWrite(path, UA_GetConfigPath("Triage.ini"), "Destinations", "Slot" slot)
    UA_TriageRefreshDestinations()
}

UA_TriageChooseSlot(slot, *) {
    global UA_TriageSlot, UA_TriageControls, UA_TriageSourceDir, UA_TriageBusy
    if UA_TriageBusy || UA_TriageBatchRunning
        return false
    UA_TriageSlot := slot
    initial := IniRead(UA_GetConfigPath("Triage.ini"), "Destinations", "Slot" slot, "")
    chosen := UA_TriagePickFolder(DirExist(initial) ? initial : UA_TriageSourceDir, "Choose folder for destination " UA_TriageSlot)
    if chosen = ""
        return false
    try {
        UA_TriageRememberSlot(UA_TriageSlot, chosen)
        return UA_TriageDestination(UA_TriageSlot)
    } catch as err
        return UA_TriageStatus(err.Message)
}

UA_TriageDestination(slot, *) {
    global UA_TriageProjectDir, UA_TriageSlot, UA_TriageControls, UA_TriageBusy
    if UA_TriageBusy || UA_TriageBatchRunning || !UA_ModuleEnabled("File Triage Mode") || UA_TriageCurrent() = ""
        return false
    path := IniRead(UA_GetConfigPath("Triage.ini"), "Destinations", "Slot" slot, "")
    if !DirExist(path)
        return UA_TriageStatus("Shift+click destination " slot " to choose its folder.")
    UA_TriageSlot := slot, UA_TriageProjectDir := path
    try IniWrite(path, UA_GetConfigPath("Triage.ini"), "Destinations", "Project")
    catch as err
        UA_Diag_Record("File Triage Mode", "Remember project destination", err)
    return UA_TriageApplyAction("project")
}

UA_TriageDetails(path, compact := false) {
    if path = ""
        return "Project: " (UA_TriageProjectDir != "" ? UA_TriageProjectDir : "Not selected")
    try {
        isFolder := InStr(FileGetAttrib(path), "D")
        SplitPath(path, , , &ext)
        size := isFolder ? "Folder" : (ext != "" ? StrUpper(ext) " file" : "File") " | " Round(FileGetSize(path) / 1024, 1) " KB"
        return compact ? size : size " | Modified " FormatTime(FileGetTime(path, "M"), "yyyy-MM-dd HH:mm")
    } catch
        return "File details unavailable."
}

UA_TriageRevisitSkipped(*) {
    global UA_TriageOutcomes, UA_TriageQueue, UA_TriageIndex, UA_TriagePending, UA_TriageBusy
    global UA_TriageRenameMode
    if UA_TriageBusy || UA_TriageBatchRunning || !UA_ModuleEnabled("File Triage Mode")
        return false
    first := 0
    for index, path in UA_TriageQueue {
        if UA_TriageOutcomes.Has(path) && UA_TriageOutcomes[path] = "skip" {
            UA_TriageOutcomes.Delete(path)
            if UA_TriageWorkspace.SkippedIdentity.Has(path)
                UA_TriageWorkspace.SkippedIdentity.Delete(path)
            if !first && FileExist(path)
                first := index
        }
    }
    if !first
        return UA_TriageStatus("No skipped items are available to revisit.")
    UA_TriageIndex := Min(UA_TriageIndex, first), UA_TriagePending := 0
    UA_TriageRenameMode := false
    UA_TriageStatus("Skipped items returned to the queue."), UA_TriageRefreshView()
    UA_TriageWorkspace_Save()
    return true
}

UA_TriagePlan(action, newName := "") {
    global UA_TriageSourceDir, UA_TriageProjectDir, UA_TriageIndex
    source := UA_TriageCurrent()
    if source = "" || !FileExist(source)
        throw Error("The current item is no longer available.")
    SplitPath(source, &name, &parent)
    destination := "", label := "", identity := UA_TriageIdentity(source)
    switch action {
        case "archive":
            destination := UA_GetUniquePath(UA_TriageSourceDir "\_Archive\" FormatTime(, "yyyy-MM") "\" name)
            label := "Archive"
        case "project":
            if !DirExist(UA_TriageProjectDir)
                throw Error("Choose a project folder first.")
            if StrLower(RTrim(UA_TriageProjectDir, "\")) = StrLower(RTrim(parent, "\"))
                throw Error("Choose a destination folder different from the source folder.")
            destination := UA_GetUniquePath(UA_TriageProjectDir "\" name)
            label := "Move to project"
        case "rename_later":
            destination := UA_GetUniquePath(UA_TriageSourceDir "\_RenameLater\" name)
            label := "Move to Rename later"
        case "suggested":
            suggestion := UA_TriageSuggest(source)
            if suggestion["Folder"] = ""
                throw Error(suggestion["Reason"])
            if StrLower(RTrim(suggestion["Folder"], "\")) = StrLower(RTrim(parent, "\"))
                throw Error("The suggested destination is already the source folder.")
            destination := UA_GetUniquePath(suggestion["Folder"] "\" name)
            label := suggestion["Reason"]
        case "rename", "rename_move":
            if newName = "" || StrLen(newName) > 255 || RegExMatch(newName, '[<>:"/\\|?*\x00-\x1F]') || RegExMatch(newName, "[ .]$")
                || RegExMatch(newName, "i)^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)")
                throw Error("Enter a valid file or folder name, without a path or trailing dots/spaces.")
            if action = "rename" && StrLower(newName) = StrLower(name)
                throw Error("Enter a different name.")
            targetFolder := action = "rename_move" ? UA_TriageWorkspace.RenameFolder : parent
            if !DirExist(targetFolder)
                throw Error("Choose an existing destination folder.")
            if StrLower(RTrim(targetFolder, "\")) = StrLower(RTrim(parent, "\")) && StrLower(newName) = StrLower(name)
                throw Error("Choose a different name or destination.")
            destination := UA_GetUniquePath(RTrim(targetFolder, "\") "\" newName)
            label := action = "rename_move" ? "Rename and move" : "Rename"
        case "delete":
            destination := "Recycle Bin (restore deleted items from there)"
            label := "Delete to Recycle Bin"
        default: throw Error("Unknown triage action: " action)
    }
    if action != "delete" && InStr(FileGetAttrib(source), "D")
        && InStr(StrLower(destination) "\", StrLower(RTrim(source, "\")) "\") = 1
        throw Error("A folder cannot be moved into itself or one of its subfolders.")
    return Map("Action", action, "Label", label, "Source", source, "Destination", destination,
        "SourceIdentity", identity, "Index", UA_TriageIndex)
}

UA_TriageApplyAction(action, *) {
    global UA_TriagePending, UA_TriageProjectDir, UA_TriageControls, UA_TriageBusy, UA_TriageIndex
    global UA_TriageOutcomes
    global UA_TriageRenameMode
    if UA_TriageBusy || UA_TriageBatchRunning || !UA_ModuleEnabled("File Triage Mode")
        return false
    if IsObject(UA_TriageAI.Dialog)
        return false
    if action = "suggested" && UA_TriageSortMode = "AI"
        return UA_TriageAI_Open("triage_ai", true)
    source := UA_TriageCurrent()
    if source = ""
        return false
    if action != "open_folder"
        UA_TriageRenameMode := action = "rename" || action = "rename_move"
    if action != "rename_move" && action != "open_folder"
        UA_TriageWorkspace.RenameFolder := ""
    UA_TriageSetRenameVisible(UA_TriageRenameMode)
    if action = "skip" {
        UA_TriageOutcomes[source] := "skip"
        UA_TriageWorkspace.SkippedIdentity[source] := UA_TriageIdentity(source)
        UA_TriagePending := 0, UA_TriageIndex++
        UA_TriageStatus("Skipped item."), UA_TriageRefreshView()
        UA_TriageWorkspace_Save()
        return true
    }
    if action = "open_folder" {
        Run('explorer.exe /select,"' source '"')
        return true
    }
    if action = "project" && !DirExist(UA_TriageProjectDir)
        return UA_TriageChooseProject()
    if action = "rename" || action = "rename_move" {
        SplitPath(source, &name)
        UA_TriagePending := 0
        if UA_TriageControls.Has("Name") {
            UA_TriageControls["Name"].Value := name
            UA_TriageControls["Name"].Enabled := true
            UA_TriageControls["Name"].Focus()
            SendMessage(0x00B1, 0, -1, , "ahk_id " UA_TriageControls["Name"].Hwnd)
            UA_TriageControls["Preview"].Value := "Enter a new name to preview the destination."
            UA_TriageControls["Apply"].Enabled := false
        }
        UA_TriageStatus("Enter a new name.")
        return true
    }
    try UA_TriagePending := UA_TriagePlan(action)
    catch as err {
        UA_TriagePending := 0
        UA_TriageStatus(err.Message), UA_TriageRefreshView()
        return false
    }
    UA_TriageStatus("Ready: " UA_TriagePending["Label"] "."), UA_TriageRefreshView()
    if UA_TriageWorkspace.Quick && UA_TriageWorkspace_CanQuick(action, source)
        return UA_TriageApplyPending()
    return true
}

UA_TriageChooseProject(*) {
    global UA_TriageProjectDir, UA_TriageSourceDir, UA_TriageBusy
    if UA_TriageBusy || UA_TriageBatchRunning || UA_TriageCurrent() = ""
        return false
    chosen := UA_TriagePickFolder(UA_TriageProjectDir != "" ? UA_TriageProjectDir : UA_TriageSourceDir, "Choose project destination")
    if chosen = ""
        return false
    UA_TriageProjectDir := chosen
    try IniWrite(chosen, UA_GetConfigPath("Triage.ini"), "Destinations", "Project")
    catch as err
        UA_Diag_Record("File Triage Mode", "Remember project destination", err)
    return UA_TriageApplyAction("project")
}

UA_TriageRenameChanged(ctrl, *) {
    global UA_TriagePending, UA_TriageControls, UA_TriageBusy
    if UA_TriageBusy || !UA_TriageControls.Has("Name") || ctrl != UA_TriageControls["Name"] || !ctrl.Enabled
        return
    try {
        renameAction := UA_TriageWorkspace.RenameFolder != "" ? "rename_move" : "rename"
        UA_TriagePending := UA_TriagePlan(renameAction, ctrl.Value)
        UA_TriageControls["Preview"].Value := "Action: " UA_TriagePending["Label"] "`r`nDestination: " UA_TriagePending["Destination"]
        UA_TriageControls["Apply"].Enabled := true
        UA_TriageControls["Apply"].Text := "Apply & Next"
        UA_TriageStatus("Ready: " UA_TriagePending["Label"] ".")
    } catch as err {
        UA_TriagePending := 0
        UA_TriageControls["Preview"].Value := err.Message
        UA_TriageControls["Apply"].Enabled := false
    }
}

; Capture the directory entry's identity, including links. Creation time guards
; against a deleted file's index being reused for a replacement.
UA_TriageIdentity(path) {
    handle := DllCall("CreateFileW", "WStr", path, "UInt", 0x80, "UInt", 7, "Ptr", 0,
        "UInt", 3, "UInt", 0x02200000, "Ptr", 0, "Ptr")
    if handle = -1
        return ""
    try {
        info := Buffer(52, 0)
        if !DllCall("GetFileInformationByHandle", "Ptr", handle, "Ptr", info)
            return ""
        if !NumGet(info, 44, "UInt") && !NumGet(info, 48, "UInt")
            return ""
        return Format("{:08X}:{:08X}{:08X}:{:08X}{:08X}", NumGet(info, 28, "UInt"), NumGet(info, 44, "UInt"),
            NumGet(info, 48, "UInt"), NumGet(info, 8, "UInt"), NumGet(info, 4, "UInt"))
    } finally DllCall("CloseHandle", "Ptr", handle)
}

UA_TriageMoveNoReplace(source, destination) {
    if FileExist(destination)
        throw Error("The destination is now occupied. Choose the action again to preview a new destination.")
    if InStr(FileGetAttrib(source), "D")
        DirMove(source, destination, 0)
    else
        FileMove(source, destination, 0)
}

UA_TriageApplyPending(*) {
    global UA_TriagePending, UA_TriageUndoRecord, UA_TriageBusy, UA_TriageIndex
    global UA_TriageHistory, UA_TriageOutcomes
    global UA_TriageRenameMode
    if UA_TriageBusy || (UA_TriageBatchRunning && !UA_TriageBatchDispatch) || !UA_ModuleEnabled("File Triage Mode")
        return false
    if IsObject(UA_TriageAI.Dialog)
        return false
    if !IsObject(UA_TriagePending)
        return UA_TriageStatus("Choose an action and inspect its destination before applying.")
    plan := UA_TriagePending
    UA_TriageBusy := true
    try {
        if plan["Source"] != UA_TriageCurrent() || plan["Index"] != UA_TriageIndex
            throw Error("The current item changed. Choose the action again to preview it.")
        if plan["SourceIdentity"] = "" || UA_TriageIdentity(plan["Source"]) != plan["SourceIdentity"]
            throw Error("The source item changed or cannot be verified. Choose the action again.")
        if plan.Has("ExpectedSize") && (FileGetSize(plan["Source"]) != plan["ExpectedSize"] || FileGetTime(plan["Source"], "M") != plan["ExpectedModified"])
            throw Error("The file changed after auto-sort review. Review the updated suggestions again.")
        if plan.Get("AIPlan", false)
            UA_TriageAI_ValidateApply(plan)
        if plan["Action"] = "delete"
            FileRecycle(plan["Source"])
        else {
            if FileExist(plan["Destination"])
                throw Error("The previewed destination is now occupied. Choose the action again for a new preview.")
            SplitPath(plan["Destination"], , &parent)
            DirCreate(parent)
            UA_TriageMoveNoReplace(plan["Source"], plan["Destination"])
            UA_TriageUndoRecord := Map("Source", plan["Source"], "Destination", plan["Destination"],
                "Index", plan["Index"], "Label", plan["Label"], "Identity", UA_TriageIdentity(plan["Destination"]))
            UA_TriageHistory.Push(UA_TriageUndoRecord)
        }
        UA_TriageOutcomes[plan["Source"]] := plan["Action"]
        UA_TriageWorkspace_Record(plan)
        UA_TriagePending := 0, UA_TriageIndex++
        UA_TriageRenameMode := false
        UA_TriageWorkspace.RenameFolder := ""
        UA_TriageStatus(plan["Action"] = "delete" ? "Sent to Recycle Bin. Restore deleted items from the Recycle Bin." : "Completed: " plan["Label"] ". Undo is available for this operation.")
        if IsObject(UA_TriageUndoRecord) && UA_TriageUndoRecord["Identity"] = ""
            UA_TriageStatus("Move completed, but this location does not provide an item identity that can be safely undone.")
        return true
    } catch as err {
        UA_TriagePending := 0
        UA_TriageStatus(err.Message)
        UA_Diag_Record("File Triage Mode", "Apply " plan["Label"], err)
        return false
    } finally {
        UA_TriageBusy := false
        try UA_TriageRefreshView()
        finally UA_TriageWorkspace_Save()
    }
}

UA_TriageUndo(*) {
    global UA_TriageUndoRecord, UA_TriagePending, UA_TriageBusy, UA_TriageIndex
    global UA_TriageHistory, UA_TriageOutcomes
    global UA_TriageRenameMode
    if UA_TriageBusy || UA_TriageBatchRunning || !UA_ModuleEnabled("File Triage Mode")
        return false
    if IsObject(UA_TriageAI.Dialog)
        return false
    if !IsObject(UA_TriageUndoRecord)
        return UA_TriageStatus("No move or rename is available to undo in this session.")
    operation := UA_TriageUndoRecord
    UA_TriageBusy := true
    try {
        if FileExist(operation["Source"])
            throw Error("Cannot undo: the original path is occupied. Nothing was overwritten.")
        if operation["Identity"] = "" || UA_TriageIdentity(operation["Destination"]) != operation["Identity"]
            throw Error("Cannot undo: the moved item is missing, has been replaced, or cannot be verified.")
        SplitPath(operation["Source"], , &parent)
        if !DirExist(parent)
            throw Error("Cannot undo: the original parent folder is no longer available.")
        UA_TriageMoveNoReplace(operation["Destination"], operation["Source"])
        if UA_TriageOutcomes.Has(operation["Source"])
            UA_TriageOutcomes.Delete(operation["Source"])
        if UA_TriageHistory.Length
            UA_TriageHistory.Pop()
        UA_TriageIndex := Min(UA_TriageIndex, operation["Index"])
        UA_TriageUndoRecord := UA_TriageHistory.Length ? UA_TriageHistory[-1] : 0, UA_TriagePending := 0
        UA_TriageRenameMode := false
        UA_TriageStatus("Undid " operation["Label"] ". The restored item is ready to triage again.")
        return true
    } catch as err {
        UA_TriageStatus(err.Message)
        UA_Diag_Record("File Triage Mode", "Undo last move/rename", err)
        return false
    } finally {
        UA_TriageBusy := false
        try UA_TriageRefreshView()
        finally UA_TriageWorkspace_Save()
    }
}

UA_GetUniquePath(path) {
    if !FileExist(path)
        return path
    SplitPath(path, &name, &dir, &ext, &stem)
    suffix := 2
    loop {
        candidate := dir "\" (ext != "" ? stem " (" suffix ")." ext : name " (" suffix ")")
        if !FileExist(candidate)
            return candidate
        suffix++
    }
}

UA_TriageArchive(*) => UA_TriageApplyAction("archive")
UA_TriageDelete(*) => UA_TriageApplyAction("delete")
UA_TriageProject(*) => UA_TriageApplyAction("project")
UA_TriageRenameLater(*) => UA_TriageApplyAction("rename_later")
UA_TriageSkip(*) => UA_TriageApplyAction("skip")
UA_TriageOpenFolder(*) => UA_TriageApplyAction("open_folder")

TriageGuiGuiClose(*) {
    global TriageGui, UA_TriageControls
    if UA_TriageBusy || UA_TriageBatchRunning
        return false
    UA_TriageAI_Close()
    if IsObject(TriageGui)
        UA_TriageWorkspace_Save()
    UA_TriageWorkspace_CloseAux()
    UA_TriageBatchClose(), UA_TriageRulesClose(), UA_TriageCloseInfo()
    g := TriageGui
    TriageGui := 0, UA_TriageControls := Map()
    if IsObject(g)
        try g.Destroy()
}

UA_TriageShortcutsActive() {
    global TriageGui, UA_TriageControls
    if UA_TriageBatchRunning || !UA_ModuleEnabled("File Triage Mode") || !IsObject(TriageGui) || !WinActive("ahk_id " TriageGui.Hwnd)
        return false
    triageFocus := DllCall("GetFocus", "Ptr")
    for field in ["Name", "FilterExt", "FilterSize", "FilterAge", "SortMode", "Mode"]
        if UA_TriageControls.Has(field) && (triageFocus = UA_TriageControls[field].Hwnd
            || DllCall("IsChild", "Ptr", UA_TriageControls[field].Hwnd, "Ptr", triageFocus))
            return false
    return true
}

; Triage shortcuts are registered by Unified Assist Settings for customization.
