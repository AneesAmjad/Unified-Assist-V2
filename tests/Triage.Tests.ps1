param([string]$AhkPath = 'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe')
$ErrorActionPreference = 'Stop'
$sourcePath = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) '1- Running'
$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('UnifiedAssist-triage-test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $testRoot
Copy-Item -LiteralPath (Join-Path $sourcePath 'Modules'), (Join-Path $sourcePath 'Lib') -Destination $testRoot -Recurse
$utf8 = [System.Text.UTF8Encoding]::new($false)
$sharedPath = Join-Path $testRoot 'Modules\sharedUtils.ahk'
$shared = [System.IO.File]::ReadAllText($sharedPath).Replace('A_MyDocuments "\UnifiedAssist"', 'A_ScriptDir "\TestData"')
[System.IO.File]::WriteAllText($sharedPath, $shared, $utf8)
$main = [System.IO.File]::ReadAllText((Join-Path $sourcePath 'Unified-Assist-v2.ahk')).Replace('#SingleInstance Force', '#SingleInstance Off')
$main = $main.Replace('Tray := A_TrayMenu', "UA_Triage_TestRun()`r`nExitApp()`r`nTray := A_TrayMenu")
$pickerObserver = [IO.File]::ReadAllText((Join-Path $sourcePath 'Unified-Assist-v2.ahk')).Replace('#SingleInstance Force', '#SingleInstance Off')
$pickerObserver = $pickerObserver.Replace('Tray := A_TrayMenu', "UA_TriageObservePicker()`r`nExitApp()`r`nTray := A_TrayMenu")
$observerCode = @'

UA_TriageObservePicker() {
    hwnd := WinWait("Triage modern picker test ahk_pid " A_Args[1],, 5)
    if !hwnd
        ExitApp(1)
    Sleep(150)
    inventory := ""
    for control in WinGetControls(hwnd)
        inventory .= control "`n"
    FileAppend(inventory, A_ScriptDir "\picker-controls.txt", "UTF-8")
    token := Gdip_Startup(), bitmap := Gdip_BitmapFromHWND(hwnd)
    Gdip_SaveBitmapToFile(bitmap, A_ScriptDir "\modern-folder-picker.png")
    Gdip_DisposeImage(bitmap), Gdip_Shutdown(token)
    PostMessage(0x10, 0, 0, , "ahk_id " hwnd)
}
'@
[IO.File]::WriteAllText((Join-Path $testRoot 'PickerObserver.ahk'), $pickerObserver + $observerCode, $utf8)
$checks = @'

#Warn All, StdOut
UA_TriageAssert(condition, message) {
    if !condition
        throw Error(message)
    FileAppend("PASS " message "`n", "*")
}
UA_TriageTestQueue(paths, folder) {
    global UA_TriageQueue, UA_TriageIndex, UA_TriageSourceDir, UA_TriageProjectDir, UA_TriagePending, UA_TriageUndoRecord
    global UA_TriageHistory, UA_TriageOutcomes
    global UA_TriageRenameMode
    UA_TriageQueue := paths, UA_TriageIndex := 1, UA_TriageSourceDir := folder
    UA_TriageProjectDir := "", UA_TriagePending := 0, UA_TriageUndoRecord := 0
    UA_TriageHistory := [], UA_TriageOutcomes := Map()
    UA_TriageRenameMode := false
    UA_TriageBuildNameGroups()
    UA_TriageRefreshView()
}
UA_Triage_TestRun() {
    global UA_TriagePending, UA_TriageUndoRecord, UA_TriageIndex, UA_TriageControls, UA_TriageProjectDir, TriageGui
    try {
        root := A_ScriptDir "\Fixtures", DirCreate(root)
        source := root "\report.txt", FileAppend("original", source)
        UA_TriageAssert(UA_TriageStartFolder(root), "Triage window opens")
        UA_TriageAssert(!UA_TriageControls["Name"].Visible, "Rename row is hidden initially")
        Run('"' A_AhkPath '" "' A_ScriptDir '\PickerObserver.ahk" ' DllCall("GetCurrentProcessId", "UInt"),, "Hide", &observerPid)
        picked := UA_TriagePickFolder(root, "Triage modern picker test")
        UA_TriageAssert(picked = "", "Canceling the modern folder picker leaves the destination unchanged")
        pickerControls := FileRead(A_ScriptDir "\picker-controls.txt", "UTF-8")
        UA_TriageAssert(InStr(pickerControls, "Breadcrumb") && InStr(pickerControls, "Search"), "Modern folder picker includes address navigation and search")
        UA_TriageTestQueue([source], root)
        UA_TriageAssert(UA_TriageApplyAction("archive"), "Archive produces a preview")
        destination := UA_TriagePending["Destination"]
        UA_TriageAssert(FileExist(source) && !FileExist(destination), "Preview does not move the source")
        SplitPath(destination, , &archiveFolder)
        UA_TriageAssert(!DirExist(archiveFolder), "Preview does not create destination folders")
        UA_TriageAssert(InStr(UA_TriageControls["Preview"].Value, destination), "GUI shows the exact planned destination")
        UA_TriageAssert(UA_TriageApplyPending(), "Applying the archive preview moves the file")
        UA_TriageAssert(!FileExist(source) && FileRead(destination) = "original", "Archive uses the previewed path")
        UA_TriageAssert(UA_TriageControls["Undo"].Enabled && IsObject(TriageGui), "Undo stays available after the final item")
        FileAppend(" + edited", destination)
        UA_TriageAssert(UA_TriageUndo(), "Archive can be undone")
        UA_TriageAssert(FileRead(source) = "original + edited" && !FileExist(destination), "Undo restores the path while preserving later content edits")
        UA_TriageAssert(UA_TriageIndex = 1 && !IsObject(UA_TriageUndoRecord), "Undo returns the item to the queue and consumes the undo record")
        DirCreate(archiveFolder), FileAppend("keep existing", destination)
        UA_TriageApplyAction("archive")
        uniqueDestination := UA_TriagePending["Destination"]
        UA_TriageAssert(uniqueDestination != destination && InStr(uniqueDestination, " (2)"), "Collision suffix is visible before applying")
        UA_TriageAssert(UA_TriageApplyPending(), "Collision-safe archive succeeds")
        UA_TriageAssert(FileRead(destination) = "keep existing", "Existing destination file is preserved")
        FileAppend("new original", source)
        UA_TriageAssert(!UA_TriageUndo(), "Occupied original path blocks undo")
        UA_TriageAssert(FileRead(source) = "new original" && FileExist(uniqueDestination), "Blocked undo overwrites nothing")
        FileMove(source, source ".occupied", 0)
        UA_TriageAssert(UA_TriageUndo(), "Undo can be retried after resolving an original-path collision")
        UA_TriageApplyAction("rename_later")
        stagingDestination := UA_TriagePending["Destination"]
        UA_TriageAssert(UA_TriageApplyPending() && InStr(stagingDestination, "\_RenameLater\"), "Rename later stages a move to the correct folder")
        UA_TriageAssert(UA_TriageUndo(), "Rename later move can be undone")
        UA_TriageApplyAction("rename")
        UA_TriageAssert(UA_TriageControls["Name"].Visible, "Rename row appears only while renaming")
        UA_TriageControls["Name"].Value := "renamed.txt"
        UA_TriageRenameChanged(UA_TriageControls["Name"])
        renameDestination := UA_TriagePending["Destination"]
        UA_TriageAssert(renameDestination = root "\renamed.txt" && FileExist(source), "Rename preview shows the exact new name")
        UA_TriageAssert(UA_TriageApplyPending() && FileExist(renameDestination), "Rename applies")
        UA_TriageAssert(UA_TriageUndo() && FileExist(source), "Rename can be undone")
        UA_TriageAssert(!UA_TriageControls["Name"].Visible, "Rename row collapses after apply and undo")
        for invalid in ["CON.txt", "a/b.txt", "bad?.txt", "trailing.", "report.txt", ".."] {
            rejected := false
            try UA_TriagePlan("rename", invalid)
            catch
                rejected := true
            UA_TriageAssert(rejected, "Invalid or unchanged rename is rejected: " invalid)
        }
        project := A_ScriptDir "\Project", DirCreate(project)
        UA_TriageProjectDir := project
        UA_TriageApplyAction("project")
        projectDestination := UA_TriagePending["Destination"]
        UA_TriageAssert(UA_TriageApplyPending() && FileExist(projectDestination), "Project preview moves to the selected folder")
        FileMove(projectDestination, projectDestination ".genuine", 0)
        FileAppend("replacement", projectDestination)
        UA_TriageAssert(!UA_TriageUndo(), "Replacement at the moved path blocks undo")
        UA_TriageAssert(!FileExist(source) && FileRead(projectDestination) = "replacement", "Undo does not restore an unrelated replacement")
        FileMove(projectDestination, projectDestination ".replacement", 0)
        FileMove(projectDestination ".genuine", projectDestination, 0)
        UA_TriageAssert(UA_TriageUndo(), "Restoring the genuine item allows undo")
        UA_TriageApplyAction("archive")
        previewed := UA_TriagePending["Destination"]
        FileAppend("appeared after preview", previewed)
        UA_TriageAssert(!UA_TriageApplyPending(), "Destination appearing after preview blocks applying")
        UA_TriageAssert(FileExist(source) && FileRead(previewed) = "appeared after preview", "Stale preview preserves both source and new destination")
        UA_TriageAssert(!IsObject(UA_TriagePending), "Failed apply requires a fresh preview")
        UA_TriageApplyAction("rename_later")
        FileMove(source, source ".old-source", 0)
        FileAppend("different source", source)
        UA_TriageAssert(!UA_TriageApplyPending() && FileRead(source) = "different source", "Source replacement after preview blocks applying")
        folder := root "\Sample folder", DirCreate(folder), FileAppend("nested content", folder "\child.txt")
        UA_TriageTestQueue([folder], root)
        UA_TriageApplyAction("archive")
        folderDestination := UA_TriagePending["Destination"]
        UA_TriageAssert(UA_TriageApplyPending() && FileExist(folderDestination "\child.txt"), "Folders can be moved without losing children")
        UA_TriageAssert(UA_TriageUndo() && FileRead(folder "\child.txt") = "nested content", "Folder move can be undone")
        childProject := folder "\Nested project", DirCreate(childProject)
        UA_TriageProjectDir := childProject
        UA_TriageAssert(!UA_TriageApplyAction("project"), "Moving a folder into its own subtree is rejected")
        UA_TriageTestQueue([source, folder], root)
        UA_TriageApplyAction("rename_later"), UA_TriageApplyPending()
        record := UA_TriageUndoRecord
        UA_TriageApplyAction("skip")
        UA_TriageAssert(UA_TriageUndoRecord = record && UA_TriageUndo(), "Skip retains the previous move's undo record")
        UA_TriageApplyAction("delete")
        UA_TriageAssert(InStr(UA_TriagePending["Destination"], "Recycle Bin") && FileExist(source), "Delete is previewed without recycling during preview")
        UA_TriageApplyAction("rename")
        UA_TriageControls["Name"].Focus()
        UA_TriageAssert(!UA_TriageShortcutsActive(), "Rename typing does not trigger single-letter triage commands")
        firstFile := root "\first.txt", secondFile := root "\second.txt", thirdFile := root "\third.txt"
        FileAppend("first", firstFile), FileAppend("second", secondFile), FileAppend("third", thirdFile)
        UA_TriageTestQueue([firstFile, secondFile, thirdFile], root)
        UA_TriageApplyAction("archive"), UA_TriageApplyPending()
        firstMoved := UA_TriageUndoRecord["Destination"]
        UA_TriageApplyAction("archive"), UA_TriageApplyPending()
        secondMoved := UA_TriageUndoRecord["Destination"]
        UA_TriageApplyAction("skip")
        UA_TriageAssert(InStr(UA_TriageControls["Summary"].Value, "100%") && UA_TriageControls["Revisit"].Enabled, "Progress includes sorted and skipped items")
        UA_TriageAssert(UA_TriageUndo() && FileExist(secondFile) && FileExist(firstMoved), "First undo restores only the latest moved file")
        UA_TriageAssert(UA_TriageUndo() && FileExist(firstFile) && !FileExist(firstMoved) && !FileExist(secondMoved), "Repeated undo restores earlier moved files")
        UA_TriageApplyAction("archive"), UA_TriageApplyPending()
        UA_TriageApplyAction("archive"), UA_TriageApplyPending()
        UA_TriageAssert(UA_TriageCurrent() = "", "Previously skipped files are not revisited during undo replay")
        UA_TriageAssert(UA_TriageRevisitSkipped() && UA_TriageCurrent() = thirdFile, "Revisit restores skipped items without replaying completed moves")
        UA_TriageAssert(InStr(UA_TriageControls["Summary"].Value, "TXT file") && !InStr(UA_TriageControls["Summary"].Value, "`n"), "Progress and file details share one line")
        UA_TriageApplyAction("skip")
        UA_TriageAssert(UA_TriageControls["Undo"].Enabled, "History remains available when revisited items finish")
        UA_TriageTestQueue([thirdFile], root)
        UA_TriageRememberSlot(3, project)
        UA_TriageAssert(IniRead(UA_GetConfigPath("Triage.ini"), "Destinations", "Slot3") = project, "Destination slots persist in the Documents configuration")
        UA_TriageAssert(UA_TriageDestination(3) && UA_TriagePending["Destination"] = project "\third.txt", "Destination shortcuts preview the selected saved folder")
        UA_TriageAssert(FileExist(thirdFile) && !FileExist(project "\third.txt"), "Selecting a destination slot never moves files without Apply")
        UA_TriageApplyAction("suggested")
        suggested := UA_TriagePending["Destination"]
        UA_TriageAssert(suggested = root "\_Sorted\Documents\third.txt" && !DirExist(root "\_Sorted"), "File-type suggestion previews its destination without creating folders")
        UA_TriageAssert(UA_TriageApplyPending() && FileExist(suggested) && UA_TriageUndo(), "Suggested move applies and participates in undo history")
        UA_TriageAssert(UA_TriageCategory("photo.PNG") = "Images" && UA_TriageCategory("song.mp3") = "Audio" && UA_TriageCategory("unknown.custom") = "Other", "Suggestions classify extensions case-insensitively")
        UA_TriageAssert(!UA_TriageControls.Has("FilePreview") && !UA_TriageControls.Has("Image") && !UA_TriageControls.Has("Slot"), "Content previews and destination dropdown are removed")
        loop 6
            UA_TriageAssert(UA_TriageControls["Destination" A_Index].Visible, "Destination " A_Index " is visible without opening a dropdown")
        UA_TriageAssert(InStr(UA_TriageControls["Destination3"].Text, "Project"), "Saved destination displays its folder name at a glance")
        UA_Settings_Define()
        foundBinding := false
        for binding in UA_Settings_Bindings {
            if binding["Id"] = "triage_destination_3" {
                foundBinding := !binding["Fixed"] && binding["Default"] = "3"
                UA_TriageControls["Archive"].Focus()
                WinActivate("ahk_id " TriageGui.Hwnd)
                UA_TriageAssert(UA_Settings_Active(binding), "Destination shortcut is active in the triage window")
                UA_TriageApplyAction("rename")
                UA_TriageControls["Name"].Focus()
                UA_TriageAssert(!UA_Settings_Active(binding), "Destination shortcuts do not intercept rename typing")
            }
        }
        UA_TriageAssert(foundBinding, "Destination shortcuts can be customized through Unified Assist Settings")
        UA_TriageTestSorting(root, project)
        UA_TriageTestAI(root)
        UA_TriageTestQueue([thirdFile], root)
        DllCall("RedrawWindow", "Ptr", TriageGui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
        token := Gdip_Startup(), bitmap := Gdip_BitmapFromHWND(TriageGui.Hwnd)
        Gdip_SaveBitmapToFile(bitmap, A_ScriptDir "\triage-compact.png")
        Gdip_DisposeImage(bitmap), Gdip_Shutdown(token)
        UA_TriageApplyAction("rename")
        UA_TriageControls["Name"].Value := "final-name.txt"
        UA_TriageRenameChanged(UA_TriageControls["Name"])
        DllCall("RedrawWindow", "Ptr", TriageGui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
        token := Gdip_Startup(), bitmap := Gdip_BitmapFromHWND(TriageGui.Hwnd)
        Gdip_SaveBitmapToFile(bitmap, A_ScriptDir "\triage-preview.png")
        Gdip_DisposeImage(bitmap), Gdip_Shutdown(token)
        UA_TriageShowInfo()
        DllCall("RedrawWindow", "Ptr", UA_TriageInfoGui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
        token := Gdip_Startup(), bitmap := Gdip_BitmapFromHWND(UA_TriageInfoGui.Hwnd)
        Gdip_SaveBitmapToFile(bitmap, A_ScriptDir "\triage-info.png")
        Gdip_DisposeImage(bitmap), Gdip_Shutdown(token)
        TriageGuiGuiClose()
        UA_TriageAssert(!IsObject(TriageGui), "Triage closes without retaining destroyed controls")
        FileAppend("ALL TRIAGE CHECKS PASSED`n", "*")
    } catch as err {
        FileAppend("FAIL " err.Message " at " err.File ":" err.Line "`n" err.Stack "`n", "*")
        ExitApp(1)
    }
}

UA_TriageTestSorting(root, project) {
    global UA_TriageRules, UA_TriageRulesError, UA_TriageSortMode, UA_TriageBatchPlans, UA_TriageBatchList
    global UA_TriageRuleControls, UA_TriageHistory, UA_TriageControls, UA_TriagePending
    global UA_TriageBatchControls, UA_TriageBatchRows
    sortFolder := root "\Sorting fixtures", DirCreate(sortFolder)
    first := sortFolder "\Invoice_001.pdf", second := sortFolder "\Invoice_002.pdf"
    unknown := sortFolder "\misc.unclassified", medium := sortFolder "\sample.zip"
    FileAppend("one", first), FileAppend("two", second), FileAppend("unknown", unknown)
    mediumHandle := FileOpen(medium, "w"), mediumHandle.Length := 1048576, mediumHandle.Close()
    UA_TriageTestQueue([first, second, unknown, medium], sortFolder)
    UA_TriageSortMode := "Smart"
    UA_TriageAssert(UA_TriageGlobMatches("Invoice_001.PDF", "invoice_???.pdf") && !UA_TriageGlobMatches("InvoiceXpdf", "Invoice.pdf"), "Filename wildcards match case-insensitively and escape regex punctuation")
    UA_TriageAssert(UA_TriageNameKey(first) = "invoice" && UA_TriageNameKey("Report-v2.pdf") = "report", "Shared filename groups remove counters and version suffixes")
    inferred := UA_TriageSuggest(first)
    UA_TriageAssert(InStr(inferred["Folder"], "\Names\invoice") && !inferred["Certain"], "Smart filename inference explains its grouping and requires explicit batch selection")
    UA_TriageAssert(InStr(UA_TriageSuggest(first, "Category")["Folder"], "\Documents"), "Category strategy groups documents")
    UA_TriageAssert(InStr(UA_TriageSuggest(first, "File type")["Folder"], "\Types\PDF"), "File-type strategy separates extensions")
    UA_TriageAssert(InStr(UA_TriageSuggest(first, "Size")["Folder"], "Small") && InStr(UA_TriageSuggest(medium, "Size")["Folder"], "Medium"), "Size strategy respects the 1 MB boundary")
    UA_TriageAssert(UA_TriageSuggest(unknown, "Name pattern")["Folder"] = "", "Filename-only strategy leaves unmatched files for manual sorting")
    rule := Map("pattern", "Invoice*.pdf", "destination", project, "category", "Documents", "extensions", ".pdf", "minMB", 0, "maxMB", 0, "enabled", true)
    UA_TriageRulesCommit([rule]), UA_TriageSortInit()
    UA_TriageAssert(UA_TriageRules.Length = 1 && UA_TriageRules[1]["extensions"] = "pdf", "Sorting rules persist and reload from the Documents data folder")
    suggestion := UA_TriageSuggest(first)
    UA_TriageAssert(suggestion["Folder"] = project && suggestion["Certain"] && InStr(suggestion["Reason"], "Saved rule"), "Explicit rule takes priority over inferred filename groups")
    restricted := rule.Clone(), restricted["minMB"] := 1
    UA_TriageRulesCommit([restricted])
    UA_TriageAssert(UA_TriageSuggest(first)["Folder"] != project, "Minimum-size condition prevents a rule from matching smaller files")
    otherFolder := root "\Different rule folder", DirCreate(otherFolder)
    conflict := rule.Clone(), conflict["destination"] := otherFolder
    UA_TriageRulesCommit([rule, conflict])
    UA_TriageAssert(UA_TriageSuggest(first)["Folder"] = "" && InStr(UA_TriageSuggest(first)["Reason"], "Conflicting"), "Conflicting rule destinations are never chosen arbitrarily")
    UA_TriageBatchReview()
    UA_TriageBatchControls["Filter"].Choose("Needs attention"), UA_TriageBatchPopulate()
    UA_TriageAssert(UA_TriageBatchList.GetCount() = 3 && UA_TriageBatchPlans[UA_TriageBatchRows[1]]["Destination"] = "", "Conflicts remain visible in the attention filter")
    UA_TriageBatchClose()
    UA_TriageRulesCommit([rule])
    plans := UA_TriageBatchBuild()
    UA_TriageAssert(plans.Length = 4 && plans[1]["Certain"] && !plans[3]["Certain"], "Batch planning includes explanations and leaves unknown categories unchecked")
    UA_TriageAssert(FileExist(first) && !FileExist(plans[1]["Destination"]), "Batch planning has no file-system side effects")
    UA_TriageBatchReview()
    UA_TriageBatchList.Modify(0, "-Check")
    UA_TriageBatchList.Modify(3, "Check")
    UA_TriageBatchControls["Filter"].Choose("Ready to sort"), UA_TriageBatchPopulate()
    UA_TriageAssert(UA_TriageBatchList.GetCount() = 2 && !UA_TriageBatchList.GetNext(0, "Checked"), "Hidden checked files are excluded from the visible group")
    UA_TriageAssert(UA_TriageBatchApply() = 0 && FileExist(unknown), "Applying an empty visible selection never moves hidden checked files")
    UA_TriageBatchControls["Filter"].Choose("Needs attention"), UA_TriageBatchPopulate()
    UA_TriageAssert(UA_TriageBatchRows.Length = 1 && UA_TriageBatchRows[1] = 3 && UA_TriageBatchList.GetNext(0, "Checked") = 1, "Filter preserves check state and maps visible rows to the correct original file")
    UA_TriageBatchControls["Filter"].Choose("Ready to sort"), UA_TriageBatchPopulate()
    UA_TriageBatchSelect(true)
    UA_TriageAssert(UA_TriageBatchApply() = 2 && FileExist(unknown), "Group selection moves only the two visible matching files")
    UA_TriageAssert(UA_TriageUndo() && UA_TriageUndo(), "Filtered batch moves retain undo support")
    UA_TriageBatchClose()
    child := sortFolder "\Child folder", DirCreate(child), FileAppend("nested", child "\keep.txt")
    UA_TriageTestQueue([first, child], sortFolder)
    UA_TriageBatchReview()
    UA_TriageBatchControls["Filter"].Choose("Folders"), UA_TriageBatchPopulate()
    UA_TriageBatchSelect(true)
    UA_TriageAssert(UA_TriageBatchList.GetCount() = 1 && UA_TriageBatchApply() = 0 && FileExist(child "\keep.txt"), "Folders are visible but cannot be accidentally selected for automatic moves")
    UA_TriageBatchClose()
    UA_TriageTestQueue([first, second, unknown, medium], sortFolder)
    UA_TriageBatchReview()
    UA_TriageBatchList.Modify(0, "-Check"), UA_TriageBatchList.Modify(1, "Check")
    UA_TriageBatchSaveRule()
    UA_TriageAssert(UA_TriageRuleControls["Pattern"].Value = "Invoice_001.pdf" && UA_TriageRuleControls["Destination"].Value = project, "Save choice opens a reviewable rule draft without immediately saving it")
    UA_TriageRulesClose(), UA_TriageBatchClose()
    overrideFolder := root "\Override", DirCreate(overrideFolder)
    FileAppend("existing", overrideFolder "\misc.unclassified")
    UA_TriageBatchReview(), UA_TriageBatchList.Modify(0, "-Check")
    UA_TriageBatchControls["Filter"].Choose("Needs attention"), UA_TriageBatchPopulate()
    UA_TriageBatchSelect(true), UA_TriageBatchSetDestination(overrideFolder)
    UA_TriageBatchControls["Filter"].Choose("Ready to sort"), UA_TriageBatchPopulate()
    UA_TriageAssert(UA_TriageBatchPlans[3]["Destination"] = overrideFolder "\misc (2).unclassified", "Destination overrides preview a collision-safe path before moving")
    UA_TriageAssert(UA_TriageBatchApply() = 1 && FileRead(overrideFolder "\misc.unclassified") = "existing" && FileExist(first), "Overriding a filtered group moves its original file and preserves existing files")
    UA_TriageAssert(UA_TriageUndo() && FileExist(unknown), "Destination override participates in undo")
    UA_TriageBatchClose()

    UA_TriageBatchReview()
    DllCall("RedrawWindow", "Ptr", UA_TriageBatchGui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
    token := Gdip_Startup(), bitmap := Gdip_BitmapFromHWND(UA_TriageBatchGui.Hwnd)
    Gdip_SaveBitmapToFile(bitmap, A_ScriptDir "\triage-organize-folder.png"), Gdip_DisposeImage(bitmap), Gdip_Shutdown(token)
    UA_TriageBatchList.Modify(0, "-Check"), UA_TriageBatchList.Modify(1, "Check"), UA_TriageBatchList.Modify(2, "Check")
    UA_TriageAssert(UA_TriageBatchApply() = 2 && !FileExist(first) && !FileExist(second) && FileExist(unknown), "Auto-sort moves only the checked files")
    UA_TriageAssert(UA_TriageHistory.Length = 2 && UA_TriageUndo() && UA_TriageUndo() && FileExist(first) && FileExist(second), "Every successful batch move is individually undoable")
    UA_TriageBatchClose()
    UA_TriageBatchReview(), UA_TriageBatchList.Modify(0, "-Check")
    UA_TriageBatchList.Modify(1, "Check"), UA_TriageBatchList.Modify(2, "Check")
    occupied := UA_TriageBatchPlans[1]["Destination"]
    FileAppend("appeared after review", occupied)
    UA_TriageAssert(UA_TriageBatchApply() = 0 && FileExist(first) && FileExist(second) && FileRead(occupied) = "appeared after review", "Batch stops on a stale destination without overwriting or moving later files")
    UA_TriageBatchClose()
    UA_TriageBatchReview(), UA_TriageBatchList.Modify(0, "-Check"), UA_TriageBatchList.Modify(1, "Check")
    FileAppend(" modified since review", first)
    UA_TriageAssert(UA_TriageBatchApply() = 0 && FileExist(first), "Batch refuses stale size-based suggestions when a reviewed file changes")
    UA_TriageBatchClose()
    rulesPath := UA_GetConfigPath("TriageRules.json"), FileMove(rulesPath, rulesPath ".backup")
    FileAppend("broken rules", rulesPath), UA_TriageSortInit()
    rejected := false
    try UA_TriageRulesCommit([])
    catch
        rejected := true
    UA_TriageAssert(rejected && FileRead(rulesPath) = "broken rules", "Unreadable rule configuration is preserved instead of overwritten")
    FileDelete(rulesPath), FileMove(rulesPath ".backup", rulesPath), UA_TriageSortInit()
    UA_TriageRulesShow()
    UA_TriageRuleControls["Pattern"].Value := "*.zip"
    UA_TriageRuleControls["Destination"].Value := project
    UA_TriageRuleSaveEditor()
    UA_TriageAssert(UA_TriageRules.Length = 2, "Rules editor saves new filename rules immediately")
    DllCall("RedrawWindow", "Ptr", UA_TriageRulesGui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
    token := Gdip_Startup(), bitmap := Gdip_BitmapFromHWND(UA_TriageRulesGui.Hwnd)
    Gdip_SaveBitmapToFile(bitmap, A_ScriptDir "\triage-rules.png"), Gdip_DisposeImage(bitmap), Gdip_Shutdown(token)
    UA_TriageRulesClose()
    UA_TriageRulesCommit([])
}

UA_TriageTestAI(root) {
    global UA_TriageBatchPlans, UA_TriageBatchList, UA_TriagePending, UA_TriageIndex
    aiFolder := root "\AI fixtures", DirCreate(aiFolder)
    aiSource := aiFolder "\report.txt", FileAppend("Customer Alpha: invoice", aiSource)
    aiOther := aiFolder "\second.txt", FileAppend("Customer Alpha: quotation", aiOther)
    UA_TriageTestQueue([aiSource, aiOther], aiFolder)
    aiSnapshot := UA_TriageAI_Snapshot(), aiPlans := aiSnapshot["plans"]
    UA_TriageAssert(aiPlans.Length = 2, "AI snapshots eligible files")
    aiRecord := UA_TriageAI_Describe(aiPlans[1], 1, false)
    UA_TriageAssert(!aiRecord.Has("textExcerpt") && !aiRecord.Has("path"), "AI metadata-only does not include excerpts or absolute paths")
    UA_TriageAssert(InStr(UA_TriageAI_Describe(aiPlans[1], 1, true)["textExcerpt"], "Customer Alpha"), "Opt-in AI text uses bounded native extraction")
    aiIds := Map(1, true, 2, true)
    aiItems := UA_TriageAI_Parse(Map("ok", true, "finishReason", "stop", "content", Json.stringify(Map("items", [
        Map("id", 1, "folder", "Alpha/Invoices", "name", "invoice.txt", "reason", "Invoice"),
        Map("id", 2, "folder", "Alpha/Invoices", "name", "invoice.txt", "reason", "Related document")]))), aiIds)
    aiReserved := Map()
    UA_TriageAI_Propose(aiPlans[1], aiItems[1], true, aiReserved)
    UA_TriageAI_Propose(aiPlans[2], aiItems[2], true, aiReserved)
    UA_TriageAssert(aiPlans[1]["Destination"] = aiFolder "\_Sorted\AI\Alpha\Invoices\invoice.txt", "AI proposal stays under the fixed root")
    UA_TriageAssert(InStr(aiPlans[2]["Destination"], "invoice (2).txt") && !aiPlans[1]["Checked"] && !UA_TriageBatchCanAutoSort(aiPlans[1]), "AI collision is reserved and suggestions are not auto-selected")
    UA_TriageAssert(FileExist(aiSource) && !DirExist(aiFolder "\_Sorted"), "AI planning is read-only")
    for aiBad in ["../escape", "C:/escape", "Alpha/CON", "Alpha//Other", "Alpha/.."] {
        aiRejected := false
        try UA_TriageAI_Propose(aiPlans[1].Clone(), Map("folder", aiBad, "name", "", "reason", ""), false, Map())
        catch
            aiRejected := true
        UA_TriageAssert(aiRejected, "Unsafe model folder rejected: " aiBad)
    }
    aiRejected := false
    try UA_TriageAI_Propose(aiPlans[1].Clone(), Map("folder", "Alpha", "name", "invoice.exe", "reason", ""), true, Map())
    catch
        aiRejected := true
    UA_TriageAssert(aiRejected, "AI cannot change extensions")
    aiRejected := false
    try UA_TriageAI_Parse(Map("ok", true, "finishReason", "stop", "content", Json.stringify(Map("items", [aiItems[1], aiItems[1]]))), aiIds)
    catch
        aiRejected := true
    UA_TriageAssert(aiRejected, "Duplicate model IDs are rejected")
    aiRejected := false
    try UA_TriageAI_Parse(Map("ok", true, "finishReason", "length", "content", "{}"), aiIds)
    catch
        aiRejected := true
    UA_TriageAssert(aiRejected, "Truncated model replies are rejected")
    aiRejected := false
    try UA_TriageAI_Parse(Map("ok", true, "finishReason", "stop", "content", Json.stringify(Map("items", [aiItems[1]]))), aiIds)
    catch as aiFailure
        aiRejected := InStr(aiFailure.Message, "1 result(s); expected 2")
    UA_TriageAssert(aiRejected, "Incomplete batch gives explicit expected and received counts")
    aiRecovery := Map("plans", [aiPlans[1].Clone(), aiPlans[2].Clone()], "retryIds", [], "failed", 0, "next", 3)
    aiRecovery["plans"][1]["Destination"] := "", aiRecovery["plans"][2]["Destination"] := ""
    aiRecovery["plans"][1]["Result"] := "Not analyzed", aiRecovery["plans"][2]["Result"] := "Not analyzed"
    UA_TriageAssert(UA_TriageAI_RecoverBatch(aiRecovery, aiIds, Map("ok", true), "Incomplete batch"), "Malformed successful response is recoverable")
    UA_TriageAssert(aiRecovery["retryIds"].Length = 2 && aiRecovery["retryIds"][1] = 1 && aiRecovery["retryIds"][2] = 2 && aiRecovery["next"] = 3 && aiRecovery["failed"] = 0, "Retry queue preserves original IDs and next batch")
    aiRetryId := aiRecovery["retryIds"].RemoveAt(1)
    UA_TriageAssert(UA_TriageAI_RecoverBatch(aiRecovery, Map(aiRetryId, true), Map("ok", true), "Malformed individual reply"), "Rejected singleton does not stop later analysis")
    UA_TriageAssert(aiRecovery["retryIds"].Length = 1 && aiRecovery["retryIds"][1] = 2 && aiRecovery["failed"] = 1 && aiRecovery["plans"][1]["Result"] = "Needs review" && aiRecovery["plans"][1]["Destination"] = "", "Singleton failure stays unchecked and is not queued again")
    aiRecovery["retryIds"].RemoveAt(1)
    UA_TriageAssert(!UA_TriageAI_RecoverBatch(aiRecovery, Map(2, true), Map("ok", false), "Connection failed") && !aiRecovery["retryIds"].Length, "Runtime failures stop instead of repeatedly requesting inference")
    UA_TriageBatchShow(aiPlans, true, "Fixture analysis complete.")
    UA_TriageAssert(!UA_TriageBatchList.GetNext(0, "Checked"), "AI batch review starts with no checked files")
    UA_TriageBatchList.Modify(1, "Check")
    aiDestination := aiPlans[1]["Destination"]
    UA_TriageAssert(UA_TriageBatchApply() = 1 && FileExist(aiDestination) && !FileExist(aiSource), "Reviewed AI suggestion uses the existing mover")
    UA_TriageBatchClose()
    UA_TriageAssert(UA_TriageUndo() && FileExist(aiSource), "AI move and rename uses existing undo")
    FileAppend(" changed", aiOther)
    aiRejected := false
    try UA_TriageAI_ValidateApply(aiPlans[2])
    catch
        aiRejected := true
    UA_TriageAssert(aiRejected && FileExist(aiOther), "Stale AI source snapshot is rejected")
    aiEntry := UA_TriageAI_ValidatePreset(Map("name", "Project docs", "instruction", "Group by project", "includeText", true, "rename", false))
    UA_TriageAI_WritePresets(Map(UA_TriageAI_PresetKey(aiEntry["name"]), aiEntry))
    UA_TriageAssert(UA_TriageAI_Custom(true).Has(UA_TriageAI_PresetKey("project docs")), "AI preset round trip and stable launcher key")
    UA_TriageAI_WritePresets(Map())
}

'@
$harnessPath = Join-Path $testRoot 'Triage.Check.ahk'
[System.IO.File]::WriteAllText($harnessPath, $main + $checks, $utf8)
$outputPath = Join-Path $testRoot 'checks.log'
$errorPath = Join-Path $testRoot 'errors.log'
$process = Start-Process -FilePath $AhkPath -ArgumentList '/ErrorStdOut', ('"' + $harnessPath + '"') -WindowStyle Hidden -RedirectStandardOutput $outputPath -RedirectStandardError $errorPath -PassThru
if (-not $process.WaitForExit(12000)) {
    Stop-Process -Id $process.Id -Force
    Get-Content -LiteralPath $outputPath, $errorPath
    throw "Triage checks timed out. Artifacts: $testRoot"
}
Get-Content -LiteralPath $outputPath, $errorPath
Write-Output "Test artifacts: $testRoot"
if ($process.ExitCode -ne 0) { throw "Triage checks failed: $($process.ExitCode)" }
