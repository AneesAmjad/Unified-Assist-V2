; Workspace controls and resumable state for the existing File Triage engine.
; No new file mover: all operations use UA_TriagePlan / UA_TriageApplyPending.
class UA_TriageWorkspace {
    static Quick := false
    static Expanded := false
    static Filter := Map("ext", "", "size", 1, "age", 1)
    static RenameFolder := ""
    static Sessions := Map()
    static Recent := []
    static PreviewGui := 0
    static PreviewControls := Map()
    static PreviewPath := ""
    static DestinationGui := 0
    static HistoryGui := 0
    static Saving := false
    static StorageOK := true
    static SkippedIdentity := Map()
    static DestinationSource := ""
    static DestinationIdentity := ""
}

UA_TriageWorkspace_Init() {
    cfg := UA_GetConfigPath("Triage.ini")
    UA_TriageWorkspace.Quick := false ; Review is the safe default for every session.
    UA_TriageWorkspace.Expanded := IniRead(cfg, "Workspace", "Expanded", "0") = "1"
    UA_TriageWorkspace.Filter := Map("ext", "", "size", 1, "age", 1)
    UA_TriageWorkspace.RenameFolder := ""
    UA_TriageWorkspace.Sessions := Map(), UA_TriageWorkspace.Recent := []
    UA_TriageWorkspace.StorageOK := true
    UA_TriageWorkspace.SkippedIdentity := Map()
    storage := UA_GetConfigPath("TriageSessions.json")
    if !FileExist(storage)
        return
    try {
        data := Json.parse(FileRead(storage, "UTF-8"), false, true)
        if !(data is Map) || data.Get("version", 0) != 1 || !(data.Get("sessions", 0) is Map)
            throw Error("Unsupported triage session format.")
        UA_TriageWorkspace.Sessions := data["sessions"]
        for folder in data.Get("recent", [])
            if Type(folder) = "String" && DirExist(folder) && UA_TriageWorkspace.Recent.Length < 20
                UA_TriageWorkspace.Recent.Push(folder)
    } catch as err {
        UA_TriageWorkspace.StorageOK := false
        UA_Diag_Record("File Triage Mode", "Load saved sessions", err)
        UA_TriageStatus("Saved sessions could not be read; the saved file will not be overwritten.")
    }
}

UA_TriageWorkspace_FolderKey() {
    return StrLower(RTrim(UA_TriageSourceDir, "\"))
}

UA_TriageWorkspace_Resume(freshQueue) {
    global UA_TriageQueue, UA_TriageIndex, UA_TriageHistory, UA_TriageUndoRecord, UA_TriageOutcomes
    snapshot := UA_TriageWorkspace.Sessions.Get(UA_TriageWorkspace_FolderKey(), 0)
    if !(snapshot is Map)
        return
    try {
        if !(snapshot.Get("queue", 0) is Array) || !(snapshot.Get("history", 0) is Array)
            || !(snapshot.Get("outcomes", 0) is Map) || !(snapshot.Get("skippedIdentity", 0) is Map)
            throw Error("Invalid saved triage session.")
        fresh := Map(), used := Map(), queue := [], history := [], outcomes := Map(), renamed := Map()
        for path in freshQueue
            fresh[StrLower(path)] := path
        for record in snapshot["history"] {
            if !(record is Map)
                continue
            source := record.Get("Source", ""), destination := record.Get("Destination", "")
            SplitPath(source, , &sourceParent)
            if StrLower(RTrim(sourceParent, "\")) != UA_TriageWorkspace_FolderKey()
                || !RegExMatch(destination, "i)^(?:[a-z]:\\|\\\\[^\\]+\\[^\\]+)")
                || record.Get("Identity", "") = "" || FileExist(source)
                || !FileExist(destination) || UA_TriageIdentity(destination) != record["Identity"]
                continue
            history.Push(record.Clone())
            renamed[StrLower(destination)] := true
        }
        for path in snapshot["queue"] {
            if Type(path) != "String"
                continue
            SplitPath(path, , &parent)
            if StrLower(RTrim(parent, "\")) != UA_TriageWorkspace_FolderKey()
                || used.Has(StrLower(path))
                continue
            key := StrLower(path), prior := snapshot["outcomes"].Get(path, "")
            if fresh.Has(key) && !renamed.Has(key) {
                current := fresh[key]
                queue.Push(current), used[key] := true
                if prior = "skip" && snapshot["skippedIdentity"].Get(path, "") != ""
                    && UA_TriageIdentity(current) = snapshot["skippedIdentity"][path] {
                    outcomes[current] := "skip"
                    UA_TriageWorkspace.SkippedIdentity[current] := snapshot["skippedIdentity"][path]
                }
            } else if !FileExist(path) && prior != "" && prior != "skip" {
                queue.Push(path), used[key] := true, outcomes[path] := prior
            }
        }
        for path in freshQueue {
            key := StrLower(path)
            if !used.Has(key) && !renamed.Has(key)
                queue.Push(path), used[key] := true
        }
        ; Rebase undo indexes against the reconstructed queue, not stale positions.
        validHistory := []
        for record in history {
            for index, path in queue {
                if StrLower(path) = StrLower(record["Source"]) {
                    record["Index"] := index
                    validHistory.Push(record)
                    break
                }
            }
        }
        UA_TriageQueue := queue, UA_TriageOutcomes := outcomes
        UA_TriageHistory := validHistory
        UA_TriageUndoRecord := validHistory.Length ? validHistory[-1] : 0
        UA_TriageIndex := 1
        nextPath := snapshot.Get("current", "")
        for index, path in queue {
            if StrLower(path) = StrLower(nextPath) {
                UA_TriageIndex := index
                break
            }
        }
        UA_TriageStatus("Resumed saved folder session. New files are included.")
    } catch as err {
        UA_Diag_Record("File Triage Mode", "Resume session", err)
        UA_TriageStatus("Saved session could not be resumed; using the current folder contents.")
    }
}

UA_TriageWorkspace_Save() {
    if UA_TriageWorkspace.Saving || !UA_TriageWorkspace.StorageOK || UA_TriageSourceDir = ""
        return
    UA_TriageWorkspace.Saving := true
    try {
        skippedIdentity := Map()
        for path, outcome in UA_TriageOutcomes
            if outcome = "skip" && UA_TriageWorkspace.SkippedIdentity.Has(path)
                skippedIdentity[path] := UA_TriageWorkspace.SkippedIdentity[path]
        UA_TriageWorkspace.Sessions[UA_TriageWorkspace_FolderKey()] := Map(
            "queue", UA_TriageQueue, "outcomes", UA_TriageOutcomes,
            "history", UA_TriageHistory, "current", UA_TriageCurrent(), "skippedIdentity", skippedIdentity)
        UA_Config_Write(UA_GetConfigPath("TriageSessions.json"), Map("version", 1,
            "sessions", UA_TriageWorkspace.Sessions, "recent", UA_TriageWorkspace.Recent))
    } catch as err {
        UA_Diag_Record("File Triage Mode", "Save session", err)
        UA_TriageStatus("Session could not be saved: " err.Message)
    } finally UA_TriageWorkspace.Saving := false
}

UA_TriageWorkspace_AddHeader(g) {
    global UA_TriageControls
    c := UA_TriageControls
    c["Mode"] := g.Add("DropDownList", "xm y+8 w150 Choose1", ["Review mode", "Quick mode"])
    c["Mode"].OnEvent("Change", UA_TriageWorkspace_Mode)
    c["Prev"] := g.Add("Button", "x+6 w90 h28", "< Previous")
    c["Prev"].OnEvent("Click", UA_TriageWorkspace_Navigate.Bind(-1))
    c["Next"] := g.Add("Button", "x+6 w90 h28", "Next >")
    c["Next"].OnEvent("Click", UA_TriageWorkspace_Navigate.Bind(1))
    c["PreviewToggle"] := g.Add("Button", "x+6 w128 h28", "Show preview")
    c["PreviewToggle"].OnEvent("Click", UA_TriageWorkspace_TogglePreview)
    c["History"] := g.Add("Button", "x+6 w100 h28", "History...")
    c["History"].OnEvent("Click", UA_TriageWorkspace_History)
    c["Progress"] := g.Add("Progress", "xm y+8 w700 h7 Range0-100", 0)
    g.Add("Text", "xm y+8 w700", "Filter remaining items: extension / size / modified")
    c["FilterExt"] := g.Add("Edit", "xm y+4 w160 h26", "")
    c["FilterSize"] := g.Add("DropDownList", "x+6 w170 Choose1", ["Any size", "Under 1 MB", "1-100 MB", "100 MB or more"])
    c["FilterAge"] := g.Add("DropDownList", "x+6 w170 Choose1", ["Any date", "Last 7 days", "Last 30 days", "Older than 30 days"])
    for field in ["FilterExt", "FilterSize", "FilterAge"]
        c[field].OnEvent("Change", UA_TriageWorkspace_FilterDirty)
    c["FilterApply"] := g.Add("Button", "x+6 w90 h28", "Filter")
    c["FilterApply"].OnEvent("Click", UA_TriageWorkspace_Filter)
    g.Add("Button", "x+6 w80 h28", "Clear").OnEvent("Click", UA_TriageWorkspace_ClearFilter)
    g.Add("Text", "xm y+3 w700 c" Theme.Get("TextMuted"), "Extensions: pdf,jpg (blank = all; use folders for directories). Filters also apply to batch review.")
}

UA_TriageWorkspace_AddFooter(g) {
    global UA_TriageControls
    c := UA_TriageControls
    c["RenameMove"] := g.Add("Button", "xm y+8 w166 h30", "Rename & move...")
    c["RenameMove"].OnEvent("Click", UA_TriageWorkspace_RenameMove)
    c["Duplicates"] := g.Add("Button", "x+6 w166 h30", "Find duplicates...")
    c["Duplicates"].OnEvent("Click", UA_TriageWorkspace_Duplicates)
    c["RuleHint"] := g.Add("Button", "x+6 w166 h30", "Suggest a rule...")
    c["RuleHint"].OnEvent("Click", UA_TriageWorkspace_Rule)
    c["MatchCount"] := g.Add("Text", "x+6 w178 h30 +0x200 c" Theme.Get("TextSecondary"), "")
}

UA_TriageWorkspace_Mode(ctrl, *) {
    global UA_TriagePending, UA_TriageRenameMode
    if UA_TriageBusy || UA_TriageBatchRunning {
        ctrl.Choose(UA_TriageWorkspace.Quick ? 2 : 1)
        return
    }
    UA_TriageWorkspace.Quick := ctrl.Value = 2
    UA_TriagePending := 0, UA_TriageRenameMode := false
    UA_TriageWorkspace.RenameFolder := ""
    UA_TriageStatus(UA_TriageWorkspace.Quick
        ? "Quick mode: archive, favorite destinations and confident suggestions apply immediately. Delete and rename still require review."
        : "Review mode: inspect the exact destination, then Apply & Next.")
    UA_TriageRefreshView()
}

UA_TriageWorkspace_CanQuick(action, path) {
    if DirExist(path) || UA_TriageBatchRunning
        return false
    if action = "archive" || action = "project" || action = "rename_later"
        return true
    if action = "suggested" {
        try return UA_TriageSuggest(path)["Certain"]
    }
    return false
}

UA_TriageWorkspace_FilterDirty(*) {
    global UA_TriagePending
    if UA_TriageBusy || UA_TriageBatchRunning
        return
    ; Enter in a filter input must not execute an old pending file operation.
    UA_TriagePending := 0
    if UA_TriageControls.Has("Apply")
        UA_TriageControls["Apply"].Enabled := false
    if UA_TriageControls.Has("Preview")
        UA_TriageControls["Preview"].Value := "Click Filter to apply the new filter values."
    UA_TriageStatus("Filter values changed. Click Filter to apply them.")
}

UA_TriageWorkspace_Filter(*) {
    global UA_TriageIndex, UA_TriagePending, UA_TriageRenameMode
    if UA_TriageBusy || UA_TriageBatchRunning
        return
    c := UA_TriageControls, ext := StrLower(Trim(c["FilterExt"].Value))
    if ext != "" && !RegExMatch(ext, "^[a-z0-9.,\s-]+$")
        return UA_TriageStatus("Enter extensions separated by commas, such as pdf,jpg.")
    UA_TriageWorkspace.Filter := Map("ext", ext, "size", c["FilterSize"].Value, "age", c["FilterAge"].Value)
    UA_TriageIndex := 1, UA_TriagePending := 0, UA_TriageRenameMode := false
    UA_TriageWorkspace.RenameFolder := ""
    UA_TriageStatus("Filters applied to remaining items."), UA_TriageRefreshView()
}

UA_TriageWorkspace_ClearFilter(*) {
    if UA_TriageBusy || UA_TriageBatchRunning
        return
    c := UA_TriageControls
    c["FilterExt"].Value := "", c["FilterSize"].Choose(1), c["FilterAge"].Choose(1)
    UA_TriageWorkspace_Filter()
}

UA_TriageWorkspace_Matches(path) {
    filter := UA_TriageWorkspace.Filter
    if filter["ext"] = "" && filter["size"] = 1 && filter["age"] = 1
        return true
    try {
        isFolder := !!DirExist(path)
        SplitPath(path, , , &ext)
        if filter["ext"] != "" {
            matched := false
            for token in StrSplit(filter["ext"], ",") {
                token := LTrim(Trim(token), ".")
                if token != "" && token = (isFolder ? "folders" : StrLower(ext)) {
                    matched := true
                    break
                }
            }
            if !matched
                return false
        }
        if filter["size"] != 1 {
            if isFolder
                return false
            size := FileGetSize(path)
            if (filter["size"] = 2 && size >= 1048576)
                || (filter["size"] = 3 && (size < 1048576 || size >= 104857600))
                || (filter["size"] = 4 && size < 104857600)
                return false
        }
        if filter["age"] != 1 {
            days := DateDiff(A_Now, FileGetTime(path, "M"), "Days")
            if (filter["age"] = 2 && days > 7) || (filter["age"] = 3 && days > 30)
                || (filter["age"] = 4 && days <= 30)
                return false
        }
        return true
    } catch
        return false
}

UA_TriageWorkspace_Eligible(index) {
    if index < 1 || index > UA_TriageQueue.Length
        return false
    path := UA_TriageQueue[index]
    return !UA_TriageOutcomes.Has(path) && !!FileExist(path) && UA_TriageWorkspace_Matches(path)
}

UA_TriageWorkspace_NormalizeIndex() {
    global UA_TriageIndex, UA_TriagePending, UA_TriageRenameMode
    if UA_TriageWorkspace_Eligible(UA_TriageIndex)
        return
    oldIndex := UA_TriageIndex
    UA_TriageIndex := UA_TriageQueue.Length + 1
    loop UA_TriageQueue.Length {
        index := Mod(Max(1, oldIndex) - 1 + A_Index - 1, UA_TriageQueue.Length) + 1
        if UA_TriageWorkspace_Eligible(index) {
            UA_TriageIndex := index
            break
        }
    }
    if oldIndex != UA_TriageIndex {
        UA_TriagePending := 0, UA_TriageRenameMode := false
        UA_TriageWorkspace.RenameFolder := ""
    }
}

UA_TriageWorkspace_Navigate(direction, *) {
    global UA_TriageIndex, UA_TriagePending, UA_TriageRenameMode
    if UA_TriageBusy || UA_TriageBatchRunning
        return
    index := UA_TriageIndex + direction
    while index >= 1 && index <= UA_TriageQueue.Length {
        if UA_TriageWorkspace_Eligible(index) {
            UA_TriageIndex := index, UA_TriagePending := 0, UA_TriageRenameMode := false
            UA_TriageWorkspace.RenameFolder := ""
            UA_TriageStatus("Navigated without changing item status.")
            UA_TriageRefreshView()
            return true
        }
        index += direction
    }
    return UA_TriageStatus("No more matching items in that direction.")
}

UA_TriageWorkspace_Refresh(current) {
    c := UA_TriageControls
    if !c.Has("Progress")
        return
    done := 0, matching := 0, prev := false, next := false
    for index, path in UA_TriageQueue {
        if UA_TriageOutcomes.Has(path) || !FileExist(path)
            done++
        else if UA_TriageWorkspace_Matches(path) {
            matching++
            prev := prev || index < UA_TriageIndex
            next := next || index > UA_TriageIndex
        }
    }
    c["Progress"].Value := Round(100 * done / Max(1, UA_TriageQueue.Length))
    c["MatchCount"].Value := matching " matching items"
    c["Prev"].Enabled := prev && !UA_TriageBusy
    c["Next"].Enabled := next && !UA_TriageBusy
    c["RenameMove"].Enabled := current != "" && !UA_TriageBusy
    suggestion := UA_TriageWorkspace_RuleCandidate()
    c["RuleHint"].Enabled := IsObject(suggestion)
    c["RuleHint"].Text := IsObject(suggestion) ? "Suggest rule (" suggestion["count"] " moves)" : "Suggest a rule..."
    c["History"].Enabled := UA_TriageHistory.Length > 0
    c["PreviewToggle"].Text := UA_TriageWorkspace.Expanded ? "Hide preview" : "Show preview"
    if !UA_TriageBatchRunning && IsObject(UA_TriageWorkspace.PreviewGui) {
        try UA_TriageWorkspace_UpdatePreview(current)
        catch as err
            UA_Diag_Record("File Triage Mode", "Refresh preview", err)
    }
}

UA_TriageWorkspace_Record(plan) {
    if plan["Action"] != "project" && plan["Action"] != "rename_move"
        return
    SplitPath(plan["Destination"], , &folder)
    recent := [folder]
    for existing in UA_TriageWorkspace.Recent
        if StrLower(existing) != StrLower(folder) && recent.Length < 20
            recent.Push(existing)
    UA_TriageWorkspace.Recent := recent
}

UA_TriageWorkspace_Destinations(*) {
    if UA_TriageBusy || UA_TriageBatchRunning || UA_TriageCurrent() = ""
        return
    if IsObject(UA_TriageWorkspace.DestinationGui) {
        UA_TriageWorkspace.DestinationGui.Show()
        return
    }
    UA_TriageWorkspace.DestinationSource := UA_TriageCurrent()
    UA_TriageWorkspace.DestinationIdentity := UA_TriageIdentity(UA_TriageWorkspace.DestinationSource)
    g := UA_TriageWorkspace.DestinationGui := Gui("+Owner" TriageGui.Hwnd, "Find destination")
    Theme.ApplyWindow(g)
    g.Add("Text", "xm w590", "Search favorites and recently used folders, or browse for a new one.")
    search := g.Add("Edit", "xm y+6 w590")
    list := g.Add("ListView", "xm y+6 w590 h260 -Multi NoSortHdr", ["Folder", "Full path"])
    list.ModifyCol(1, 120), list.ModifyCol(2, 460)
    paths := [], seen := Map()
    loop 6 {
        path := IniRead(UA_GetConfigPath("Triage.ini"), "Destinations", "Slot" A_Index, "")
        if DirExist(path) && !seen.Has(StrLower(path)) {
            paths.Push(["Favorite " A_Index, path]), seen[StrLower(path)] := true
        }
    }
    for path in UA_TriageWorkspace.Recent {
        if DirExist(path) && !seen.Has(StrLower(path)) {
            paths.Push(["Recent", path]), seen[StrLower(path)] := true
        }
    }
    search.OnEvent("Change", (*) => UA_TriageWorkspace_FillDestinations(list, paths, search.Value))
    list.OnEvent("DoubleClick", (*) => UA_TriageWorkspace_ChooseDestination(list))
    g.Add("Button", "xm y+8 w150 Default", "Select").OnEvent("Click", (*) => UA_TriageWorkspace_ChooseDestination(list))
    g.Add("Button", "x+8 w150", "Browse...").OnEvent("Click", (*) => UA_TriageWorkspace_BrowseDestination(g))
    g.Add("Button", "x+8 w100", "Close").OnEvent("Click", UA_TriageWorkspace_CloseDestinations)
    g.OnEvent("Close", UA_TriageWorkspace_CloseDestinations), g.OnEvent("Escape", UA_TriageWorkspace_CloseDestinations)
    UA_TriageWorkspace_FillDestinations(list, paths, "")
    Theme.ApplyControls(g), g.Show()
}

UA_TriageWorkspace_FillDestinations(list, paths, query) {
    list.Delete()
    for entry in paths
        if Trim(query) = "" || InStr(entry[2], Trim(query))
            list.Add("", entry[1], entry[2])
    if list.GetCount()
        list.Modify(1, "Select")
}

UA_TriageWorkspace_ChooseDestination(list) {
    row := list.GetNext()
    if row
        UA_TriageWorkspace_UseDestination(list.GetText(row, 2))
}

UA_TriageWorkspace_BrowseDestination(g) {
    folder := UA_TriagePickFolder(UA_TriageSourceDir, "Choose destination", g)
    if folder != ""
        UA_TriageWorkspace_UseDestination(folder)
}

UA_TriageWorkspace_UseDestination(folder) {
    global UA_TriageProjectDir
    if !DirExist(folder) || UA_TriageBusy || UA_TriageBatchRunning
        return
    if UA_TriageWorkspace.DestinationSource != UA_TriageCurrent() || UA_TriageWorkspace.DestinationIdentity = ""
        || UA_TriageIdentity(UA_TriageWorkspace.DestinationSource) != UA_TriageWorkspace.DestinationIdentity {
        UA_TriageWorkspace_CloseDestinations()
        return UA_TriageStatus("The current item changed. Reopen the destination picker.")
    }
    UA_TriageWorkspace_CloseDestinations()
    UA_TriageProjectDir := folder
    try IniWrite(folder, UA_GetConfigPath("Triage.ini"), "Destinations", "Project")
    return UA_TriageApplyAction("project")
}

UA_TriageWorkspace_CloseDestinations(*) {
    UA_TriageWorkspace.DestinationSource := "", UA_TriageWorkspace.DestinationIdentity := ""
    if IsObject(UA_TriageWorkspace.DestinationGui) {
        g := UA_TriageWorkspace.DestinationGui
        UA_TriageWorkspace.DestinationGui := 0
        g.Destroy()
    }
}

UA_TriageWorkspace_RenameMove(*) {
    if UA_TriageBusy || UA_TriageBatchRunning || UA_TriageCurrent() = ""
        return
    source := UA_TriageCurrent(), identity := UA_TriageIdentity(source)
    folder := UA_TriagePickFolder(DirExist(UA_TriageProjectDir) ? UA_TriageProjectDir : UA_TriageSourceDir, "Rename and move to")
    if folder = ""
        return
    if source != UA_TriageCurrent() || identity = "" || UA_TriageIdentity(source) != identity
        return UA_TriageStatus("The current item changed. Choose the destination again.")
    UA_TriageWorkspace.RenameFolder := folder
    UA_TriageApplyAction("rename_move")
}

UA_TriageWorkspace_Duplicates(*) {
    if UA_TriageBusy || UA_TriageBatchRunning || !DirExist(UA_TriageSourceDir)
        return
    if !UA_ModuleEnabled("Folder Management")
        return UA_TriageStatus("Enable Folder Management to use duplicate detection.")
    UA_FU_Open("duplicates", 0, [UA_TriageSourceDir])
}

UA_TriageWorkspace_RuleCandidate() {
    groups := Map(), candidate := 0
    for record in UA_TriageHistory {
        if record.Get("Label", "") != "Move to project" && record.Get("Label", "") != "Rename and move"
            continue
        if !FileExist(record["Destination"]) || DirExist(record["Destination"])
            continue
        SplitPath(record["Source"], , , &ext)
        SplitPath(record["Destination"], , &folder)
        ext := StrLower(ext)
        if !RegExMatch(ext, "^[a-z0-9]{1,20}$") || !DirExist(folder)
            continue
        key := ext "|" StrLower(folder)
        if !groups.Has(key)
            groups[key] := Map("extension", ext, "folder", folder, "count", 0)
        group := groups[key], group["count"]++
        if group["count"] >= 3 && (!IsObject(candidate) || group["count"] >= candidate["count"])
            candidate := group
    }
    return candidate
}

UA_TriageWorkspace_Rule(*) {
    global UA_TriageRuleControls
    if UA_TriageBusy || UA_TriageBatchRunning
        return
    candidate := UA_TriageWorkspace_RuleCandidate()
    if !IsObject(candidate)
        return UA_TriageStatus("Move at least three files of the same type to the same folder to suggest a rule.")
    UA_TriageRulesShow()
    UA_TriageRuleControls["Pattern"].Value := "*." candidate["extension"]
    UA_TriageRuleControls["Extensions"].Value := candidate["extension"]
    UA_TriageRuleControls["Destination"].Value := candidate["folder"]
    UA_TriageRuleControls["Status"].Value := "Suggested from " candidate["count"] " moves. Narrow the pattern if needed. Nothing is saved until you click Save rule."
}

UA_TriageWorkspace_History(*) {
    if IsObject(UA_TriageWorkspace.HistoryGui)
        UA_TriageWorkspace_CloseHistory()
    g := UA_TriageWorkspace.HistoryGui := Gui("+Owner" TriageGui.Hwnd, "Triage operation history")
    Theme.ApplyWindow(g)
    g.Add("Text", "xm w720", "Successful moves and renames. Undo restores the latest verified move first.")
    list := g.Add("ListView", "xm y+6 w720 h280 -Multi NoSortHdr", ["Action", "Original path", "Destination"])
    list.ModifyCol(1, 120), list.ModifyCol(2, 300), list.ModifyCol(3, 290)
    for record in UA_TriageHistory
        list.Add("", record["Label"], record["Source"], record["Destination"])
    g.Add("Button", "xm y+8 w150", "Undo latest").OnEvent("Click", (*) => UA_TriageWorkspace_UndoHistory())
    g.Add("Button", "x+8 w100", "Close").OnEvent("Click", UA_TriageWorkspace_CloseHistory)
    g.OnEvent("Close", UA_TriageWorkspace_CloseHistory), g.OnEvent("Escape", UA_TriageWorkspace_CloseHistory)
    Theme.ApplyControls(g), g.Show()
}

UA_TriageWorkspace_UndoHistory() {
    UA_TriageWorkspace_CloseHistory()
    UA_TriageUndo()
    if UA_TriageHistory.Length
        UA_TriageWorkspace_History()
}

UA_TriageWorkspace_CloseHistory(*) {
    if IsObject(UA_TriageWorkspace.HistoryGui) {
        g := UA_TriageWorkspace.HistoryGui
        UA_TriageWorkspace.HistoryGui := 0
        g.Destroy()
    }
}

UA_TriageWorkspace_TogglePreview(*) {
    if UA_TriageWorkspace.Expanded
        UA_TriageWorkspace_ClosePreview()
    else
        UA_TriageWorkspace_ShowPreview()
    if UA_TriageControls.Has("PreviewToggle")
        UA_TriageControls["PreviewToggle"].Text := UA_TriageWorkspace.Expanded ? "Hide preview" : "Show preview"
    try IniWrite(UA_TriageWorkspace.Expanded ? "1" : "0", UA_GetConfigPath("Triage.ini"), "Workspace", "Expanded")
}

UA_TriageWorkspace_ShowPreview() {
    if IsObject(UA_TriageWorkspace.PreviewGui) || !IsObject(TriageGui)
        return
    g := UA_TriageWorkspace.PreviewGui := Gui("+Owner" TriageGui.Hwnd " +ToolWindow", "Triage preview")
    UA_TriageWorkspace.Expanded := true
    Theme.ApplyWindow(g)
    c := UA_TriageWorkspace.PreviewControls := Map()
    c["Title"] := g.Add("Text", "xm w440 h42", "")
    c["Picture"] := g.Add("Picture", "xm y+6 w440 h270 Hidden", "")
    c["Text"] := g.Add("Edit", "xp yp w440 h270 ReadOnly Multi -Wrap", "")
    c["Details"] := g.Add("Text", "xm y+8 w440 h42", "")
    c["Open"] := g.Add("Button", "xm y+6 w180", "Open full file...")
    c["Open"].OnEvent("Click", UA_TriageWorkspace_OpenPreviewFile)
    g.Add("Button", "x+8 w120", "Close").OnEvent("Click", UA_TriageWorkspace_TogglePreview)
    g.OnEvent("Close", UA_TriageWorkspace_TogglePreview), g.OnEvent("Escape", UA_TriageWorkspace_TogglePreview)
    Theme.ApplyControls(g)
    UA_TriageWorkspace.PreviewPath := ""
    UA_TriageWorkspace_UpdatePreview(UA_TriageCurrent(), true)
    TriageGui.GetPos(&triageX, &triageY, &triageW, &triageH)
    g.Show("NA x" (triageX + triageW + 8) " y" triageY)
    ; Keep the companion preview on the same monitor where space permits.
    work := UA_FL_WorkAreaFor(TriageGui.Hwnd)
    if IsObject(work) {
        g.GetPos(, , &previewW, &previewH)
        previewX := triageX + triageW + 8
        if previewX + previewW > work["right"]
            previewX := Max(work["left"], triageX - previewW - 8)
        previewY := Max(work["top"], Min(triageY, work["bottom"] - previewH))
        g.Move(previewX, previewY)
    }
}

UA_TriageTextPreviewSupported(extension) {
    return InStr("|txt|md|csv|tsv|log|ini|json|xml|yaml|yml|ahk|ps1|py|js|ts|css|html|sql|", "|" StrLower(extension) "|") != 0
}

UA_TriageReadTextExcerpt(path, limit) {
    stream := FileOpen(path, "r", "UTF-8")
    try return stream.Read(limit)
    finally stream.Close()
}

UA_TriageWorkspace_UpdatePreview(path, force := false) {
    if !IsObject(UA_TriageWorkspace.PreviewGui) || (!force && UA_TriageWorkspace.PreviewPath = path)
        return
    UA_TriageWorkspace.PreviewPath := path
    c := UA_TriageWorkspace.PreviewControls
    c["Picture"].Visible := false
    try c["Picture"].Value := ""
    c["Text"].Visible := true, c["Text"].Value := ""
    c["Open"].Enabled := path != "" && !!FileExist(path) && !DirExist(path)
    if path = "" || !FileExist(path) {
        c["Title"].Value := "No matching item", c["Details"].Value := ""
        return
    }
    SplitPath(path, &name, , &ext)
    c["Title"].Value := name, c["Details"].Value := UA_TriageDetails(path)
    if DirExist(path) {
        c["Text"].Value := "Folder preview is not loaded. Use Open folder in Triage."
        return
    }
    ext := StrLower(ext)
    if UA_TriageTextPreviewSupported(ext) {
        try {
            preview := UA_TriageReadTextExcerpt(path, 16384)
            c["Text"].Value := preview
            if FileGetSize(path) > 16384
                c["Details"].Value .= " | Preview limited to first 16,384 characters"
        } catch as err
            c["Text"].Value := "Text preview unavailable: " err.Message
        return
    }
    if ext = "pdf" || UA_TriageCategory(path) = "Images" {
        bitmap := 0
        try {
            bitmap := UA_TriageWorkspace_Thumbnail(path)
            if bitmap {
                c["Picture"].Value := "HBITMAP:*" bitmap
                c["Text"].Visible := false, c["Picture"].Visible := true
                return
            }
        } catch as err {
            UA_Diag_Record("File Triage Mode", "Preview thumbnail", err)
        } finally {
            if bitmap
                DllCall("gdi32\DeleteObject", "Ptr", bitmap)
        }
        c["Text"].Value := "Windows did not supply a thumbnail. Open the full file in its registered viewer."
        return
    }
    c["Text"].Value := "No inline preview for this file type. Open the full file if needed."
}

UA_TriageWorkspace_Thumbnail(path) {
    iid := Buffer(16, 0), factory := 0, bitmap := 0
    if DllCall("ole32\CLSIDFromString", "WStr", "{BCC18B79-BA16-442F-80C4-8A59C30C463B}", "Ptr", iid, "Int") < 0
        return 0
    if DllCall("shell32\SHCreateItemFromParsingName", "WStr", path, "Ptr", 0, "Ptr", iid, "Ptr*", &factory, "Int") < 0 || !factory
        return 0
    try {
        ; IShellItemImageFactory: request a thumbnail, never an executable/icon fallback.
        ComCall(3, factory, "Int64", 440 | (270 << 32), "UInt", 8, "Ptr*", &bitmap)
        return bitmap
    } finally ObjRelease(factory)
}

UA_TriageWorkspace_OpenPreviewFile(*) {
    path := UA_TriageWorkspace.PreviewPath
    if path != "" && FileExist(path) && !DirExist(path) {
        ; Do not execute scripts/programs merely to preview them.
        SplitPath(path, , , &ext)
        if !InStr("|pdf|png|jpg|jpeg|gif|bmp|webp|tif|tiff|heic|txt|md|csv|docx|xlsx|pptx|rtf|odt|mp4|mp3|wav|", "|" StrLower(ext) "|")
            return UA_TriageStatus("Open this file from Explorer if you trust it.")
        try Run('"' path '"')
    }
}

UA_TriageWorkspace_ClosePreview() {
    UA_TriageWorkspace.Expanded := false
    if IsObject(UA_TriageWorkspace.PreviewGui) {
        g := UA_TriageWorkspace.PreviewGui
        UA_TriageWorkspace.PreviewGui := 0, UA_TriageWorkspace.PreviewControls := Map()
        g.Destroy()
    }
    UA_TriageWorkspace.PreviewPath := ""
}

UA_TriageWorkspace_CloseAux() {
    UA_TriageWorkspace_ClosePreview(), UA_TriageWorkspace_CloseDestinations(), UA_TriageWorkspace_CloseHistory()
}
