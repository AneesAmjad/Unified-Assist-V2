; Explainable, local sorting suggestions and reviewed batch moves.
global UA_TriageRules := []
global UA_TriageRulesError := ""
global UA_TriageGroups := Map()
global UA_TriageRulesGui := 0
global UA_TriageRuleControls := Map()
global UA_TriageRuleSelected := 0
global UA_TriageRuleBuilding := false
global UA_TriageBatchGui := 0
global UA_TriageBatchList := 0
global UA_TriageBatchPlans := []
global UA_TriageBatchRunning := false
global UA_TriageBatchDispatch := false
global UA_TriageBatchCancel := false
global UA_TriageBatchRows := []
global UA_TriageBatchControls := Map()
global UA_TriageBatchBuilding := false

UA_TriageSortModes() => Map("Smart", true, "Category", true, "File type", true, "Size", true, "Name pattern", true, "AI", true)

UA_TriageSortInit() {
    global UA_TriageRules, UA_TriageRulesError
    UA_TriageRules := [], UA_TriageRulesError := ""
    path := UA_GetConfigPath("TriageRules.json")
    if !FileExist(path)
        return
    try {
        data := Json.parse(FileRead(path, "UTF-8"), false, true)
        if !(data is Map) || data.Get("version", 0) != 1 || !(data.Get("rules", 0) is Array)
            throw Error("Unsupported sorting rules format.")
        for rule in data["rules"]
            UA_TriageRules.Push(UA_TriageRuleValidate(rule))
    } catch as err {
        UA_TriageRules := [], UA_TriageRulesError := err.Message
        UA_Diag_Record("File Triage Mode", "Load sorting rules", err)
    }
}

UA_TriageRuleValidate(rule) {
    if !(rule is Map)
        throw Error("Each sorting rule must be an object.")
    pattern := Trim(rule.Get("pattern", "*")), destination := Trim(rule.Get("destination", ""))
    if !RegExMatch(destination, "i)^[a-z]:\\$")
        destination := RTrim(destination, "\")
    category := rule.Get("category", "Any"), extensions := StrLower(Trim(rule.Get("extensions", "")))
    if pattern = "" || StrLen(pattern) > 120 || RegExMatch(pattern, '[<>:"/\\|\x00-\x1F]')
        throw Error("Use a filename pattern such as Invoice*.pdf. * matches text and ? matches one character.")
    if !RegExMatch(destination, "i)^(?:[a-z]:\\|\\\\[^\\]+\\[^\\]+)") || RegExMatch(destination, '[<>"|?*\x00-\x1F]')
        throw Error("Choose an absolute destination folder.")
    if !Map("Any", 1, "Images", 1, "Documents", 1, "Video", 1, "Audio", 1, "Archives", 1, "Code", 1, "Other", 1).Has(category)
        throw Error("Choose a valid category.")
    cleaned := []
    for extension in StrSplit(extensions, ",") {
        extension := LTrim(Trim(extension), ".")
        if extension = ""
            continue
        if !RegExMatch(extension, "^[a-z0-9]{1,20}$")
            throw Error("List extensions separated by commas, such as pdf, docx.")
        cleaned.Push(extension)
    }
    minimum := rule.Get("minMB", 0), maximum := rule.Get("maxMB", 0)
    if !IsNumber(minimum) || !IsNumber(maximum) || minimum < 0 || maximum < 0 || (maximum > 0 && maximum < minimum)
        throw Error("Size limits must be nonnegative numbers. Maximum 0 means unlimited.")
    return Map("pattern", pattern, "destination", destination, "category", category,
        "extensions", UA_TriageJoin(cleaned), "minMB", minimum + 0, "maxMB", maximum + 0, "enabled", !!rule.Get("enabled", true))
}

UA_TriageJoin(items) {
    result := ""
    for item in items
        result .= (result != "" ? "," : "") item
    return result
}

UA_TriageRulesCommit(rules) {
    global UA_TriageRules, UA_TriageRulesError
    if UA_TriageRulesError != ""
        throw Error("Fix TriageRules.json before saving: " UA_TriageRulesError)
    normalized := []
    for rule in rules
        normalized.Push(UA_TriageRuleValidate(rule))
    path := UA_GetConfigPath("TriageRules.json"), temporary := path ".tmp"
    try {
        if FileExist(temporary)
            FileDelete(temporary)
        FileAppend(Json.stringify(Map("version", 1, "rules", normalized)), temporary, "UTF-8")
        FileMove(temporary, path, true)
        UA_TriageRules := normalized
    } catch as err {
        try FileDelete(temporary)
        throw err
    }
}

UA_TriageGlobMatches(name, pattern) {
    expression := "i)^"
    loop parse pattern {
        character := A_LoopField
        if character = "*"
            expression .= ".*"
        else if character = "?"
            expression .= "."
        else
            expression .= (InStr("\.^$+(){}[]|", character) ? "\" : "") character
    }
    return !!RegExMatch(name, expression "$")
}

UA_TriageNameKey(path) {
    SplitPath(path, , , , &stem)
    ; Remove version/copy counters and trailing dates, not meaningful words.
    stem := RegExReplace(StrLower(stem), "i)(?:[\s._-]+(?:v\d+|\d+|\(\d+\))|\(\d+\))+$", "")
    stem := Trim(RegExReplace(stem, "[\s._-]+", " "))
    if StrLen(stem) < 4 || !RegExMatch(stem, "^\p{L}")
        return ""
    return SubStr(stem, 1, 80)
}

UA_TriageBuildNameGroups() {
    global UA_TriageGroups, UA_TriageQueue
    UA_TriageGroups := Map()
    for path in UA_TriageQueue {
        if !FileExist(path) || DirExist(path)
            continue
        key := UA_TriageNameKey(path)
        if key != ""
            UA_TriageGroups[key] := UA_TriageGroups.Get(key, 0) + 1
    }
}

UA_TriageSuggest(path, mode := "") {
    global UA_TriageSortMode, UA_TriageSourceDir, UA_TriageRules, UA_TriageRulesError, UA_TriageGroups
    mode := mode != "" ? mode : UA_TriageSortMode
    if mode = "AI"
        return Map("Folder", "", "Reason", "Use AI current or AI organize to analyze files and review suggestions.", "Certain", false)
    if !FileExist(path)
        throw Error("Item is no longer available.")
    if DirExist(path)
        return Map("Folder", "", "Reason", "Folders need a manual destination; automatic sorting handles files only.", "Certain", false)
    SplitPath(path, &name, , &extension)
    category := UA_TriageCategory(path), size := FileGetSize(path), root := UA_TriageSourceDir "\_Sorted"
    if mode = "Smart" {
        if UA_TriageRulesError != ""
            throw Error("Sorting rules could not be loaded: " UA_TriageRulesError)
        matches := Map(), matchedPatterns := []
        for rule in UA_TriageRules {
            if !rule["enabled"] || !UA_TriageGlobMatches(name, rule["pattern"])
                continue
            if rule["category"] != "Any" && rule["category"] != category
                continue
            if rule["extensions"] != "" && !InStr("," rule["extensions"] ",", "," StrLower(extension) ",")
                continue
            if size < rule["minMB"] * 1048576 || (rule["maxMB"] > 0 && size > rule["maxMB"] * 1048576)
                continue
            matches[StrLower(rule["destination"])] := rule["destination"]
            matchedPatterns.Push(rule["pattern"])
        }
        if matches.Count > 1
            return Map("Folder", "", "Reason", "Conflicting rules match this file. Choose a destination or edit the rules.", "Certain", false)
        for key, folder in matches {
            if !DirExist(folder)
                return Map("Folder", "", "Reason", "The matching rule's destination is missing: " folder, "Certain", false)
            return Map("Folder", folder, "Reason", "Saved rule: " UA_TriageJoin(matchedPatterns), "Certain", true)
        }
    }
    if mode = "Smart" || mode = "Name pattern" {
        key := UA_TriageNameKey(path)
        if key != "" && UA_TriageGroups.Get(key, 0) >= 2
            return Map("Folder", root "\Names\" key, "Reason", "Related filename group: " key " (" UA_TriageGroups[key] " files; check before sorting)", "Certain", false)
        if mode = "Name pattern"
            return Map("Folder", "", "Reason", "No reliable shared filename pattern found. Choose a destination manually.", "Certain", false)
    }
    if mode = "File type" {
        extension := extension != "" ? StrUpper(extension) : "No extension"
        if RegExMatch(extension, "i)^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$")
            extension := "Type " extension
        return Map("Folder", root "\Types\" extension, "Reason", "File type: " extension, "Certain", true)
    }
    if mode = "Size" {
        bucket := size < 1048576 ? "Small (under 1 MB)" : size < 104857600 ? "Medium (1-100 MB)" : "Large (100 MB and over)"
        return Map("Folder", root "\Size\" bucket, "Reason", "Size: " bucket, "Certain", true)
    }
    return Map("Folder", root "\" category, "Reason", "Category: " category, "Certain", category != "Other")
}

UA_TriageSortModeChanged(ctrl, *) {
    global UA_TriageSortMode, UA_TriagePending
    UA_TriageSortMode := ctrl.Text
    try IniWrite(UA_TriageSortMode, UA_GetConfigPath("Triage.ini"), "Sorting", "Mode")
    catch as err
        UA_Diag_Record("File Triage Mode", "Save sorting mode", err)
    if IsObject(UA_TriagePending) && UA_TriagePending["Action"] = "suggested"
        UA_TriagePending := 0
    UA_TriageRefreshView()
}

UA_TriageBatchBuild(mode := "") {
    global UA_TriageQueue, UA_TriageOutcomes
    if (mode != "" ? mode : UA_TriageSortMode) = "AI"
        throw Error("Run AI analysis before opening a batch review.")
    UA_TriageBuildNameGroups()
    plans := [], reserved := Map()
    for index, source in UA_TriageQueue {
        if UA_TriageOutcomes.Has(source) || !FileExist(source) || !UA_TriageWorkspace_Matches(source)
            continue
        suggestion := UA_TriageSuggest(source, mode)
        SplitPath(source, &name, &parent, &extension, &stem)
        folder := suggestion["Folder"]
        if StrLower(RTrim(parent, "\")) = StrLower(RTrim(folder, "\"))
            continue
        destination := folder != "" ? folder "\" name : "", suffix := 1
        while destination != "" && (FileExist(destination) || reserved.Has(StrLower(destination))) {
            suffix++
            destination := folder "\" (extension != "" ? stem " (" suffix ")." extension : name " (" suffix ")")
        }
        if destination != ""
            reserved[StrLower(destination)] := true
        identity := UA_TriageIdentity(source)
        plans.Push(Map("Action", "suggested", "Label", suggestion["Reason"], "Source", source,
            "Destination", destination, "SourceIdentity", identity, "Index", index, "Certain", suggestion["Certain"] && identity != "",
            "ExpectedSize", DirExist(source) ? 0 : FileGetSize(source), "ExpectedModified", FileGetTime(source, "M"),
            "Kind", DirExist(source) ? "Folders" : (folder = "" || (!suggestion["Certain"] && InStr(suggestion["Reason"], "Category:") = 1)) ? "Needs attention" : InStr(suggestion["Reason"], "Saved rule:") = 1 ? "Ready to sort" : InStr(suggestion["Reason"], "Related filename") = 1 ? "Suggested groups" : "By category",
            "Checked", suggestion["Certain"] && identity != "", "Result", "Waiting"))
    }
    return plans
}

UA_TriageBatchReview(*) {
    global UA_TriageBatchGui, UA_TriageBatchList, UA_TriageBatchPlans, UA_TriageBusy, UA_TriageBatchRunning
    if UA_TriageBusy || UA_TriageBatchRunning || !UA_ModuleEnabled("File Triage Mode")
        return false
    if UA_TriageSortMode = "AI"
        return UA_TriageAI_Open()
    try plans := UA_TriageBatchBuild()
    catch as err
        return UA_TriageStatus(err.Message)
    return UA_TriageBatchShow(plans)
}

UA_TriageBatchShow(plans, aiMode := false, aiMessage := "") {
    global UA_TriageBatchGui, UA_TriageBatchList, UA_TriageBatchPlans
    if !plans.Length
        return UA_TriageStatus("No remaining top-level items to review in this folder.")
    UA_TriageBatchClose()
    UA_TriageBatchPlans := plans
    g := UA_TriageBatchGui := Gui("+Owner" TriageGui.Hwnd, aiMode ? "AI triage review" : "Organize folder")
    Theme.ApplyWindow(g)
    g.Add("Text", "xm w900 h46", aiMode ? aiMessage Chr(10) "AI suggestions start unchecked. Inspect exact paths, check files to move or choose a destination. Unanalyzed and uncertain files stay put." : "Review remaining items matching the main Triage filters. Confident sorting moves rule/category matches; uncertain files and subfolders stay put.")
    global UA_TriageBatchControls, UA_TriageBatchRows
    UA_TriageBatchRows := []
    UA_TriageBatchControls := Map()
    UA_TriageBatchControls["Filter"] := g.Add("DropDownList", "xm y+8 w210", ["All items", "Ready to sort", "Suggested groups", "By category", "Needs attention", "Folders"])
    UA_TriageBatchControls["Filter"].Choose(1)
    UA_TriageBatchControls["Filter"].OnEvent("Change", UA_TriageBatchPopulate)
    groups := ["All destinations"], seen := Map()
    for plan in UA_TriageBatchPlans {
        SplitPath(plan["Destination"], , &folder)
        if folder != "" && !seen.Has(folder) {
            groups.Push(folder), seen[folder] := true
        }
    }
    UA_TriageBatchControls["Group"] := g.Add("DropDownList", "x+8 w680", groups)
    UA_TriageBatchControls["Group"].Choose(1)
    UA_TriageBatchControls["Group"].OnEvent("Change", UA_TriageBatchPopulate)
    UA_TriageBatchControls["Summary"] := g.Add("Text", "xm y+8 w900 h24")
    UA_TriageBatchList := g.Add("ListView", "xm y+8 w900 h340 Checked NoSortHdr", ["File", "Reason", "Destination", "Result"])
    UA_TriageBatchList.ModifyCol(1, 180), UA_TriageBatchList.ModifyCol(2, 240), UA_TriageBatchList.ModifyCol(3, 360), UA_TriageBatchList.ModifyCol(4, 110)
    g.Add("Button", "xm y+8 w150 h30", "Check visible group").OnEvent("Click", UA_TriageBatchSelect.Bind(true))
    g.Add("Button", "x+8 w140 h30", "Uncheck visible").OnEvent("Click", UA_TriageBatchSelect.Bind(false))
    g.Add("Button", "x+8 w200 h30", "Destination for checked...").OnEvent("Click", UA_TriageBatchDestination)
    g.Add("Button", "x+8 w200 h30", "Save choice as rule...").OnEvent("Click", UA_TriageBatchSaveRule)
    UA_TriageBatchPopulate()
    confidentButton := g.Add("Button", "xm y+10 w200 h32", "Sort all confident...")
    confidentButton.Enabled := !aiMode
    confidentButton.OnEvent("Click", UA_TriageBatchSortConfident)
    g.Add("Button", "x+8 w190 h32", "Sort checked files").OnEvent("Click", UA_TriageBatchApply)
    g.Add("Button", "x+8 w130 h32", "Close / Stop").OnEvent("Click", UA_TriageBatchClose)
    g.OnEvent("Close", UA_TriageBatchClose), g.OnEvent("Escape", UA_TriageBatchClose)
    Theme.ApplyControls(g), g.Show()
    return true
}

UA_TriageBatchPopulate(*) {
    global UA_TriageBatchControls, UA_TriageBatchRows, UA_TriageBatchPlans, UA_TriageBatchList, UA_TriageBatchBuilding
    if UA_TriageBatchRunning
        return
    UA_TriageBatchBuilding := true
    try {
        ; Read native checkbox state before replacing rows; ItemCheck events may be queued.
        for row, index in UA_TriageBatchRows
            UA_TriageBatchPlans[index]["Checked"] := false
        row := 0
        while row := UA_TriageBatchList.GetNext(row, "Checked") {
            plan := UA_TriageBatchPlans[UA_TriageBatchRows[row]]
            plan["Checked"] := !DirExist(plan["Source"]) && plan["Result"] != "Moved"
        }
        UA_TriageBatchList.Delete(), UA_TriageBatchRows := []
        filter := UA_TriageBatchControls["Filter"].Text, group := UA_TriageBatchControls["Group"].Text
        groups := ["All destinations"], seen := Map()
        for plan in UA_TriageBatchPlans {
            SplitPath(plan["Destination"], , &folder)
            if folder != "" && !seen.Has(folder) {
                groups.Push(folder), seen[folder] := true
            }
        }
        UA_TriageBatchControls["Group"].Delete(), UA_TriageBatchControls["Group"].Add(groups)
        if group != "All destinations" && !seen.Has(group)
            group := "All destinations"
        UA_TriageBatchControls["Group"].Choose(group)
        for index, plan in UA_TriageBatchPlans {
            SplitPath(plan["Destination"], , &folder)
            if (filter != "All items" && plan["Kind"] != filter) || (group != "All destinations" && folder != group)
                continue
            SplitPath(plan["Source"], &name)
            UA_TriageBatchRows.Push(index)
            UA_TriageBatchList.Add(plan["Checked"] ? "Check" : "", name, plan["Label"], plan["Destination"], plan["Result"])
        }
        totalBytes := 0, ready := 0, attention := 0
        for plan in UA_TriageBatchPlans {
            totalBytes += plan["ExpectedSize"]
            if plan["Kind"] = "Ready to sort"
                ready++
            if plan["Kind"] = "Needs attention"
                attention++
        }
        UA_TriageBatchControls["Summary"].Value := UA_TriageBatchRows.Length " of " UA_TriageBatchPlans.Length " items | " ready " ready to sort | " attention " need attention | " Round(totalBytes / 1048576, 1) " MB. Applies to visible checked files."
    } finally UA_TriageBatchBuilding := false
}

UA_TriageBatchSelect(checked, *) {
    if UA_TriageBatchRunning
        return
    for row, index in UA_TriageBatchRows {
        plan := UA_TriageBatchPlans[index]
        UA_TriageBatchList.Modify(row, checked && !DirExist(plan["Source"]) && plan["Result"] != "Moved" ? "Check" : "-Check")
    }
}

; Read-only confidence rule; the existing planner remains authoritative
; for destinations and the existing Apply routine validates every move.
UA_TriageBatchCanAutoSort(plan) {
    return plan.Get("Certain", false) && plan.Get("Destination", "") != ""
        && plan.Get("Result", "") != "Moved"
        && FileExist(plan.Get("Source", "")) && !DirExist(plan["Source"])
}

UA_TriageBatchChooseConfident(plans) {
    count := 0
    for plan in plans {
        plan["Checked"] := !!UA_TriageBatchCanAutoSort(plan)
        if plan["Checked"]
            count++
    }
    return count
}

; This is a one-click bulk selection over the current reviewed folder,
; not a second sorting pipeline. The normal batch mover handles execution,
; partial failures, stop, identity checks and per-file undo.
UA_TriageBatchSortConfident(*) {
    global UA_TriageBatchPlans, UA_TriageBatchRows, UA_TriageBatchControls
    global UA_TriageBatchList, UA_TriageBatchRunning
    if UA_TriageBatchRunning || !IsObject(UA_TriageBatchList)
        return false

    ; Make every plan visible before applying; ordinary Sort checked retains
    ; its existing visible-only behavior.
    UA_TriageBatchControls["Filter"].Choose(1)
    UA_TriageBatchControls["Group"].Choose(1)
    UA_TriageBatchPopulate()
    count := UA_TriageBatchChooseConfident(UA_TriageBatchPlans)
    for row, index in UA_TriageBatchRows
        UA_TriageBatchList.Modify(row, UA_TriageBatchPlans[index]["Checked"] ? "Check" : "-Check")
    if !count
        return UA_TriageStatus("No high-confidence file suggestions. Review uncertain items manually.")
    if MsgBox("Sort " count " confidently categorized file(s) from this folder?"
        Chr(10) Chr(10) "Only the reviewed files are moved. Other files and subfolders remain unchanged."
        Chr(10) "Each move is reversible using the existing triage undo history.",
        "Confirm whole-folder sort", "YesNo Icon?") != "Yes"
        return false
    return UA_TriageBatchApply()
}

UA_TriageBatchDestination(*) {
    global UA_TriageBatchPlans, UA_TriageBatchRows, UA_TriageBatchList
    if UA_TriageBatchRunning
        return
    folder := UA_TriagePickFolder(UA_TriageSourceDir, "Destination for checked files", UA_TriageBatchGui)
    if folder = ""
        return
    return UA_TriageBatchSetDestination(folder)
}

UA_TriageBatchSetDestination(folder) {
    if UA_TriageBatchRunning || !DirExist(folder)
        return false
    reserved := Map(), row := 0
    for plan in UA_TriageBatchPlans
        if plan["Destination"] != ""
            reserved[StrLower(plan["Destination"])] := true
    while row := UA_TriageBatchList.GetNext(row, "Checked") {
        plan := UA_TriageBatchPlans[UA_TriageBatchRows[row]]
        if DirExist(plan["Source"]) || plan["Result"] = "Moved"
            continue
        SplitPath(plan["Source"], &name, &parent, &ext, &stem)
        if plan.Get("AIPlan", false) {
            try {
                UA_TriageAI_StillValid(plan)
                UA_TriageAI_SafePath(folder)
            } catch as aiErr {
                plan["Label"] := aiErr.Message
                continue
            }
            if plan["Destination"] != ""
                SplitPath(plan["Destination"], &name, , &ext, &stem)
        }
        if StrLower(RTrim(parent, "\")) = StrLower(RTrim(folder, "\"))
            continue
        destination := folder "\" name, suffix := 1
        while FileExist(destination) || reserved.Has(StrLower(destination)) {
            suffix++
            destination := folder "\" (ext != "" ? stem " (" suffix ")." ext : name " (" suffix ")")
        }
        reserved[StrLower(destination)] := true
        plan["Destination"] := destination, plan["Label"] := "Chosen destination", plan["Kind"] := "Ready to sort"
        if plan.Get("AIPlan", false)
            plan["AIManual"] := true, plan["Certain"] := false, plan["Result"] := "Waiting"
    }
    UA_TriageBatchControls["Group"].Choose(1)
    UA_TriageBatchPopulate()
    return true
}

UA_TriageBatchSaveRule(*) {
    global UA_TriageBatchRows, UA_TriageBatchPlans, UA_TriageRuleControls
    if UA_TriageBatchRunning
        return
    row := UA_TriageBatchList.GetNext(0, "Checked")
    if !row
        return UA_TriageStatus("Check a file to use as a rule example.")
    plan := UA_TriageBatchPlans[UA_TriageBatchRows[row]]
    if plan["Destination"] = "" || DirExist(plan["Source"])
        return UA_TriageStatus("Choose a destination for this file first.")
    SplitPath(plan["Source"], &name, , &extension)
    SplitPath(plan["Destination"], , &folder)
    UA_TriageRulesShow()
    UA_TriageRuleControls["Pattern"].Value := name
    UA_TriageRuleControls["Extensions"].Value := extension
    UA_TriageRuleControls["Destination"].Value := folder
    UA_TriageRuleControls["Status"].Value := "Review the filename pattern (for example Invoice*.pdf), then Save rule. Reopen folder review to apply saved rules."
}

UA_TriageBatchApply(*) {
    global UA_TriageBatchRunning, UA_TriageBatchDispatch, UA_TriageBatchCancel
    global UA_TriageBatchList, UA_TriageBatchPlans, UA_TriagePending, UA_TriageIndex, UA_TriageStatusMessage, UA_TriageBatchRows
    if UA_TriageBatchRunning || !IsObject(UA_TriageBatchList) || !UA_ModuleEnabled("File Triage Mode")
        return false
    rows := [], row := 0
    while row := UA_TriageBatchList.GetNext(row, "Checked")
        rows.Push(row)
    if !rows.Length
        return UA_TriageStatus("Check at least one file in the auto-sort review.")
    UA_TriageBatchRunning := true, UA_TriageBatchCancel := false, completed := 0, stoppedReason := ""
    originalIndex := UA_TriageIndex
    try {
        for row in rows {
            if UA_TriageBatchCancel || !UA_ModuleEnabled("File Triage Mode")
                break
            plan := UA_TriageBatchPlans[UA_TriageBatchRows[row]]
            if plan["Destination"] = "" || DirExist(plan["Source"]) || plan["Result"] = "Moved"
                continue
            ; Use the reviewed snapshot. Identity and collision guards in Apply
            ; recheck the source and exact destination immediately before moving.
            UA_TriageIndex := plan["Index"], UA_TriagePending := plan
            UA_TriageBatchDispatch := true
            try success := UA_TriageApplyPending()
            finally UA_TriageBatchDispatch := false
            plan["Checked"] := false, plan["Result"] := success ? "Moved" : "Failed — stopped"
            UA_TriageBatchList.Modify(row, "-Check", , , , success ? "Moved" : "Failed — stopped")
            if !success {
                stoppedReason := UA_TriageStatusMessage
                break
            }
            completed++
            Sleep(0) ; Process Stop between moves, never midway through a move.
        }
    } finally {
        UA_TriageIndex := Min(originalIndex, UA_TriageIndex), UA_TriagePending := 0
        UA_TriageBatchRunning := false, UA_TriageBatchDispatch := false
        if completed
            UA_TriageStatus("Auto-sort moved " completed " file(s). " (stoppedReason != "" ? "Stopped: " stoppedReason : UA_TriageBatchCancel ? "Stopped by you. " : "Repeat Ctrl+Z to undo each move."))
        UA_TriageRefreshView()
        UA_TriageWorkspace_Save()
    }
    return completed
}

UA_TriageBatchClose(*) {
    global UA_TriageBatchGui, UA_TriageBatchList, UA_TriageBatchRunning, UA_TriageBatchCancel
    if UA_TriageBatchRunning {
        UA_TriageBatchCancel := true
        return
    }
    if IsObject(UA_TriageBatchGui)
        UA_TriageBatchGui.Destroy()
    UA_TriageBatchGui := 0, UA_TriageBatchList := 0
}

UA_TriageRulesShow(*) {
    global UA_TriageRulesGui, UA_TriageRuleControls, UA_TriageRuleSelected, UA_TriageBatchRunning
    if UA_TriageBatchRunning
        return
    UA_TriageRulesClose()
    g := UA_TriageRulesGui := Gui("+Owner" TriageGui.Hwnd, "File sorting rules")
    Theme.ApplyWindow(g)
    UA_TriageRuleSelected := 0, UA_TriageRuleControls := Map()
    g.Add("Text", "xm w760 h38", "Smart sorting uses enabled rules first. All conditions must match. Rules pointing to different folders cause a conflict; those files are left for manual sorting.")
    list := UA_TriageRuleControls["List"] := g.Add("ListView", "xm y+8 w760 h200 Checked -Multi NoSortHdr", ["Filename pattern", "Category / extensions", "Size MB", "Destination"])
    list.ModifyCol(1, 150), list.ModifyCol(2, 170), list.ModifyCol(3, 100), list.ModifyCol(4, 330)
    list.OnEvent("ItemSelect", UA_TriageRuleSelect), list.OnEvent("ItemCheck", UA_TriageRuleChecked)
    list.GetPos(, &listY, , &listHeight)
    rowY := listY + listHeight + 12
    editStyle := " c" Theme.Get("TextPrimary") " Background" Theme.Get("Input")
    g.Add("Text", "x12 y" rowY " w370 h20", "Filename pattern (* and ? wildcards)")
    g.Add("Text", "x398 y" rowY " w370 h20", "Extensions: pdf,docx (blank = any)")
    UA_TriageRuleControls["Pattern"] := g.Add("Edit", "x12 y" (rowY + 24) " w370 h28" editStyle, "*")
    UA_TriageRuleControls["Extensions"] := g.Add("Edit", "x398 y" (rowY + 24) " w370 h28" editStyle)
    rowY += 62
    g.Add("Text", "x12 y" rowY " w230 h20", "Category")
    g.Add("Text", "x254 y" rowY " w240 h20", "Minimum MB")
    g.Add("Text", "x506 y" rowY " w262 h20", "Maximum MB (0 = unlimited)")
    UA_TriageRuleControls["Category"] := g.Add("DropDownList", "x12 y" (rowY + 24) " w230", ["Any", "Images", "Documents", "Video", "Audio", "Archives", "Code", "Other"])
    UA_TriageRuleControls["Category"].Value := 1
    UA_TriageRuleControls["Min"] := g.Add("Edit", "x254 y" (rowY + 24) " w240 h28" editStyle, "0")
    UA_TriageRuleControls["Max"] := g.Add("Edit", "x506 y" (rowY + 24) " w262 h28" editStyle, "0")
    rowY += 62
    g.Add("Text", "x12 y" rowY " w760 h20", "Destination folder")
    UA_TriageRuleControls["Destination"] := g.Add("Edit", "x12 y" (rowY + 24) " w610 h28 ReadOnly" editStyle)
    g.Add("Button", "x630 y" (rowY + 24) " w140 h28", "Choose folder...").OnEvent("Click", UA_TriageRuleChooseFolder)
    g.Add("Button", "xm y+10 w140 h30", "Save rule").OnEvent("Click", UA_TriageRuleSaveEditor)
    g.Add("Button", "x+8 w130 h30", "New rule").OnEvent("Click", UA_TriageRuleNew)
    g.Add("Button", "x+8 w130 h30", "Delete selected").OnEvent("Click", UA_TriageRuleDelete)
    UA_TriageRuleControls["Status"] := g.Add("Text", "xm y+8 w760 h36")
    g.OnEvent("Close", UA_TriageRulesClose), g.OnEvent("Escape", UA_TriageRulesClose)
    UA_TriageRulesPopulate(), Theme.ApplyControls(g), g.Show()
}

UA_TriageRulesPopulate() {
    global UA_TriageRules, UA_TriageRuleControls, UA_TriageRuleBuilding, UA_TriageRulesError
    UA_TriageRuleBuilding := true
    try {
        list := UA_TriageRuleControls["List"], list.Delete()
        for rule in UA_TriageRules
            list.Add(rule["enabled"] ? "Check" : "", rule["pattern"], rule["category"] " / " rule["extensions"], rule["minMB"] " - " (rule["maxMB"] ? rule["maxMB"] : "any"), rule["destination"])
        UA_TriageRuleControls["Status"].Value := UA_TriageRulesError != "" ? UA_TriageRulesError : "Rules save in Documents\UnifiedAssist\TriageRules.json and apply immediately."
    } finally UA_TriageRuleBuilding := false
}

UA_TriageRuleSelect(ctrl, row, selected) {
    global UA_TriageRuleBuilding, UA_TriageRuleSelected, UA_TriageRules, UA_TriageRuleControls
    if UA_TriageRuleBuilding || !selected || row > UA_TriageRules.Length
        return
    UA_TriageRuleSelected := row, rule := UA_TriageRules[row]
    for key, field in Map("Pattern", "pattern", "Extensions", "extensions", "Destination", "destination", "Min", "minMB", "Max", "maxMB")
        UA_TriageRuleControls[key].Value := rule[field]
    UA_TriageRuleControls["Category"].Choose(rule["category"])
}

UA_TriageRuleChecked(ctrl, row, checked) {
    global UA_TriageRuleBuilding, UA_TriageRules, UA_TriageRuleControls
    if UA_TriageRuleBuilding || row > UA_TriageRules.Length
        return
    rules := UA_TriageRules.Clone(), rules[row] := rules[row].Clone(), rules[row]["enabled"] := checked
    try UA_TriageRulesCommit(rules)
    catch as err {
        UA_TriageRulesPopulate()
        UA_TriageRuleControls["Status"].Value := err.Message
    }
    UA_TriageRefreshView()
}

UA_TriageRuleChooseFolder(*) {
    global UA_TriageRuleControls
    folder := UA_TriagePickFolder(UA_TriageRuleControls["Destination"].Value, "Choose rule destination", UA_TriageRulesGui)
    if folder != ""
        UA_TriageRuleControls["Destination"].Value := folder
}

UA_TriageRuleSaveEditor(*) {
    global UA_TriageRuleSelected, UA_TriageRules, UA_TriageRuleControls
    try {
        rule := Map("pattern", UA_TriageRuleControls["Pattern"].Value, "extensions", UA_TriageRuleControls["Extensions"].Value,
            "category", UA_TriageRuleControls["Category"].Text, "destination", UA_TriageRuleControls["Destination"].Value,
            "minMB", UA_TriageRuleControls["Min"].Value, "maxMB", UA_TriageRuleControls["Max"].Value,
            "enabled", UA_TriageRuleSelected ? UA_TriageRules[UA_TriageRuleSelected]["enabled"] : true)
        if !DirExist(rule["destination"])
            throw Error("Choose an existing destination folder.")
        rules := UA_TriageRules.Clone()
        if UA_TriageRuleSelected
            rules[UA_TriageRuleSelected] := rule
        else
            rules.Push(rule)
        UA_TriageRulesCommit(rules), UA_TriageRuleNew(), UA_TriageRulesPopulate(), UA_TriageRefreshView()
    } catch as err
        UA_TriageRuleControls["Status"].Value := err.Message
}

UA_TriageRuleNew(*) {
    global UA_TriageRuleSelected, UA_TriageRuleControls
    UA_TriageRuleSelected := 0
    UA_TriageRuleControls["List"].Modify(0, "-Select")
    UA_TriageRuleControls["Pattern"].Value := "*", UA_TriageRuleControls["Extensions"].Value := ""
    UA_TriageRuleControls["Min"].Value := "0", UA_TriageRuleControls["Max"].Value := "0"
    UA_TriageRuleControls["Destination"].Value := "", UA_TriageRuleControls["Category"].Value := 1
}

UA_TriageRuleDelete(*) {
    global UA_TriageRuleSelected, UA_TriageRules, UA_TriageRuleControls
    if !UA_TriageRuleSelected
        return
    rules := UA_TriageRules.Clone(), rules.RemoveAt(UA_TriageRuleSelected)
    try {
        UA_TriageRulesCommit(rules), UA_TriageRuleNew(), UA_TriageRulesPopulate(), UA_TriageRefreshView()
    } catch as err
        UA_TriageRuleControls["Status"].Value := err.Message
}

UA_TriageRulesClose(*) {
    global UA_TriageRulesGui, UA_TriageRuleControls
    if IsObject(UA_TriageRulesGui)
        UA_TriageRulesGui.Destroy()
    UA_TriageRulesGui := 0, UA_TriageRuleControls := Map()
}
