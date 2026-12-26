; Native file utilities: the bundled PowerShell worker owns long-running I/O.
; The GUI sends only fixed operations and data via a private request directory.
global UA_FU_Active := false

UA_FU_Selection(sourceHwnd := 0, paths := 0, folderFallback := false) {
    chosen := IsObject(paths) ? paths.Clone() : GetSelectedFilesUniversal(sourceHwnd)
    if !chosen.Length && folderFallback {
        currentFolder := ""
        try currentFolder := UA_GetActiveFolderPath(sourceHwnd)
        if DirExist(currentFolder)
            chosen.Push(currentFolder)
    }
    if !chosen.Length
        throw Error("Select files or folders in Explorer first.")
    safe := [], seen := Map()
    for selectedPath in chosen {
        full := UA_FL_PlainPath(selectedPath)
        key := StrLower(full)
        if !seen.Has(key)
            safe.Push(full), seen[key] := true
    }
    return safe
}

UA_FU_CopyContent(sourceHwnd := 0, paths := 0) {
    try {
        chosen := UA_FU_Selection(sourceHwnd, paths)
        if chosen.Length != 1 || DirExist(chosen[1])
            throw Error("Select one text file.")
        if FileGetSize(chosen[1]) > 4 * 1024 * 1024
            throw Error("Clipboard text is limited to 4 MiB.")
        fileObj := FileOpen(chosen[1], "r", "CP0")
        try {
            fileObj.Pos := 0
            byteCount := fileObj.Length
            if byteCount > 4 * 1024 * 1024
                throw Error("Clipboard text is limited to 4 MiB.")
            raw := Buffer(Max(byteCount, 1), 0)
            if byteCount && fileObj.RawRead(raw, byteCount) != byteCount
                throw Error("File changed while reading.")
        } finally fileObj.Close()
        textValue := UA_FU_DecodeText(raw, byteCount)
        if RegExMatch(textValue, "[\x01-\x08\x0B\x0C\x0E-\x1F]")
            throw Error("The file appears to contain binary data.")
        if textValue = "" && MsgBox("The file is empty. Clear the clipboard?", "Copy File Content", "YesNo") != "Yes"
            return
        A_Clipboard := textValue
        TrayTip("Unified Assist", "Copied file content.")
    } catch as err
        MsgBox(err.Message, "Copy File Content", 48)
}

UA_FU_Properties(sourceHwnd := 0, paths := 0) {
    try chosen := UA_FU_Selection(sourceHwnd, paths)
    catch as err {
        MsgBox(err.Message, "File Properties", 48)
        return
    }
    propsGui := Gui(, "Change File Properties")
    Theme.ApplyWindow(propsGui)
    propsGui.SetFont("s9", "Segoe UI")
    propsGui.Add("Text", "w480", chosen.Length " selected item(s). Only selected items are changed, not their children.")
    attrs := []
    for entry in [["R","Read-only"],["H","Hidden"],["S","System"],["A","Archive"]] {
        propsGui.Add("Text", "xm w140", entry[2])
        attrCtrl := propsGui.Add("DropDownList", "x+10 w260 Choose1", ["Keep unchanged", "Set", "Clear"])
        attrs.Push({flag: entry[1], ctrl: attrCtrl})
    }
    times := []
    for entry in [["C","Creation"],["M","Modified"],["A","Accessed"]] {
        timeCheck := propsGui.Add("CheckBox", "xm w140", entry[2] " time")
        timeCtrl := propsGui.Add("DateTime", "x+10 w260", "yyyy-MM-dd HH:mm:ss")
        times.Push({flag: entry[1], check: timeCheck, ctrl: timeCtrl})
    }
    propsGui.Add("Text", "xm w480 r2", "Hard-linked files are refused: changing their metadata would affect other names. Changes are not automatically undone.")
    propsGui.Add("Button", "xm w140 Default", "Preview / Apply").OnEvent("Click", ApplyProperties)
    propsGui.Add("Button", "x+10 w100", "Cancel").OnEvent("Click", (*) => propsGui.Destroy())
    propsGui.Show()
    Theme.ApplyControls(propsGui)
    ApplyProperties(*) {
        attrSpec := "", changes := []
        for entry in attrs {
            if entry.ctrl.Value > 1
                attrSpec .= (entry.ctrl.Value = 2 ? "+" : "-") entry.flag
        }
        for entry in times
            if entry.check.Value
                changes.Push({flag: entry.flag, stamp: entry.ctrl.Value})
        if attrSpec = "" && !changes.Length {
            MsgBox("Choose at least one property to change.", "File Properties", 48)
            return
        }
        previewText := "Apply to " chosen.Length " item(s)." Chr(10) "Attributes: " (attrSpec = "" ? "unchanged" : attrSpec)
        for change in changes
            previewText .= Chr(10) change.flag ": " FormatTime(change.stamp, "yyyy-MM-dd HH:mm:ss")
        completed := 0
        try {
            for selectedPath in chosen {
                UA_FL_PlainPath(selectedPath)
                if !DirExist(selectedPath) && UA_FL_HardCount(selectedPath) > 1
                    throw Error("Hard-linked file refused: " selectedPath)
            }
            if MsgBox(previewText Chr(10) "Proceed?", "File Properties preview", "YesNo") != "Yes"
                return
            lease := UA_Diag_ExclusiveAcquire("file-operations")
            if !IsObject(lease)
                throw Error("Another file operation is active.")
            try {
                for selectedPath in chosen {
                    UA_FL_PlainPath(selectedPath)
                    if !DirExist(selectedPath) && UA_FL_HardCount(selectedPath) > 1
                        throw Error("Hard-linked file refused: " selectedPath)
                    ; Explicit D or F mode, no recursion.
                    itemMode := DirExist(selectedPath) ? "D" : "F"
                    for change in changes
                        FileSetTime(change.stamp, selectedPath, change.flag, itemMode)
                    if attrSpec != ""
                        FileSetAttrib(attrSpec, selectedPath, itemMode)
                    completed++
                }
            } finally UA_Diag_ExclusiveRelease("file-operations", lease)
            propsGui.Destroy()
            TrayTip("Unified Assist", "Updated " completed " item(s).")
        } catch as err {
            UA_Diag_Record("Folder Management", "File properties", err)
            MsgBox("Fully updated " completed " item(s); a failed item may be partially updated." Chr(10) err.Message, "File Properties", 48)
        }
    }
}

UA_FU_Open(operation, sourceHwnd := 0, paths := 0, autoStart := false) {
    titles := Map("sizes","Folder Sizes", "empty","Find Empty Folders", "duplicates","Find Duplicate Files",
        "hash","Calculate / Verify Checksum", "split","Split File", "join","Join File Parts", "compare","Compare Folders", "select","Advanced File Selection", "structure","Folder Templates / Clone Structure")
    if !titles.Has(operation)
        return
    try {
        chosen := UA_FU_Selection(sourceHwnd, paths, operation = "sizes" || operation = "empty" || operation = "duplicates" || operation = "compare" || operation = "select" || operation = "structure")
        if operation = "structure" && (chosen.Length != 1 || !DirExist(chosen[1]))
            throw Error("Choose one folder.")
        if operation = "compare" {
            if chosen.Length > 2
                throw Error("Select one or two folders.")
            for selectedPath in chosen
                if !DirExist(selectedPath)
                    throw Error("Select folders only.")
        }
        if operation = "sizes" || operation = "empty" {
            for selectedPath in chosen
                if !DirExist(selectedPath)
                    throw Error("Select folders only.")
        } else if operation = "split" || operation = "join" {
            if chosen.Length != 1 || DirExist(chosen[1])
                throw Error("Choose one file.")
        } else if operation = "hash" {
            for selectedPath in chosen
                if DirExist(selectedPath)
                    throw Error("Choose files, not folders.")
        }
    } catch as err {
        MsgBox(err.Message, titles[operation], 48)
        return
    }
    utilityGui := Gui(operation = "sizes" ? "+Resize +MinSize740x530" : "", titles[operation])
    Theme.ApplyWindow(utilityGui)
    utilityGui.SetFont("s9", "Segoe UI")
    selectionLabel := utilityGui.Add("Text", operation = "sizes" ? "x14 y12 w860 h20" : "w680", chosen.Length " selected item(s)")
    selectionCtrl := utilityGui.Add("Edit", operation = "sizes" ? "x14 y34 w860 h48 ReadOnly -Wrap HScroll" : "w680 r3 ReadOnly -Wrap", UA_UnpackJoin(chosen))
    algoCtrl := 0, expectedCtrl := 0, destinationCtrl := 0, splitModeCtrl := 0, partCtrl := 0
    if operation = "hash" {
        utilityGui.Add("Text", "w680", "Algorithm")
        algoCtrl := utilityGui.Add("DropDownList", "w170 Choose3", ["MD5","SHA1","SHA256","SHA512"])
        utilityGui.Add("Text", "w680", "Expected checksum (optional, single file only)")
        expectedCtrl := utilityGui.Add("Edit", "w680")
        expectedCtrl.Enabled := chosen.Length = 1
    }
    if operation = "split" || operation = "join" {
        SplitPath(chosen[1], , &defaultFolder)
        utilityGui.Add("Text", "w680", "Output folder")
        destinationCtrl := utilityGui.Add("Edit", "w560", defaultFolder)
        utilityGui.Add("Button", "x+8 w105", "Browse").OnEvent("Click", (*) => PickFolder())
        if operation = "split" {
            utilityGui.Add("Text", "xm w680", "Split by")
            splitModeCtrl := utilityGui.Add("DropDownList", "w230 Choose1", ["Part size (MiB)", "Number of parts (maximum)"])
            partCtrl := utilityGui.Add("Edit", "x+8 w110 Number", "100")
        } else
            utilityGui.Add("Text", "xm w680", "Select a Unified Assist manifest.json. Output is published only after SHA-256 verification.")
    }
    uaCompareCtrl := 0, uaHashCompare := 0, uaFilterPattern := 0, uaFilterMin := 0, uaFilterMax := 0, uaFilterDays := 0
    if operation = "compare" {
        utilityGui.Add("Text", "xm w680", "Right folder")
        uaCompareCtrl := utilityGui.Add("Edit", "w560", chosen.Length = 2 ? chosen[2] : "")
        utilityGui.Add("Button", "x+8 w105", "Browse").OnEvent("Click", (*) => PickCompare())
        uaHashCompare := utilityGui.Add("CheckBox", "xm w680", "Verify matching-size files by SHA-256 (slower, content-based)")
    }
    if operation = "select" {
        utilityGui.Add("Text", "xm w680", "Filename wildcard (e.g. *.log) or regular expression; blank matches all")
        uaFilterPattern := utilityGui.Add("Edit", "w680", "*")
        uaFilterRegex := utilityGui.Add("CheckBox", "xm w260", "Use regular expression")
        uaFilterAttr := utilityGui.Add("DropDownList", "x+8 w300 Choose1", ["Any attribute","Hidden","ReadOnly","System","Archive"])
        utilityGui.Add("Text", "xm w220", "Minimum MiB")
        utilityGui.Add("Text", "x+8 w220", "Maximum MiB (0 = any)")
        utilityGui.Add("Text", "x+8 w220", "Older than days (0 = any)")
        uaFilterMin := utilityGui.Add("Edit", "xm w220 Number", "0")
        uaFilterMax := utilityGui.Add("Edit", "x+8 w220 Number", "0")
        uaFilterDays := utilityGui.Add("Edit", "x+8 w220 Number", "0")
    }
    if operation = "duplicates"
        utilityGui.Add("Text", "xm w680", "Select independent copies to recycle. Keep at least one verified copy per group; hard-linked names cannot be recycled here.")
    sizeView := 0, reportText := "", uaResultView := 0, uaExtraBtn := 0, uaDupGroups := []
    if operation = "sizes" {
        sizeView := UA_FU_SizeView(utilityGui)
        reportCtrl := 0
        statusCtrl := utilityGui.Add("Text", "x14 y520 w860 h34", "Ready. Start a scan to see the breakdown.")
        startBtn := utilityGui.Add("Button", "x14 y558 w110 h30 Default", "Scan")
        cancelBtn := utilityGui.Add("Button", "x+8 w110 h30 Disabled", "Cancel job")
        copyBtn := utilityGui.Add("Button", "x+8 w110 h30", "Copy report")
    } else if operation = "compare" || operation = "select" || operation = "duplicates" {
        reportCtrl := 0
        uaResultView := UA_FU_ResultList(utilityGui, operation)
        statusCtrl := utilityGui.Add("Text", "xm w680 r2", "Ready.")
        startBtn := utilityGui.Add("Button", "w100 Default", "Scan")
        cancelBtn := utilityGui.Add("Button", "x+8 w95 Disabled", "Cancel job")
        copyBtn := utilityGui.Add("Button", "x+8 w95", "Copy report")
        uaExtraBtn := utilityGui.Add("Button", "x+8 w150 Disabled", operation = "duplicates" ? "Recycle checked..." : operation = "select" ? "Use checked..." : "Copy differences")
        uaExtraBtn.OnEvent("Click", (*) => ResultAction())
    } else {
        reportCtrl := utilityGui.Add("Edit", "xm w680 r13 ReadOnly -Wrap HScroll", "")
        statusCtrl := utilityGui.Add("Text", "w680 r2", "Ready.")
        startBtn := utilityGui.Add("Button", "w110 Default", "Start")
        cancelBtn := utilityGui.Add("Button", "x+8 w110 Disabled", "Cancel job")
        copyBtn := utilityGui.Add("Button", "x+8 w110", "Copy report")
    }
    uaTemplateDirs := 0, uaTemplateName := "", uaTemplateSave := 0, uaTemplateCreate := 0, uaTemplateLoad := 0
    if operation = "structure" {
        uaTemplateSave := utilityGui.Add("Button", "xm w145 Disabled", "Save template...")
        uaTemplateLoad := utilityGui.Add("Button", "x+8 w145", "Load template...")
        uaTemplateCreate := utilityGui.Add("Button", "x+8 w165 Disabled", "Create structure...")
        uaTemplateSave.OnEvent("Click", (*) => SaveStructure())
        uaTemplateLoad.OnEvent("Click", (*) => LoadStructure())
        uaTemplateCreate.OnEvent("Click", (*) => CreateStructure())
    }
    removeBtn := 0
    if operation = "empty"
        removeBtn := utilityGui.Add("Button", "x+8 w160 Disabled", "Remove listed folders")
    closeBtn := utilityGui.Add("Button", operation = "sizes" ? "x+8 w100 h30" : "x+8 w100", "Close")
    closeBtn.OnEvent("Click", (*) => CloseUtility())
    startBtn.OnEvent("Click", (*) => BeginUtility(false))
    cancelBtn.OnEvent("Click", (*) => CancelUtility())
    copyBtn.OnEvent("Click", (*) => CopyUtilityReport())
    if IsObject(removeBtn)
        removeBtn.OnEvent("Click", (*) => BeginUtility(true))
    utilityGui.OnEvent("Close", (*) => CloseUtility())
    utilityGui.OnEvent("Escape", (*) => CloseUtility())
    workerPid := 0, workDir := "", candidates := [], utilityLease := 0, cancelRequested := false
    if IsObject(sizeView) {
        utilityGui.OnEvent("Size", ResizeUtility)
        utilityGui.Show("w888 h658")
    } else
        utilityGui.Show()
    Theme.ApplyControls(utilityGui)
    if autoStart && IsObject(sizeView)
        BeginUtility(false)

    ResizeUtility(guiObj, minMax, winW, winH) {
        if minMax = -1 || !IsObject(sizeView)
            return
        innerW := Max(1, winW - 28)
        selectionLabel.Move(, , innerW)
        selectionCtrl.Move(, , innerW)
        sizeView.Layout(innerW, Max(80, winH - 385))
        statusCtrl.Move(14, winH - 78, innerW, 34)
        startBtn.Move(14, winH - 40)
        cancelBtn.Move(132, winH - 40)
        copyBtn.Move(250, winH - 40)
        closeBtn.Move(winW - 114, winH - 40)
    }
    CopyUtilityReport() {
        valueText := IsObject(reportCtrl) ? reportCtrl.Value : reportText
        if valueText != ""
            A_Clipboard := valueText
    }
    SetUtilityReport(valueText) {
        reportText := valueText
        if IsObject(reportCtrl)
            reportCtrl.Value := valueText
    }

    SaveStructure() {
        if workerPid || !IsObject(uaTemplateDirs)
            return
        try {
            uaTemplateReply := InputBox("Name this folder template.", "Save folder template", "w350 h140", uaTemplateName)
            if uaTemplateReply.Result != "OK"
                return
            uaNewName := Trim(uaTemplateReply.Value)
            if !RegExMatch(uaNewName, "^[a-zA-Z0-9 _.-]{1,60}$")
                throw Error("Use 1–60 letters, numbers, spaces or _ . -.")
            uaSavedTemplates := UA_FU_ReadTemplates()
            if uaSavedTemplates.Has(uaNewName) && MsgBox("Replace existing template?", "Folder templates", "YesNo") != "Yes"
                return
            uaSavedTemplates[uaNewName] := uaTemplateDirs
            UA_Config_Write(UA_GetConfigPath("FolderTemplates.json"), uaSavedTemplates)
            statusCtrl.Text := "Template saved: " uaNewName
        } catch as uaErr
            MsgBox(uaErr.Message, "Folder templates", 48)
    }
    LoadStructure() {
        if workerPid
            return
        try {
            uaSavedTemplates := UA_FU_ReadTemplates()
            if !uaSavedTemplates.Count
                throw Error("No saved templates. Scan a folder and save its structure first.")
            uaTemplateGui := Gui(, "Load folder template")
            Theme.ApplyWindow(uaTemplateGui)
            uaNames := []
            for uaSavedName in uaSavedTemplates
                uaNames.Push(uaSavedName)
            uaPicker := uaTemplateGui.Add("DropDownList", "w360 Choose1", uaNames)
            uaTemplateGui.Add("Button", "w120", "Load").OnEvent("Click", (*) => ApplyLoadedTemplate(uaTemplateGui, uaPicker, uaSavedTemplates))
            uaTemplateGui.Add("Button", "x+8 w120", "Cancel").OnEvent("Click", (*) => uaTemplateGui.Destroy())
            uaTemplateGui.Show()
            Theme.ApplyControls(uaTemplateGui)

        } catch as uaErr
            MsgBox(uaErr.Message, "Folder templates", 48)
    }
    ApplyLoadedTemplate(uaTemplateGui, uaPicker, uaSavedTemplates) {
        if workerPid
            return
        uaTemplateName := uaPicker.Text
        uaTemplateDirs := uaSavedTemplates[uaTemplateName]
        SetUtilityReport(uaTemplateDirs.Length " subdirectories in template " uaTemplateName Chr(10) UA_UnpackJoin(uaTemplateDirs))
        uaTemplateSave.Enabled := true, uaTemplateCreate.Enabled := true
        uaTemplateGui.Destroy()
    }
    CreateStructure() {
        if workerPid || !IsObject(uaTemplateDirs)
            return
        uaParentFolder := DirSelect("", 0, "Choose destination parent")
        if uaParentFolder = ""
            return
        uaTemplateReply := InputBox("New folder name (must not already exist):", "Create folder structure", "w390 h140", uaTemplateName)
        if uaTemplateReply.Result != "OK"
            return
        if MsgBox("Create a new folder structure with " uaTemplateDirs.Length " subdirectories in " uaParentFolder "? No files are copied.", "Create structure", "YesNo") != "Yes"
            return
        BeginUtility(false, 0, Map("op","structure-create","paths",[uaParentFolder],"name",uaTemplateReply.Value,"structure",uaTemplateDirs))
    }
    PickCompare() {
        if workerPid
            return
        uaCompareFolder := DirSelect("", 0, "Select right folder")
        if uaCompareFolder != ""
            uaCompareCtrl.Value := uaCompareFolder
    }
    ResultAction() {
        if workerPid || !IsObject(uaResultView)
            return
        try {
            if operation = "compare" {
                A_Clipboard := uaResultView.Differences()
                return
            }
            if operation = "select" {
                uaSelectedFiles := uaResultView.CheckedPaths()
                if !uaSelectedFiles.Length
                    throw Error("Check at least one file.")
                UA_FU_UseSelection(uaSelectedFiles)
                return
            }
            if operation = "duplicates" {
                uaRemoval := uaResultView.RemovalPlan()
                if !uaRemoval.count
                    throw Error("Check independent duplicate copies to recycle.")
                if MsgBox("Send " uaRemoval.count " checked files to the Recycle Bin? Each group must retain a verified copy. Do not modify files during this operation. Cancel any Windows prompt that offers permanent deletion.", "Recycle duplicates", "YesNo Icon!") != "Yes"
                    return
                BeginUtility(false, uaRemoval.groups)
            }
        } catch as err
            MsgBox(err.Message, titles[operation], 48)
    }

    PickFolder() {
        if workerPid
            return
        selectedDir := DirSelect("", 0, "Select output folder")
        if selectedDir != ""
            destinationCtrl.Value := selectedDir
    }
    BeginUtility(remove, uaRecycleGroups := 0, uaOverride := 0) {
        global UA_FU_Active
        if workerPid || UA_FU_Active {
            MsgBox("Another file utility is active.", titles[operation], 48)
            return
        }
        request := IsObject(uaOverride) ? uaOverride : Map("op", operation, "paths", chosen)
        try {
            if IsObject(uaRecycleGroups) {
                request["op"] := "duplicate-recycle"
                request["groups"] := uaRecycleGroups
            }
            if operation = "compare" {
                uaLeft := UA_FL_PlainPath(chosen[1])
                uaRight := UA_FL_PlainPath(uaCompareCtrl.Value)
                if !DirExist(uaRight) || UA_FL_Overlap(UA_FL_FinalPath(uaLeft), UA_FL_FinalPath(uaRight))
                    throw Error("Choose two existing, non-overlapping folders.")
                request["paths"] := [uaLeft, uaRight]
                request["hashCompare"] := uaHashCompare.Value
            }
            if operation = "select" {
                for uaNumberCtrl in [uaFilterMin, uaFilterMax, uaFilterDays]
                    if !RegExMatch(uaNumberCtrl.Value, "^\d{1,8}$")
                        throw Error("Enter non-negative whole numbers for all filters.")
                request["pattern"] := uaFilterPattern.Value
                request["regex"] := uaFilterRegex.Value
                request["attribute"] := uaFilterAttr.Value = 1 ? "" : uaFilterAttr.Text
                request["minBytes"] := Integer(uaFilterMin.Value) * 1048576
                request["maxBytes"] := Integer(uaFilterMax.Value) * 1048576
                request["olderDays"] := Integer(uaFilterDays.Value)
                if request["olderDays"] > 365000
                    throw Error("Age filter too large.")
            }
            if remove {
                if !candidates.Length
                    return
                if MsgBox("Permanently remove " candidates.Length " listed empty folders? Selected roots and nonempty folders are retained.", "Remove Empty Folders", "YesNo") != "Yes"
                    return
                request["op"] := "empty-remove", request["candidates"] := candidates
            }
            if operation = "hash"
                request["algorithm"] := algoCtrl.Text, request["expected"] := Trim(expectedCtrl.Value)
            if operation = "split" || operation = "join" {
                request["destination"] := UA_FL_PlainPath(destinationCtrl.Value)
                if !DirExist(request["destination"])
                    throw Error("Choose an existing output folder.")
                if operation = "split" {
                    if !RegExMatch(partCtrl.Value, "^\d{1,8}$") || Integer(partCtrl.Value) < 1
                        throw Error("Enter a positive whole number.")
                    partValue := Integer(partCtrl.Value)
                    if splitModeCtrl.Value = 2 && partValue > 10000
                        throw Error("At most 10000 parts.")
                    request["partBytes"] := splitModeCtrl.Value = 1 ? partValue * 1048576 : 0
                    request["partCount"] := splitModeCtrl.Value = 2 ? partValue : 0
                }
            }
            utilityLease := UA_Diag_ExclusiveAcquire("file-operations")
            if !IsObject(utilityLease)
                throw Error("Another file operation is active.")
            UA_FU_Active := true
            workDir := A_Temp "\UA-file-utility-" A_Now "-" Random(100000,999999)
            if !DllCall("Kernel32\CreateDirectoryW", "wstr", workDir, "ptr", 0) {
                workDir := ""
                throw OSError()
            }
            UA_Config_Write(workDir "\request.json", request)
            cmd := UA_PS_WorkerCommand("fileutils", workDir)
            Run(cmd, , "Hide", &workerPid)
            cancelRequested := false
            candidates := []
            startBtn.Enabled := false, cancelBtn.Enabled := true
            if IsObject(removeBtn)
                removeBtn.Enabled := false
            statusCtrl.Text := "Running..."
            SetUtilityReport("")
            if IsObject(sizeView)
                sizeView.Clear()
            if IsObject(uaResultView) {
                uaResultView.Clear()
                uaExtraBtn.Enabled := false
            }
            if operation = "structure" {
                uaTemplateSave.Enabled := false, uaTemplateCreate.Enabled := false, uaTemplateLoad.Enabled := false
                if !IsObject(uaOverride)
                    uaTemplateDirs := 0
            }
            SetTimer(PollUtility, 250)
        } catch as err {
            if !workerPid {
                UA_Diag_ExclusiveRelease("file-operations", utilityLease)
                UA_FU_Active := false
                CleanupUtility()
            }
            UA_Diag_Record("Folder Management", "File utility " operation, err)
            MsgBox(err.Message, titles[operation], 48)
        }
    }
    PollUtility() {
        global UA_FU_Active
        if FileExist(workDir "\progress.txt") {
            try statusCtrl.Text := FileRead(workDir "\progress.txt", "UTF-8")
        }
        if ProcessExist(workerPid)
            return
        SetTimer(PollUtility, 0)
        workerPid := 0, UA_FU_Active := false
        UA_Diag_ExclusiveRelease("file-operations", utilityLease)
        try {
            if FileExist(workDir "\error.txt")
                throw Error(FileRead(workDir "\error.txt", "UTF-8"))
            if !FileExist(workDir "\response.json")
                throw Error("Worker did not return a result. Check PowerShell policy.")
            response := Json.parse(FileRead(workDir "\response.json", "UTF-8"), false, true)
            SetUtilityReport(response["report"])
            fuHasSkipped := false
            if IsObject(sizeView) {
                sizeView.Load(response["sizeRoots"])
                for fuSizeRoot in response["sizeRoots"]
                    if fuSizeRoot["skipped"] {
                        fuHasSkipped := true
                        break
                    }
            }
            if IsObject(uaResultView) {
                uaResultView.Load(response)
                if response.Get("partialCompare", false)
                    fuHasSkipped := true
                uaExtraBtn.Enabled := uaResultView.table.GetCount() > 0
            }
            if operation = "structure" && response.Has("structure") {
                uaTemplateDirs := response["structure"], uaTemplateName := response["structureName"]
            }
            candidates := response.Get("candidates", [])
            statusCtrl.Text := cancelRequested ? "Finished before cancellation took effect." : (fuHasSkipped ? "Completed with skipped entries. Copy report for details." : "Complete.")
            if IsObject(removeBtn)
                removeBtn.Enabled := candidates.Length > 0
        } catch as err {
            SetUtilityReport(err.Message)
            if IsObject(sizeView)
                sizeView.Clear(cancelRequested ? "Scan cancelled. Copy report for details." : "Scan failed. Copy report for details.")
            statusCtrl.Text := cancelRequested ? "Cancelled or stopped." : "Could not complete."
        } finally {
            startBtn.Enabled := true, cancelBtn.Enabled := false
            if operation = "structure" {
                uaTemplateSave.Enabled := IsObject(uaTemplateDirs), uaTemplateCreate.Enabled := IsObject(uaTemplateDirs), uaTemplateLoad.Enabled := true
            }
            CleanupUtility()
        }
    }
    CancelUtility() {
        if workerPid && !cancelRequested {
            try {
                FileAppend("cancel", workDir "\cancel", "UTF-8")
                cancelRequested := true
                cancelBtn.Enabled := false
                statusCtrl.Text := "Cancellation requested..."
            } catch as err
                MsgBox(err.Message, titles[operation], 48)
        }
    }
    CloseUtility() {
        if workerPid {
            MsgBox("Cancel the job or wait for it to finish before closing.", titles[operation], 48)
            return
        }
        utilityGui.Destroy()
    }
    CleanupUtility() {
        if workDir = ""
            return
        for leaf in ["request.json","response.json","error.txt","progress.txt","cancel"] {
            try FileDelete(workDir "\" leaf)
        }
        try DirDelete(workDir)
        workDir := ""
    }
}


; Decode only strict UTF-8 or BOM-marked UTF-16; don't silently mangle binary
; data or legacy code pages. Read once so the validated bytes are the copied bytes.
UA_FU_DecodeText(raw, byteCount) {
    if !byteCount
        return ""
    if byteCount >= 4 && (NumGet(raw, 0, "uint") = 0x0000FEFF || NumGet(raw, 0, "uint") = 0xFFFE0000)
        throw Error("UTF-32 is not supported.")
    if byteCount >= 2 && (NumGet(raw, 0, "ushort") = 0xFEFF || NumGet(raw, 0, "ushort") = 0xFFFE) {
        bigEndian := NumGet(raw, 0, "ushort") = 0xFFFE
        if Mod(byteCount - 2, 2)
            throw Error("Invalid UTF-16 length.")
        units := (byteCount - 2) // 2
        if !units
            return ""
        wide := Buffer((units + 1) * 2, 0)
        pendingHigh := false
        loop units {
            value := NumGet(raw, A_Index * 2, "ushort")
            if bigEndian
                value := ((value & 255) << 8) | (value >> 8)
            if !value
                throw Error("Embedded NUL: binary file refused.")
            if pendingHigh && !(value >= 0xDC00 && value <= 0xDFFF)
                throw Error("Invalid UTF-16 surrogate.")
            if !pendingHigh && value >= 0xDC00 && value <= 0xDFFF
                throw Error("Invalid UTF-16 surrogate.")
            pendingHigh := value >= 0xD800 && value <= 0xDBFF
            NumPut("ushort", value, wide, (A_Index - 1) * 2)
        }
        if pendingHigh
            throw Error("Invalid UTF-16 surrogate.")
        return StrGet(wide, units, "UTF-16")
    }
    offset := byteCount >= 3 && NumGet(raw, 0, "ushort") = 0xBBEF && NumGet(raw, 2, "uchar") = 0xBF ? 3 : 0
    remaining := byteCount - offset
    if !remaining
        return ""
    loop remaining
        if !NumGet(raw, offset + A_Index - 1, "uchar")
            throw Error("Embedded NUL: binary file refused.")
    units := DllCall("Kernel32\MultiByteToWideChar", "uint", 65001, "uint", 8,
        "ptr", raw.Ptr + offset, "int", remaining, "ptr", 0, "int", 0, "int")
    if !units
        throw Error("File is not valid UTF-8 or BOM-marked UTF-16.")
    wide := Buffer((units + 1) * 2, 0)
    if DllCall("Kernel32\MultiByteToWideChar", "uint", 65001, "uint", 8,
        "ptr", raw.Ptr + offset, "int", remaining, "ptr", wide, "int", units, "int") != units
        throw Error("Text decoding failed.")
    return StrGet(wide, units, "UTF-16")
}


; Graphical Folder Sizes results. Native controls only: a proportional stacked
; bar and a numeric-sortable, user-resizable ListView. No chart dependencies.
class UA_FU_SizeView {
    __New(fuOwnerGui) {
        this.roots := []
        this.chartValues := []
        this.chartGroups := Map()
        this.chartGroups.CaseSense := false
        this.innerW := 860
        this.rootPicker := fuOwnerGui.Add("DropDownList", "x14 y92 w590 h25 Choose1 Disabled", ["Scan first"])
        this.viewPicker := fuOwnerGui.Add("DropDownList", "x+10 w220 h25 Choose1 Disabled", ["Folder breakdown", "Largest files (top 20)"])
        this.summary := fuOwnerGui.Add("Text", "x14 y125 w860 h23", "No scan results.")
        this.chartTitle := fuOwnerGui.Add("Text", "x14 y153 w620 h20", "Storage distribution (logical file sizes)")
        this.chartPicker := fuOwnerGui.Add("DropDownList", "x664 y150 w210 Choose1", ["Treemap","Stacked bar"])
        this.chartPicker.OnEvent("Change", (*) => this.DrawChart())
        this.chartTrack := fuOwnerGui.Add("Progress", "x14 y178 w860 h34 Smooth c8793A1 Background8793A1", 100)
        this.chartTrack.Visible := false
        this.palette := [["Blue","3979C9"],["Teal","14958F"],["Orange","D68B35"],["Purple","8D68C6"],
            ["Green","6E9D44"],["Rose","CE617C"],["Indigo","5563AE"],["Other","8793A1"]]
        this.bars := [], this.blocks := [], this.chartEntries := Map()
        for fuSwatchIndex, fuSwatch in this.palette {
            fuBarCtrl := fuOwnerGui.Add("Progress", "x14 y178 w1 h34 Smooth c" fuSwatch[2] " Background" fuSwatch[2], 100)
            fuBarCtrl.Visible := false
            this.bars.Push(fuBarCtrl)
            fuBlockCtrl := fuOwnerGui.Add("Text", "x14 y178 w1 h1 Center +0x200 cFFFFFF Background" fuSwatch[2], "")
            fuBlockCtrl.Visible := false
            fuBlockCtrl.OnEvent("Click", ObjBindMethod(this, "OpenBlock", fuSwatchIndex))
            this.blocks.Push(fuBlockCtrl)
        }
        this.legend := fuOwnerGui.Add("Text", "x14 y274 w860 h20", "Colors match the Chart column. Other groups the remaining folders.")
        this.table := fuOwnerGui.Add("ListView", "x14 y299 w860 h269 -Multi", ["Name","Size (MiB)","Share (%)","Files","Chart","Bytes","Path","Kind","Scan status"])
        this.table.ModifyCol(1, 205)
        this.table.ModifyCol(2, "112 Float")
        this.table.ModifyCol(3, "95 Float")
        this.table.ModifyCol(4, "80 Float")
        this.table.ModifyCol(5, 78)
        ; Native ListView Integer sorting is 32-bit; Float handles sizes above 2 GiB.
        this.table.ModifyCol(6, "130 Float")
        this.table.ModifyCol(7, 230)
        this.table.ModifyCol(8, 0)
        this.table.ModifyCol(9, 135)
        this.rootPicker.OnEvent("Change", (*) => this.Refresh())
        this.viewPicker.OnEvent("Change", (*) => this.Refresh())
        this.table.OnEvent("DoubleClick", ObjBindMethod(this, "OpenRow"))
    }

    Clear(fuMessage := "Scanning...") {
        this.roots := []
        this.chartValues := []
        this.chartGroups := Map()
        this.chartGroups.CaseSense := false
        this.rootPicker.Delete()
        this.rootPicker.Add(["No results"])
        this.rootPicker.Choose(1)
        this.rootPicker.Enabled := false
        this.viewPicker.Enabled := false
        this.table.Delete()
        this.summary.Text := fuMessage
        this.chartTrack.Visible := false
        for fuBarCtrl in this.bars
            fuBarCtrl.Visible := false
        for fuBlockCtrl in this.blocks
            fuBlockCtrl.Visible := false
    }

    Load(fuRootData) {
        this.roots := fuRootData
        this.rootPicker.Delete()
        fuRootNames := []
        for fuRootEntry in fuRootData
            fuRootNames.Push(fuRootEntry["root"])
        if !fuRootNames.Length {
            this.Clear("No results.")
            return
        }
        this.rootPicker.Add(fuRootNames)
        this.rootPicker.Choose(1)
        this.rootPicker.Enabled := fuRootNames.Length > 1
        this.viewPicker.Choose(1)
        this.viewPicker.Enabled := true
        this.Refresh()
    }

    Refresh() {
        fuRootIndex := this.rootPicker.Value
        if !fuRootIndex || fuRootIndex > this.roots.Length
            return
        fuRootEntry := this.roots[fuRootIndex]
        fuTotalBytes := fuRootEntry["bytes"]
        fuTotalFiles := fuRootEntry["files"]
        fuSkipped := fuRootEntry["skipped"]
        this.summary.Text := (fuSkipped ? "Partial: " : "") UA_FU_SizeLabel(fuTotalBytes) " scanned  |  " fuTotalFiles " files  |  "
            . fuSkipped " skipped (" fuRootEntry.Get("unreadable", 0) " unreadable)"
        this.chartValues := [0,0,0,0,0,0,0,0]
        this.chartEntries := Map()
        this.chartGroups := Map()
        this.chartGroups.CaseSense := false
        fuChartIndex := 0
        for fuRowEntry in fuRootEntry["rows"] {
            if fuRowEntry["bytes"] <= 0
                continue
            fuChartIndex++
            fuBucketIndex := Min(fuChartIndex, this.palette.Length)
            this.chartValues[fuBucketIndex] += fuRowEntry["bytes"]
            if fuBucketIndex < this.palette.Length
                this.chartEntries[fuBucketIndex] := fuRowEntry
            this.chartGroups[fuRowEntry["kind"] "|" fuRowEntry["path"]] := this.palette[fuBucketIndex][1]
        }
        this.totalBytes := fuTotalBytes
        this.DrawChart()
        fuLargestMode := this.viewPicker.Value = 2
        fuRows := fuLargestMode ? fuRootEntry["largest"] : fuRootEntry["rows"]
        this.table.Opt("-Redraw")
        try {
            this.table.Delete()
            for fuRowEntry in fuRows {
                fuRowBytes := fuRowEntry["bytes"]
                fuRowPercent := fuTotalBytes > 0 ? 100.0 * fuRowBytes / fuTotalBytes : 0
                fuGroupKey := fuRowEntry["kind"] "|" fuRowEntry["path"]
                fuUnknown := fuRowEntry["kind"] = "skipped"
                fuRowSkipped := fuRowEntry.Get("skipped", 0)
                this.table.Add(, fuRowEntry["name"], fuUnknown ? "Unknown" : Format("{:.4f}", fuRowBytes / 1048576.0),
                    fuUnknown ? "-" : Format("{:.2f}", fuRowPercent), fuUnknown ? "-" : fuRowEntry["files"],
                    fuLargestMode ? "-" : this.chartGroups.Get(fuGroupKey, "-"),
                    fuUnknown ? "" : String(fuRowBytes), fuRowEntry["path"], fuRowEntry["kind"],
                    fuUnknown ? "Skipped" : (fuRowSkipped ? "Partial (" fuRowSkipped " skipped)" : "Scanned"))
            }
            this.table.ModifyCol(6, "SortDesc")
        } finally this.table.Opt("+Redraw")
        this.legend.Text := fuSkipped ? "Partial scan: shares use readable bytes only. Copy report for skipped paths."
            : fuTotalBytes = 0 ? "No positive-size files; all shares are 0%."
            : fuLargestMode ? "Chart shows the folder breakdown; file shares are relative to the selected root."
            : "Colors match Chart column. Click a treemap folder or double-click a row to drill down."
    }

    DrawChart() {
        this.chartTrack.Visible := this.roots.Length > 0 && this.HasOwnProp("totalBytes") && this.totalBytes = 0
        for fuBarCtrl in this.bars
            fuBarCtrl.Visible := false
        for fuBlockCtrl in this.blocks
            fuBlockCtrl.Visible := false
        if !this.roots.Length || !this.HasOwnProp("totalBytes") || this.totalBytes <= 0
            return
        if this.chartPicker.Value = 1 {
            this.DrawTreemap()
            return
        }
        fuRunningBytes := 0, fuLastX := 0
        for fuBucketIndex, fuBucketBytes in this.chartValues {
            fuRunningBytes += fuBucketBytes
            fuEdgeX := Round(this.innerW * (fuRunningBytes / this.totalBytes))
            fuSegmentW := fuEdgeX - fuLastX
            if fuSegmentW > 0 {
                fuBarCtrl := this.bars[fuBucketIndex]
                fuBarCtrl.Move(14 + fuLastX, 203, fuSegmentW, 40)
                fuBarCtrl.Visible := true
            }
            fuLastX := fuEdgeX
        }
    }

    ; Slice the remaining area along its longer side. All rectangles have
    ; area proportional to their scanned bytes (subject to pixel rounding).
    DrawTreemap() {
        fuX := 14, fuY := 178, fuW := this.innerW, fuH := 90
        fuRemaining := this.totalBytes
        for fuBucketIndex, fuBucketBytes in this.chartValues {
            if fuBucketBytes <= 0 || fuRemaining <= 0
                continue
            fuFraction := fuBucketBytes / fuRemaining
            if fuW >= fuH {
                fuBlockW := Round(fuW * fuFraction), fuBlockH := fuH
            } else {
                fuBlockW := fuW, fuBlockH := Round(fuH * fuFraction)
            }
            fuBlockCtrl := this.blocks[fuBucketIndex]
            if fuBlockW > 0 && fuBlockH > 0 {
                fuBlockCtrl.Move(fuX, fuY, fuBlockW, fuBlockH)
                fuLabel := this.chartEntries.Has(fuBucketIndex) ? this.chartEntries[fuBucketIndex]["name"] : "Other"
                fuBlockCtrl.Text := fuBlockW >= 75 && fuBlockH >= 20
                    ? fuLabel " " Format("{:.1f}%", 100.0 * fuBucketBytes / this.totalBytes) : ""
                fuBlockCtrl.Visible := true
            }
            if fuW >= fuH {
                fuX += fuBlockW, fuW -= fuBlockW
            } else {
                fuY += fuBlockH, fuH -= fuBlockH
            }
            fuRemaining -= fuBucketBytes
        }
    }

    OpenBlock(fuBucketIndex, *) {
        if !this.chartEntries.Has(fuBucketIndex)
            return
        fuEntry := this.chartEntries[fuBucketIndex]
        try {
            fuFolder := UA_FL_PlainPath(fuEntry["path"])
            if fuEntry["kind"] = "folder" && DirExist(fuFolder)
                UA_FU_Open("sizes", 0, [fuFolder], true)
            else if fuEntry["kind"] = "files" && DirExist(fuFolder)
                Run(UA_FT_Quote(A_WinDir "\explorer.exe") " " UA_FT_Quote(fuFolder))
        } catch as fuErr
            MsgBox(fuErr.Message, "Folder Sizes", 48)
    }

    Layout(fuInnerW, fuTableH) {
        this.innerW := fuInnerW
        this.rootPicker.Move(14, 92, Max(260, fuInnerW - 230))
        this.viewPicker.Move(14 + fuInnerW - 220, 92, 220)
        this.summary.Move(, , fuInnerW)
        this.chartTitle.Move(, , Max(200, fuInnerW - 230))
        this.chartPicker.Move(14 + fuInnerW - 210, 150, 210)
        this.chartTrack.Move(14, 178, fuInnerW, 90)
        this.legend.Move(, , fuInnerW)
        this.table.Move(14, 299, fuInnerW, fuTableH)
        this.DrawChart()
    }

    OpenRow(fuListCtrl, fuRowNo) {
        if !fuRowNo || !this.roots.Length
            return
        fuSelectedKind := fuListCtrl.GetText(fuRowNo, 8)
        fuSelectedPath := fuListCtrl.GetText(fuRowNo, 7)
        try {
            fuSelectedPath := UA_FL_PlainPath(fuSelectedPath)
            if fuSelectedKind = "folder" && DirExist(fuSelectedPath)
                UA_FU_Open("sizes", 0, [fuSelectedPath], true)
            else if fuSelectedKind = "file" && FileExist(fuSelectedPath)
                Run(UA_FT_Quote(A_WinDir "\explorer.exe") " /select," UA_FT_Quote(fuSelectedPath))
            else if fuSelectedKind = "files" && DirExist(fuSelectedPath)
                Run(UA_FT_Quote(A_WinDir "\explorer.exe") " " UA_FT_Quote(fuSelectedPath))
        } catch as err
            MsgBox(err.Message, "Folder Sizes", 48)
    }
}

UA_FU_SizeLabel(fuByteCount) {
    if fuByteCount < 1024
        return fuByteCount " B"
    if fuByteCount < 1048576
        return Format("{:.2f} KiB", fuByteCount / 1024.0)
    if fuByteCount < 1073741824
        return Format("{:.2f} MiB", fuByteCount / 1048576.0)
    if fuByteCount < 1099511627776
        return Format("{:.2f} GiB", fuByteCount / 1073741824.0)
    return Format("{:.2f} TiB", fuByteCount / 1099511627776.0)
}


; Structured results share the existing scan/cancel/report lifecycle.
class UA_FU_ResultList {
    __New(uaGui, uaOp) {
        this.op := uaOp
        this.groups := []
        this.rows := []
        uaCols := uaOp = "compare" ? ["Relative path","Status","Left bytes","Right bytes","Left path","Right path"]
            : uaOp = "select" ? ["Path","Bytes","Modified","Attributes"]
            : ["Group","Path","Bytes","Links","Modified","Identity","Record"]
        this.table := uaGui.Add("ListView", "xm w680 r16 " (uaOp = "compare" ? "-Multi" : "Checked -Multi"), uaCols)
        if uaOp = "compare" {
            this.table.ModifyCol(1, 250), this.table.ModifyCol(2, 150)
            this.table.ModifyCol(3, "120 Float"), this.table.ModifyCol(4, "120 Float")
            this.table.ModifyCol(5, 230), this.table.ModifyCol(6, 230)
        } else if uaOp = "select" {
            this.table.ModifyCol(1, 360), this.table.ModifyCol(2, "115 Float")
            this.table.ModifyCol(3, 145), this.table.ModifyCol(4, 100)
            uaGui.Add("Button", "xm w110", "Check all").OnEvent("Click", (*) => this.table.Modify(0, "Check"))
            uaGui.Add("Button", "x+8 w110", "Clear checks").OnEvent("Click", (*) => this.table.Modify(0, "-Check"))
        } else {
            this.table.ModifyCol(1, "65 Integer"), this.table.ModifyCol(2, 330)
            this.table.ModifyCol(3, "100 Float"), this.table.ModifyCol(4, "65 Integer")
            this.table.ModifyCol(5, 150), this.table.ModifyCol(6, 0), this.table.ModifyCol(7, 0)
            uaGui.Add("Button", "xm w140", "Keep newest").OnEvent("Click", (*) => this.MarkDuplicates(true))
            uaGui.Add("Button", "x+8 w140", "Keep oldest").OnEvent("Click", (*) => this.MarkDuplicates(false))
            uaGui.Add("Button", "x+8 w110", "Clear checks").OnEvent("Click", (*) => this.table.Modify(0, "-Check"))
        }
        this.table.OnEvent("DoubleClick", ObjBindMethod(this, "OpenItem"))
    }

    Clear() {
        this.table.Delete()
        this.groups := []
        this.rows := []
    }

    Load(uaResponse) {
        this.Clear()
        this.table.Opt("-Redraw")
        try {
            if this.op = "compare" {
                for uaEntry in uaResponse.Get("compareRows", [])
                    this.table.Add(, uaEntry["name"], uaEntry["status"], uaEntry["leftBytes"] < 0 ? "" : uaEntry["leftBytes"],
                        uaEntry["rightBytes"] < 0 ? "" : uaEntry["rightBytes"], uaEntry["left"], uaEntry["right"])
            } else if this.op = "select" {
                for uaEntry in uaResponse.Get("selectionRows", [])
                    this.table.Add(, uaEntry["path"], uaEntry["bytes"], uaEntry["modified"], uaEntry["attributes"])
            } else {
                this.groups := uaResponse.Get("duplicateGroups", [])
                for uaGroupNo, uaGroup in this.groups {
                    for uaEntryNo, uaEntry in uaGroup["entries"] {
                        this.rows.Push({group:uaGroupNo, entry:uaEntryNo})
                        this.table.Add(, uaGroupNo, uaEntry["path"], uaEntry["bytes"], uaEntry["links"],
                            uaEntry["modified"], uaEntry["id"], this.rows.Length)
                    }
                }
            }
        } finally this.table.Opt("+Redraw")
    }

    Differences() {
        uaLines := []
        Loop this.table.GetCount() {
            uaState := this.table.GetText(A_Index, 2)
            if uaState != "Identical content" && uaState != "Same size/time"
                uaLines.Push(uaState ": " this.table.GetText(A_Index, 1))
        }
        return UA_UnpackJoin(uaLines)
    }

    CheckedPaths() {
        uaPaths := [], uaRowNo := 0
        while (uaRowNo := this.table.GetNext(uaRowNo, "Checked"))
            uaPaths.Push(UA_FL_PlainPath(this.table.GetText(uaRowNo, 1)))
        return uaPaths
    }

    MarkDuplicates(uaNewest) {
        this.table.Modify(0, "-Check")
        uaKeepers := Map()
        for uaGroupNo, uaGroup in this.groups {
            if uaGroup["identities"] < 2
                continue
            uaKeep := 1
            for uaEntryNo, uaEntry in uaGroup["entries"] {
                uaSaved := uaGroup["entries"][uaKeep]
                if (uaNewest && uaEntry["modified"] > uaSaved["modified"]) || (!uaNewest && uaEntry["modified"] < uaSaved["modified"])
                    uaKeep := uaEntryNo
            }
            uaKeepers[uaGroupNo] := uaKeep
        }
        Loop this.table.GetCount() {
            uaRecord := this.rows[Integer(this.table.GetText(A_Index, 7))]
            uaGroupNo := uaRecord.group
            if !uaKeepers.Has(uaGroupNo)
                continue
            uaEntries := this.groups[uaGroupNo]["entries"]
            uaEntry := uaEntries[uaRecord.entry]
            if uaEntry["links"] = 1 && uaEntry["id"] != uaEntries[uaKeepers[uaGroupNo]]["id"]
                this.table.Modify(A_Index, "Check")
        }
    }

    RemovalPlan() {
        uaSelected := Map(), uaRowNo := 0
        while (uaRowNo := this.table.GetNext(uaRowNo, "Checked")) {
            uaRecord := this.rows[Integer(this.table.GetText(uaRowNo, 7))]
            if !uaSelected.Has(uaRecord.group)
                uaSelected[uaRecord.group] := Map()
            uaSelected[uaRecord.group][uaRecord.entry] := true
        }
        uaPlans := [], uaCount := 0
        for uaGroupNo, uaIndices in uaSelected {
            uaGroup := this.groups[uaGroupNo], uaRemove := [], uaKeeper := 0
            if uaGroup["identities"] < 2
                throw Error("Hard-link aliases alone are not independent duplicates.")
            for uaEntryNo, uaEntry in uaGroup["entries"] {
                if uaIndices.Has(uaEntryNo) {
                    if uaEntry["links"] != 1
                        throw Error("Hard-linked copies cannot be recycled here.")
                    uaRemove.Push(uaEntry)
                } else if !IsObject(uaKeeper)
                    uaKeeper := uaEntry
            }
            if !IsObject(uaKeeper)
                throw Error("Keep at least one unchecked file in each group.")
            for uaEntry in uaRemove
                if uaEntry["id"] = uaKeeper["id"]
                    throw Error("A checked file shares the keeper's identity.")
            uaPlans.Push(Map("hash", uaGroup["hash"], "keep", uaKeeper, "remove", uaRemove))
            uaCount += uaRemove.Length
        }
        return {groups:uaPlans, count:uaCount}
    }

    OpenItem(uaListCtrl, uaRowNo) {
        if !uaRowNo
            return
        uaPath := this.op = "select" ? uaListCtrl.GetText(uaRowNo, 1) : this.op = "duplicates" ? uaListCtrl.GetText(uaRowNo, 2) : uaListCtrl.GetText(uaRowNo, 5)
        if uaPath = "" && this.op = "compare"
            uaPath := uaListCtrl.GetText(uaRowNo, 6)
        try {
            uaPath := UA_FL_PlainPath(uaPath)
            Run(UA_FT_Quote(A_WinDir "\explorer.exe") " /select," UA_FT_Quote(uaPath))
        } catch as err
            MsgBox(err.Message, "File results", 48)
    }
}

UA_FU_UseSelection(uaPaths) {
    uaSelectGui := Gui(, "Use file selection")
    Theme.ApplyWindow(uaSelectGui)
    uaSelectGui.Add("Text", "w340", uaPaths.Length " checked file(s). Choose an action.")
    for uaActionLabel in ["Copy full paths", "Copy advanced information", "Calculate checksum", "Change file properties", "Find duplicates"]
        uaSelectGui.Add("Button", "w340 h32", uaActionLabel).OnEvent("Click", ApplyAction.Bind(uaActionLabel))
    uaSelectGui.Add("Button", "w340 h30", "Cancel").OnEvent("Click", (*) => uaSelectGui.Destroy())
    uaSelectGui.Show()
    Theme.ApplyControls(uaSelectGui)
    ApplyAction(uaActionLabel, *) {
        uaSelectGui.Destroy()
        switch uaActionLabel {
            case "Copy full paths": A_Clipboard := UA_UnpackJoin(uaPaths)
            case "Copy advanced information": UA_FU_CopyInfo(0, uaPaths)
            case "Calculate checksum": UA_FU_Open("hash", 0, uaPaths)
            case "Change file properties": UA_FU_Properties(0, uaPaths)
            case "Find duplicates": UA_FU_Open("duplicates", 0, uaPaths)
        }
    }
}


; Copy selected metadata in common interchange formats. No recursive I/O.
UA_FU_CopyInfo(sourceHwnd := 0, paths := 0) {
    try {
        uaChosen := UA_FU_Selection(sourceHwnd, paths, true)
        uaEntries := []
        for uaSelectedPath in uaChosen {
            SplitPath(uaSelectedPath, &uaName, &uaParent)
            uaIsDir := !!DirExist(uaSelectedPath)
            uaEntries.Push(Map("name", uaName, "path", uaSelectedPath, "parent", uaParent,
                "kind", uaIsDir ? "Folder" : "File", "bytes", uaIsDir ? "" : FileGetSize(uaSelectedPath),
                "modified", FormatTime(FileGetTime(uaSelectedPath, "M"), "yyyy-MM-dd HH:mm:ss"),
                "attributes", FileGetAttrib(uaSelectedPath)))
        }
    } catch as uaErr {
        MsgBox(uaErr.Message, "Copy file information", 48)
        return
    }
    uaInfoGui := Gui("+Resize +MinSize540x340", "Copy file information")
    Theme.ApplyWindow(uaInfoGui)
    uaInfoGui.SetFont("s9", "Segoe UI")
    uaFormatCtrl := uaInfoGui.Add("DropDownList", "x12 y12 w660 Choose1", ["Full paths","Names","Relative paths","CSV metadata","JSON metadata","Markdown table"])
    uaPreviewCtrl := uaInfoGui.Add("Edit", "x12 y46 w660 h300 ReadOnly -Wrap HScroll", "")
    uaCopyBtn := uaInfoGui.Add("Button", "x12 y356 w120 h30", "Copy")
    uaCloseBtn := uaInfoGui.Add("Button", "x+8 w100 h30", "Close")
    uaFormatCtrl.OnEvent("Change", (*) => RefreshInfo())
    uaCopyBtn.OnEvent("Click", (*) => (A_Clipboard := uaPreviewCtrl.Value))
    uaCloseBtn.OnEvent("Click", (*) => uaInfoGui.Destroy())
    uaInfoGui.OnEvent("Size", ResizeInfo)
    RefreshInfo()
    uaInfoGui.Show("w684 h398")
    Theme.ApplyControls(uaInfoGui)

    RefreshInfo() {
        uaPreviewCtrl.Value := UA_FU_FormatInfo(uaEntries, uaFormatCtrl.Value)
    }
    ResizeInfo(uaGui, uaMinMax, uaWidth, uaHeight) {
        if uaMinMax = -1
            return
        uaFormatCtrl.Move(, , uaWidth - 24)
        uaPreviewCtrl.Move(, , uaWidth - 24, uaHeight - 94)
        uaCopyBtn.Move(12, uaHeight - 42), uaCloseBtn.Move(140, uaHeight - 42)
    }
}

UA_FU_FormatInfo(uaEntries, uaFormat) {
    uaLines := [], uaFields := ["name","path","kind","bytes","modified","attributes"]
    if uaFormat = 5
        return Json.stringify(uaEntries)
    if uaFormat = 4
        uaLines.Push("Name,Path,Kind,Bytes,Modified,Attributes")
    else if uaFormat = 6 {
        uaLines.Push("| Name | Path | Kind | Bytes | Modified | Attributes |")
        uaLines.Push("| --- | --- | --- | ---: | --- | --- |")
    }
    uaBase := uaEntries.Length ? uaEntries[1]["parent"] : ""
    if uaFormat = 3 {
        ; Determine the shared ancestor, without changing the selected paths.
        for uaEntry in uaEntries {
            while uaBase != "" && InStr(StrLower(uaEntry["path"]), StrLower(RTrim(uaBase, "\") "\")) != 1 {
                if StrLen(RTrim(uaBase, "\")) <= 2 {
                    uaBase := ""
                    break
                }
                SplitPath(RTrim(uaBase, "\"), , &uaBaseParent)
                if uaBaseParent = "" || uaBaseParent = uaBase {
                    uaBase := ""
                    break
                }
                uaBase := uaBaseParent
            }
        }
        if uaBase = ""
            uaLines.Push("[No common local ancestor; full paths shown]")
        else
            uaLines.Push("Base: " uaBase)
    }
    for uaEntry in uaEntries {
        if uaFormat <= 3 {
            uaLines.Push(uaFormat = 1 ? uaEntry["path"] : uaFormat = 2 ? uaEntry["name"] :
                uaBase = "" ? uaEntry["path"] : SubStr(uaEntry["path"], StrLen(RTrim(uaBase, "\")) + 2))
            continue
        }
        uaCells := []
        for uaField in uaFields {
            uaValue := String(uaEntry[uaField])
            if uaFormat = 4 {
                ; Protect spreadsheet consumers from formula injection.
                if RegExMatch(uaValue, "^[=+@-]")
                    uaValue := "'" uaValue
                uaCells.Push(Chr(34) StrReplace(uaValue, Chr(34), Chr(34) Chr(34)) Chr(34))
            } else
                uaCells.Push(StrReplace(StrReplace(uaValue, "\", "\\"), "|", "\|"))
        }
        uaLine := ""
        for uaCell in uaCells
            uaLine .= (uaLine = "" ? "" : uaFormat = 4 ? "," : " | ") uaCell
        uaLines.Push(uaFormat = 6 ? "| " uaLine " |" : uaLine)
    }
    return UA_UnpackJoin(uaLines)
}


UA_FU_ReadTemplates() {
    uaTemplatePath := UA_GetConfigPath("FolderTemplates.json")
    if !FileExist(uaTemplatePath)
        return Map()
    uaTemplates := Json.parse(FileRead(uaTemplatePath, "UTF-8"), false, true)
    if !(uaTemplates is Map)
        throw Error("Invalid folder template file.")
    for uaName, uaDirs in uaTemplates
        if !(uaDirs is Array)
            throw Error("Invalid folder template: " uaName)
    return uaTemplates
}
