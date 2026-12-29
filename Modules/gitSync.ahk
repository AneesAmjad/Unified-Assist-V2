;=======================================================================
; GIT SYNC - optional, disabled by default, no startup network I/O.
; Status dialog, safe per-repo sync, and batch pumping.
; All Git/GitHub CLI work runs in Modules\GitSyncWorker.ps1 (hidden).
; Never force-pushes, hard-resets, auto-commits, auto-stashes or deletes branches.
;=======================================================================
global UA_GS_Config := A_MyDocuments "\UnifiedAssist\GitSync.ini"
global UA_GS_Dir := A_MyDocuments "\UnifiedAssist\GitSync"
global UA_GS_Gui := 0
global UA_GS_StatusJob := 0
global UA_GS_SyncJob := 0
global UA_GS_BranchJob := 0
global UA_GS_CommitJob := 0

UA_GS_CleanPath(path) {
    path := Trim(path)
    while StrLen(path) > 3 && (SubStr(path, -1) = "\" || SubStr(path, -1) = "/")
        path := SubStr(path, 1, -1)
    return path
}

UA_GS_PathKey(path) => StrLower(UA_GS_CleanPath(path))

UA_GS_FolderName(path) {
    SplitPath(UA_GS_CleanPath(path), &name)
    return name != "" ? name : UA_GS_CleanPath(path)
}

UA_GS_Notify(message) {
    ToolTip(message)
    SetTimer(() => ToolTip(), -5000)
    return true
}

UA_GS_TrayTip(message) {
    try TrayTip(message, "Git Sync", 1)
    catch
        UA_GS_Notify(message)
}

UA_GS_MapDelete(map, key) {
    if map.Has(key)
        map.Delete(key)
}

UA_GS_LoadFavorites() {
    global UA_GS_Config
    paths := [], seen := Map()
    try section := IniRead(UA_GS_Config, "Favorites")
    catch
        return paths
    if section = ""
        return paths
    numeric := [], other := []
    for line in StrSplit(section, "`n", "`r") {
        pos := InStr(line, "=")
        if !pos
            continue
        key := Trim(SubStr(line, 1, pos - 1))
        val := UA_GS_CleanPath(SubStr(line, pos + 1))
        if val = ""
            continue
        if RegExMatch(key, "^\d+$")
            numeric.Push({idx:Integer(key), path:val})
        else
            other.Push(val)
    }
    i := 2
    while i <= numeric.Length {
        cur := numeric[i]
        j := i - 1
        while j >= 1 && numeric[j].idx > cur.idx {
            numeric[j + 1] := numeric[j]
            j--
        }
        numeric[j + 1] := cur
        i++
    }
    for entry in numeric {
        k := UA_GS_PathKey(entry.path)
        if !seen.Has(k) {
            seen[k] := true
            paths.Push(entry.path)
        }
    }
    for val in other {
        k := UA_GS_PathKey(val)
        if !seen.Has(k) {
            seen[k] := true
            paths.Push(val)
        }
    }
    return paths
}

UA_GS_SaveFavorites(paths) {
    global UA_GS_Config
    SplitPath(UA_GS_Config, , &configDir)
    if !DirExist(configDir)
        DirCreate(configDir)
    try IniDelete(UA_GS_Config, "Favorites")
    for index, path in paths
        IniWrite(path, UA_GS_Config, "Favorites", String(index))
}

UA_GS_SaveFavoritesSafe(paths, ui := 0) {
    try {
        UA_GS_SaveFavorites(paths)
        return true
    } catch as err {
        UA_Diag_Record("Git Sync", "Save repositories", err)
        if IsObject(ui) && UA_GS_UiCurrent(ui)
            ui.statusLine.Text := "Could not save repositories: " err.Message
        return false
    }
}

UA_GS_LogDir() {
    global UA_GS_Dir
    dir := UA_GS_Dir "\Logs"
    if !DirExist(dir)
        DirCreate(dir)
    return dir
}

UA_GS_PruneLogs(maxFiles := 100, maxAgeDays := 30) {
    dir := UA_GS_LogDir()
    cutoff := DateAdd(A_Now, -maxAgeDays, "Days")
    files := []
    Loop Files, dir "\sync-*.log", "F" {
        if A_LoopFileTimeModified < cutoff {
            try FileDelete(A_LoopFileFullPath)
            continue
        }
        files.Push({name:A_LoopFileName, path:A_LoopFileFullPath, time:A_LoopFileTimeModified})
    }
    if files.Length <= maxFiles
        return
    i := 2
    while i <= files.Length {
        cur := files[i]
        j := i - 1
        while j >= 1 && (files[j].time < cur.time || (files[j].time = cur.time && files[j].name < cur.name)) {
            files[j + 1] := files[j]
            j--
        }
        files[j + 1] := cur
        i++
    }
    index := maxFiles + 1
    while index <= files.Length {
        try FileDelete(files[index].path)
        index++
    }
}

UA_GS_NewLogPath() {
    try UA_GS_PruneLogs()
    return UA_GS_LogDir() "\sync-" FormatTime(, "yyyyMMdd-HHmmss") "-" Random(1000, 9999) ".log"
}

UA_GS_AppendLog(logPath, text) {
    if logPath = ""
        return
    try FileAppend(text "`n", logPath, "UTF-8-RAW")
    catch as err
        UA_Diag_Record("Git Sync", "Write log", err)
}

UA_GS_SaveJson(path, value) {
    temp := path ".partial"
    if FileExist(temp)
        FileDelete(temp)
    FileAppend(Json.stringify(value), temp, "UTF-8-RAW")
    FileMove(temp, path, 1)
}

; Cross-module join index: GitHub owner/repo -> local working copy. Written after a status
; refresh so the Issue Browser can act on a repository without running git itself.
UA_GS_RepoIndexPath() {
    global UA_GS_Dir
    if !DirExist(UA_GS_Dir)
        DirCreate(UA_GS_Dir)
    return UA_GS_Dir "\repo-index.json"
}

UA_GS_ReadRepoIndex() {
    try return Json.parse(FileRead(UA_GS_RepoIndexPath(), "UTF-8"))
    return Map()
}

UA_GS_UpdateRepoIndex(repos) {
    index := UA_GS_ReadRepoIndex()
    if !(index is Map)
        index := Map()
    added := false
    for entry in repos {
        if !IsObject(entry) || !entry.Get("valid", false)
            continue
        slug := Trim(String(entry.Get("ownerRepo", "")))
        root := UA_GS_CleanPath(String(entry.Get("root", "")))
        if slug = "" || root = ""
            continue
        index[StrLower(slug)] := {ownerRepo: slug, path: root, branch: String(entry.Get("branch", "")),
            ahead: Integer(entry.Get("ahead", 0)), behind: Integer(entry.Get("behind", 0)),
            dirty: !!entry.Get("dirty", false), checked: A_NowUTC}
        added := true
    }
    if !added
        return
    try UA_GS_SaveJson(UA_GS_RepoIndexPath(), index)
    catch as err
        UA_Diag_Record("Git Sync", "Write repo index", err)
}

UA_GS_StartWorker(command, data, prefix) {
    id := prefix "-" FormatTime(, "yyyyMMdd-HHmmss") "-" A_TickCount "-" Random(1000, 9999)
    request := A_Temp "\UA-GS-" id ".request.json"
    response := StrReplace(request, ".request.json", ".result.json")
    data["command"] := command
    try {
        UA_GS_SaveJson(request, data)
        if FileExist(response)
            FileDelete(response)
        pid := 0
        Run(UA_PS_WorkerCommand("gitsync", request, response), , "Hide", &pid)
        return {pid:pid, request:request, response:response, error:""}
    } catch as err {
        try FileDelete(request)
        try FileDelete(response)
        return {pid:0, request:"", response:"", error:err.Message}
    }
}

UA_GS_CleanupWorker(job) {
    if job.request != ""
        try FileDelete(job.request)
    if job.response != ""
        try FileDelete(job.response)
    if job.HasOwnProp("progressPath") && job.progressPath != ""
        try FileDelete(job.progressPath)
}

UA_GS_WorkerResult(job) {
    try {
        if job.response != "" && FileExist(job.response) {
            text := FileRead(job.response, "UTF-8")
            if Trim(text) != "" {
                data := Json.parse(text)
                if data is Map
                    return data
            }
        }
    } catch as err {
        return Map("ok", false, "code", "invalid_result", "error", "Git Sync worker result could not be read: " err.Message)
    }
    return Map("ok", false, "code", "uncertain", "error", "Git Sync worker ended without a confirmed response. Check the repository and log.")
}

UA_GS_Busy() {
    global UA_GS_SyncJob, UA_GS_BranchJob, UA_GS_CommitJob
    return IsObject(UA_GS_SyncJob) || (IsObject(UA_GS_BranchJob) && UA_GS_BranchJob.kind = "switch") || IsObject(UA_GS_CommitJob)
}

UA_GS_EnsurePoll() {
    global UA_GS_StatusJob, UA_GS_SyncJob, UA_GS_BranchJob, UA_GS_CommitJob
    if IsObject(UA_GS_StatusJob) || IsObject(UA_GS_SyncJob) || IsObject(UA_GS_BranchJob) || IsObject(UA_GS_CommitJob)
        SetTimer(UA_GS_Poll, 150)
    else
        SetTimer(UA_GS_Poll, 0)
}

UA_GS_ReadBatchProgress(job) {
    if !job.batch || !job.HasOwnProp("progressPath") || job.progressPath = "" || !FileExist(job.progressPath)
        return
    if !UA_GS_UiCurrent(job.ui)
        return
    try text := FileRead(job.progressPath, "UTF-8")
    catch
        return
    if text = ""
        return
    lines := StrSplit(text, "`n", "`r")
    startLine := job.HasOwnProp("progressLines") ? job.progressLines + 1 : 1
    changed := false
    index := startLine
    while index <= lines.Length {
        line := Trim(lines[index])
        index++
        if line = ""
            continue
        job.progressLines := index - 1
        try entry := Json.parse(line)
        catch
            continue
        if !(entry is Map)
            continue
        ev := entry.Get("event", "")
        path := entry.Get("path", "")
        if path = ""
            continue
        key := UA_GS_PathKey(path)
        if ev = "start" {
            job.ui.notes[key] := (job.HasOwnProp("mode") && job.mode = "commit_push") ? "Committing..." : "Syncing..."
            pos := job.results.Length + entry.Get("index", 0) + 1
            if pos > job.total
                pos := job.total
            job.ui.statusLine.Text := job.originLabel ": " pos "/" job.total " - " UA_GS_ItemLabel(path)
            changed := true
        } else if ev = "done" {
            if entry.Get("ok", false)
                job.ui.notes[key] := "Synced"
            else if entry.Get("code", "") = "missing_upstream" || entry.Get("code", "") = "cancelled_upstream"
                job.ui.notes[key] := "Skipped"
            else
                job.ui.notes[key] := "Failed"
            changed := true
        }
    }
    if changed
        UA_GS_Render(job.ui)
}

UA_GS_Poll(*) {
    global UA_GS_StatusJob, UA_GS_SyncJob, UA_GS_BranchJob, UA_GS_CommitJob
    if IsObject(UA_GS_StatusJob) && UA_GS_StatusJob.pid && !ProcessExist(UA_GS_StatusJob.pid) {
        job := UA_GS_StatusJob
        UA_GS_StatusJob := 0
        result := UA_GS_WorkerResult(job)
        UA_GS_CleanupWorker(job)
        UA_GS_StatusDone(job, result)
    }
    if IsObject(UA_GS_SyncJob) && UA_GS_SyncJob.pid {
        if ProcessExist(UA_GS_SyncJob.pid) {
            if UA_GS_SyncJob.batch
                UA_GS_ReadBatchProgress(UA_GS_SyncJob)
        } else {
            job := UA_GS_SyncJob
            item := job.current
            job.pid := 0
            result := UA_GS_WorkerResult(job)
            UA_GS_CleanupWorker(job)
            if job.batch
                UA_GS_SyncBatchResult(job, result)
            else
                UA_GS_SyncResult(job, item, result)
        }
    }
    if IsObject(UA_GS_BranchJob) && UA_GS_BranchJob.pid && !ProcessExist(UA_GS_BranchJob.pid) {
        job := UA_GS_BranchJob
        UA_GS_BranchJob := 0
        result := UA_GS_WorkerResult(job)
        UA_GS_CleanupWorker(job)
        UA_GS_BranchDone(job, result)
    }
    if IsObject(UA_GS_CommitJob) && UA_GS_CommitJob.pid && !ProcessExist(UA_GS_CommitJob.pid) {
        job := UA_GS_CommitJob
        UA_GS_CommitJob := 0
        result := UA_GS_WorkerResult(job)
        UA_GS_CleanupWorker(job)
        UA_GS_CommitResult(job, result)
    }
    UA_GS_EnsurePoll()
}

;-----------------------------------------------------------------------
; Status dialog
;-----------------------------------------------------------------------

UA_GS_UiCurrent(ui) {
    global UA_GS_Gui
    return IsObject(ui) && ui.alive && IsObject(UA_GS_Gui) && UA_GS_Gui = ui
}

UA_GS_FindExplorerFolder(hwnd := 0, fallback := "", allowBackground := false) {
    if hwnd && WinExist("ahk_id " hwnd) {
        try {
            path := UA_GetActiveFolderPath(hwnd)
            if path != ""
                return path
        }
    }
    path := UA_GetActiveFolderPath(0)
    if path != ""
        return path
    if allowBackground {
        for cls in ["CabinetWClass", "ExploreWClass"] {
            try windows := WinGetList("ahk_class " cls)
            catch
                continue
            for window in windows {
                try path := UA_GetActiveFolderPath(window)
                catch
                    path := ""
                if path != ""
                    return path
            }
        }
    }
    return fallback
}

UA_GS_StatusText(entry) {
    if !IsObject(entry) || !entry.Get("valid", false)
        return "Not a Git repository"
    if entry.Get("detached", false)
        return "Detached HEAD - sync blocked"
    text := ""
    if entry.Get("dirty", false) {
        changes := entry.Get("dirtyCount", 0)
        text := "Dirty (" changes " change" (changes = 1 ? "" : "s") ") - sync blocked"
    }
    upstream := entry.Get("upstream", "")
    if upstream = ""
        return text != "" ? text "; No upstream" : "No upstream"
    ahead := entry.Get("ahead", 0), behind := entry.Get("behind", 0)
    branchState := "Up to date"
    if ahead > 0 && behind > 0
        branchState := "Diverged (ahead " ahead ", behind " behind ")"
    else if ahead > 0
        branchState := "Needs push (ahead " ahead ")"
    else if behind > 0
        branchState := "Needs pull (behind " behind ")"
    return text != "" ? text "; " branchState : branchState
}

UA_GS_SelectedKeys(ui) {
    keys := []
    if !UA_GS_UiCurrent(ui)
        return keys
    row := ui.lv.GetNext(0)
    while row {
        if row <= ui.rowKeys.Length
            keys.Push(ui.rowKeys[row])
        row := ui.lv.GetNext(row)
    }
    return keys
}

UA_GS_SelectedPaths(ui) {
    lookup := Map()
    for path in ui.favorites
        lookup[UA_GS_PathKey(path)] := path
    paths := []
    for key in UA_GS_SelectedKeys(ui) {
        if lookup.Has(key)
            paths.Push(lookup[key])
    }
    return paths
}

UA_GS_ListViewSubItem(lv) {
    pt := Buffer(8, 0)
    DllCall("GetCursorPos", "Ptr", pt)
    DllCall("ScreenToClient", "Ptr", lv.Hwnd, "Ptr", pt)
    hit := Buffer(24, 0)
    NumPut("Int", NumGet(pt, 0, "Int"), hit, 0)
    NumPut("Int", NumGet(pt, 4, "Int"), hit, 4)
    SendMessage(0x1039, 0, hit.Ptr, lv.Hwnd) ; LVM_SUBITEMHITTEST
    return {row:NumGet(hit, 12, "Int") + 1, col:NumGet(hit, 16, "Int") + 1}
}

UA_GS_RowPath(ui, row) {
    if !UA_GS_UiCurrent(ui) || row < 1 || row > ui.rowKeys.Length
        return ""
    key := ui.rowKeys[row]
    for path in ui.favorites {
        if UA_GS_PathKey(path) = key
            return path
    }
    return ""
}

UA_GS_UpdateButtons(ui) {
    if !UA_GS_UiCurrent(ui)
        return
    busy := UA_GS_Busy()
    selectedCount := UA_GS_SelectedKeys(ui).Length
    hasFavorites := ui.favorites.Length > 0
    hasSelection := selectedCount > 0
    ui.syncAll.Text := hasSelection ? "Sync selected" : "Sync all"
    ui.syncAll.Enabled := !busy && (hasFavorites || hasSelection)
}

UA_GS_SelectionChanged(ui) {
    if UA_GS_UiCurrent(ui)
        UA_GS_UpdateButtons(ui)
}

UA_GS_RowClick(ui, ctrl, info) {
    if !UA_GS_UiCurrent(ui)
        return
    hit := UA_GS_ListViewSubItem(ui.lv)
    if hit.row < 1 || hit.col < 1 || hit.col > 9
        return
    path := UA_GS_RowPath(ui, hit.row)
    if path = ""
        return
    if hit.col = 2
        UA_GS_RequestBranchPicker(ui, path)
    else if hit.col = 5
        UA_GS_StartSingle(path, ui, "fetch")
    else if hit.col = 6
        UA_GS_CommitSelected(ui, path)
    else if hit.col = 7
        UA_GS_StartSingle(path, ui, "pull")
    else if hit.col = 8
        UA_GS_StartSingle(path, ui, "push")
    else if hit.col = 9
        UA_GS_CommitPushSelected(ui, path)
}

UA_GS_RowDoubleClick(ui, ctrl, info) {
    if !UA_GS_UiCurrent(ui)
        return
    hit := UA_GS_ListViewSubItem(ui.lv)
    if hit.row < 1 || hit.col < 1 || hit.col = 2 || hit.col >= 5
        return
    path := UA_GS_RowPath(ui, hit.row)
    if path != "" && DirExist(path)
        Run('explorer.exe "' path '"')
}

UA_GS_RowContextMenu(ui, ctrl, item, isRightClick, x, y) {
    if !UA_GS_UiCurrent(ui) || item < 1
        return
    path := UA_GS_RowPath(ui, item)
    if path = ""
        return
    busy := UA_GS_Busy()
    rowMenu := Menu()
    rowMenu.Add(Chr(0x21BB) "  Fetch origin", (*) => UA_GS_StartSingle(path, ui, "fetch"))
    rowMenu.Add(Chr(0x2713) "  Commit...", (*) => UA_GS_CommitSelected(ui, path))
    rowMenu.Add(Chr(0x2713) "  Commit & Push...", (*) => UA_GS_CommitPushSelected(ui, path))
    rowMenu.Add(Chr(0x2193) "  Pull", (*) => UA_GS_StartSingle(path, ui, "pull"))
    rowMenu.Add(Chr(0x2191) "  Push", (*) => UA_GS_StartSingle(path, ui, "push"))
    rowMenu.Add("Sync", (*) => UA_GS_StartSingle(path, ui, "sync"))
    rowMenu.Add("Change branch...", (*) => UA_GS_RequestBranchPicker(ui, path))
    if busy {
        rowMenu.Disable(Chr(0x21BB) "  Fetch origin")
        rowMenu.Disable(Chr(0x2713) "  Commit...")
        rowMenu.Disable(Chr(0x2713) "  Commit & Push...")
        rowMenu.Disable(Chr(0x2193) "  Pull")
        rowMenu.Disable(Chr(0x2191) "  Push")
        rowMenu.Disable("Sync")
        rowMenu.Disable("Change branch...")
    }
    rowMenu.Add()
    rowMenu.Add("Open folder", (*) => DirExist(path) ? Run('explorer.exe "' path '"') : 0)
    rowMenu.Add("Copy path", (*) => (A_Clipboard := path))
    rowMenu.Add("Remove", (*) => UA_GS_RemovePath(ui, path))
    rowMenu.Show(x, y)
}

UA_GS_RemovePath(ui, targetPath) {
    if !UA_GS_UiCurrent(ui)
        return
    targetKey := UA_GS_PathKey(targetPath)
    kept := []
    for path in ui.favorites {
        if UA_GS_PathKey(path) != targetKey
            kept.Push(path)
    }
    if kept.Length = ui.favorites.Length
        return
    old := ui.favorites
    ui.favorites := kept
    if !UA_GS_SaveFavoritesSafe(kept, ui) {
        ui.favorites := old
        return
    }
    UA_GS_MapDelete(ui.notes, targetKey)
    UA_GS_MapDelete(ui.statuses, targetKey)
    UA_GS_MapDelete(ui.branchCache, targetKey)
    ui.statusLine.Text := "Removed " UA_GS_ItemLabel(targetPath) "."
    UA_GS_Render(ui)
}

UA_GS_Render(ui) {
    if !UA_GS_UiCurrent(ui) || ui.rendering
        return
    selected := Map()
    row := ui.lv.GetNext(0)
    while row {
        if row <= ui.rowKeys.Length
            selected[ui.rowKeys[row]] := true
        row := ui.lv.GetNext(row)
    }
    ui.rendering := true
    ui.lv.Opt("-Redraw")
    try {
        ui.lv.Delete()
        ui.rowKeys := []
        iconFetch := " " Chr(0x21BB)
        iconCommit := Chr(0x2713)
        iconPull := Chr(0x2193)
        iconPush := Chr(0x2191)
        iconCommitPush := Chr(0x2713) Chr(0x2191)
        for path in ui.favorites {
            key := UA_GS_PathKey(path)
            entry := ui.statuses.Get(key, 0)
            name := UA_GS_FolderName(path)
            branch := ""
            displayPath := path
            status := "Not checked"
            if IsObject(entry) {
                if entry.Get("valid", false) {
                    name := entry.Get("name", name)
                    displayPath := entry.Get("root", path)
                    branch := entry.Get("branch", "")
                    if branch = ""
                        branch := entry.Get("detached", false) ? "(detached)" : ""
                }
                status := UA_GS_StatusText(entry)
            }
            if ui.notes.Has(key)
                status := ui.notes[key]
            branchText := branch != "" ? branch " " Chr(0x25BE) : ""
            ui.lv.Add("", name, branchText, status, displayPath, iconFetch, iconCommit, iconPull, iconPush, iconCommitPush)
            ui.rowKeys.Push(key)
        }
        for index, key in ui.rowKeys {
            if selected.Has(key)
                ui.lv.Modify(index, "Select")
        }
    } finally {
        ui.lv.Opt("+Redraw")
        ui.rendering := false
    }
    UA_GS_UpdateButtons(ui)
}

UA_GS_StatusPaths(ui) {
    paths := [], seen := Map()
    for path in ui.favorites {
        key := UA_GS_PathKey(path)
        if !seen.Has(key) {
            seen[key] := true
            paths.Push(path)
        }
    }
    if ui.activeFolder != "" {
        key := UA_GS_PathKey(ui.activeFolder)
        if !seen.Has(key) {
            seen[key] := true
            paths.Push(ui.activeFolder)
        }
    }
    return paths
}

UA_GS_StatusRequest(ui, kind, paths, folder := "") {
    global UA_GS_StatusJob
    if !UA_GS_UiCurrent(ui)
        return
    req := {kind:kind, paths:paths, folder:folder}
    if IsObject(UA_GS_StatusJob) {
        if kind = "refresh" {
            if ui.refreshQueued
                return
            ui.refreshQueued := true
        }
        ui.statusQueue.Push(req)
        return
    }
    UA_GS_StartStatus(ui, req)
}

UA_GS_StartStatus(ui, req) {
    global UA_GS_StatusJob
    if !UA_GS_UiCurrent(ui)
        return
    if req.kind = "refresh"
        ui.refreshQueued := false
    worker := UA_GS_StartWorker("status", Map("paths", req.paths), "status")
    if !worker.pid {
        UA_GS_StatusDone({ui:ui, kind:req.kind, paths:req.paths, folder:req.folder},
            Map("ok", false, "code", "launch_failed", "error", worker.error))
        UA_GS_EnsurePoll()
        return
    }
    UA_GS_StatusJob := {pid:worker.pid, request:worker.request, response:worker.response,
        ui:ui, kind:req.kind, paths:req.paths, folder:req.folder}
    UA_GS_EnsurePoll()
}

UA_GS_StatusPump() {
    global UA_GS_StatusJob, UA_GS_Gui
    if IsObject(UA_GS_StatusJob)
        return
    if !IsObject(UA_GS_Gui) || !UA_GS_Gui.alive
        return
    ui := UA_GS_Gui
    if !ui.statusQueue.Length
        return
    req := ui.statusQueue.RemoveAt(1)
    if req.kind = "refresh"
        ui.refreshQueued := false
    UA_GS_StartStatus(ui, req)
}

UA_GS_StatusDone(job, result) {
    ui := job.ui
    if UA_GS_UiCurrent(ui) {
        if job.kind = "refresh" {
            if result.Get("ok", false)
                UA_GS_ApplyRefresh(ui, result, job.paths)
            else {
                ui.statusLine.Text := "Status refresh failed: " result.Get("error", "Git status failed.")
                UA_GS_Render(ui)
            }
        } else if job.kind = "add" {
            if result.Get("ok", false) {
                repos := result.Get("repos", [])
                entry := repos.Length ? repos[1] : 0
                if IsObject(entry) && entry.Get("valid", false)
                    UA_GS_AddFavorite(ui, entry["root"], entry)
                else {
                    err := IsObject(entry) ? entry.Get("error", "Not a Git repository.") : "Not a Git repository."
                    ui.statusLine.Text := "Could not add " job.folder ": " err
                    UA_GS_Render(ui)
                }
            } else {
                ui.statusLine.Text := "Could not check " job.folder ": " result.Get("error", "Git status failed.")
                UA_GS_Render(ui)
            }
        }
    }
    UA_GS_StatusPump()
}

UA_GS_ApplyRefresh(ui, result, paths) {
    repos := result.Get("repos", [])
    for index, entry in repos {
        if index > paths.Length
            break
        if IsObject(entry)
            ui.statuses[UA_GS_PathKey(paths[index])] := entry
    }
    UA_GS_UpdateRepoIndex(repos)
    newFavorites := [], seen := Map(), changed := false
    for path in ui.favorites {
        key := UA_GS_PathKey(path)
        entry := ui.statuses.Get(key, 0)
        root := path
        if IsObject(entry) && entry.Get("valid", false)
            root := UA_GS_CleanPath(entry.Get("root", path))
        if root = ""
            root := path
        rootKey := UA_GS_PathKey(root)
        if seen.Has(rootKey) {
            changed := true
            continue
        }
        seen[rootKey] := true
        if rootKey != key {
            if IsObject(entry)
                ui.statuses[rootKey] := entry
            changed := true
        } else if root != path
            changed := true
        newFavorites.Push(root)
    }
    if changed {
        ui.favorites := newFavorites
        UA_GS_SaveFavoritesSafe(newFavorites, ui)
    }
    UA_GS_Render(ui)
}

UA_GS_Refresh(ui, clearNotes := true) {
    if !UA_GS_UiCurrent(ui)
        return
    if clearNotes {
        ui.notes := Map()
        ui.branchCache := Map()
        ui.pendingBranchPickerKey := ""
        ui.pendingBranchPickerPath := ""
    }
    folder := UA_GS_FindExplorerFolder(0, ui.activeFolder, false)
    if folder != ""
        ui.activeFolder := folder
    paths := UA_GS_StatusPaths(ui)
    if !paths.Length {
        ui.statuses := Map()
        ui.statusLine.Text := "No saved repositories. Use Add folder..."
        UA_GS_Render(ui)
        return
    }
    UA_GS_StatusRequest(ui, "refresh", paths, "")
}

UA_GS_AddFavorite(ui, root, entry := 0) {
    if !UA_GS_UiCurrent(ui)
        return false
    root := UA_GS_CleanPath(root)
    if root = ""
        return false
    key := UA_GS_PathKey(root)
    for path in ui.favorites {
        if UA_GS_PathKey(path) = key {
            if IsObject(entry)
                ui.statuses[key] := entry
            ui.statusLine.Text := "Already added: " root
            UA_GS_Render(ui)
            return false
        }
    }
    ui.favorites.Push(root)
    if IsObject(entry)
        ui.statuses[key] := entry
    if !UA_GS_SaveFavoritesSafe(ui.favorites, ui) {
        ui.favorites.Pop()
        return false
    }
    ui.statusLine.Text := "Added repository: " root
    UA_GS_Render(ui)
    if !IsObject(entry)
        UA_GS_Refresh(ui, false)
    return true
}

UA_GS_AddPath(ui, folder) {
    if !UA_GS_UiCurrent(ui)
        return
    folder := UA_GS_CleanPath(folder)
    if folder = "" || !DirExist(folder) {
        ui.statusLine.Text := "Folder not found: " folder
        UA_GS_Render(ui)
        return
    }
    key := UA_GS_PathKey(folder)
    entry := ui.statuses.Get(key, 0)
    if IsObject(entry) && entry.Get("valid", false) {
        UA_GS_AddFavorite(ui, entry["root"], entry)
        return
    }
    ui.statusLine.Text := "Checking repository: " folder
    UA_GS_StatusRequest(ui, "add", [folder], folder)
}

UA_GS_PickFolder(ui) {
    if !UA_GS_UiCurrent(ui)
        return
    start := ui.activeFolder
    if start = "" || !DirExist(start)
        start := A_MyDocuments
    folder := FileSelect("D", start, "Add a Git repository folder")
    if folder != ""
        UA_GS_AddPath(ui, folder)
}

UA_GS_RemoveSelected(ui) {
    if !UA_GS_UiCurrent(ui)
        return
    keys := UA_GS_SelectedKeys(ui)
    if !keys.Length {
        ui.statusLine.Text := "Select one or more saved repositories to remove."
        UA_GS_Render(ui)
        return
    }
    remove := Map()
    for key in keys
        remove[key] := true
    kept := []
    for path in ui.favorites {
        if !remove.Has(UA_GS_PathKey(path))
            kept.Push(path)
    }
    if kept.Length = ui.favorites.Length
        return
    old := ui.favorites
    ui.favorites := kept
    if !UA_GS_SaveFavoritesSafe(kept, ui) {
        ui.favorites := old
        return
    }
    for key in keys {
        UA_GS_MapDelete(ui.notes, key)
        UA_GS_MapDelete(ui.statuses, key)
    }
    removed := old.Length - kept.Length
    ui.statusLine.Text := "Removed " removed " saved repositor" (removed = 1 ? "y." : "ies.")
    UA_GS_Render(ui)
}

UA_GS_Show(*) {
    global UA_GS_Gui
    if !UA_ModuleEnabled("Git Sync", false)
        return UA_GS_Notify("Enable Git Sync from Tray > Modules.")
    if IsObject(UA_GS_Gui) {
        ui := UA_GS_Gui
        folder := UA_GS_FindExplorerFolder(0, "", true)
        if folder != ""
            ui.activeFolder := folder
        ui.gui.Show()
        try WinActivate("ahk_id " ui.gui.Hwnd)
        UA_GS_Refresh(ui, false)
        return true
    }
    activeFolder := UA_GS_FindExplorerFolder(0, "", true)
    g := Gui("+Resize +MinSize820x360", "Git Sync - Status")
    Theme.ApplyWindow(g)
    g.MarginX := 14, g.MarginY := 12
    ui := {
        gui:g, alive:true, favorites:UA_GS_LoadFavorites(), statuses:Map(), notes:Map(),
        rowKeys:[], statusQueue:[], refreshQueued:false, activeFolder:activeFolder,
        rendering:false,
        branchCache:Map(), pendingBranchPickerKey:"", pendingBranchPickerPath:"",
        branchPicker:0, commitDialog:0
    }
    UA_GS_Gui := ui
    ui.intro := g.Add("Text", "xm w920 h22", "Row icons: " Chr(0x21BB) " Fetch, " Chr(0x2713) " Commit, " Chr(0x2193) " Pull, " Chr(0x2191) " Push, " Chr(0x2713) Chr(0x2191) " Commit & Push. Click a branch to switch; right-click for more.")
    ui.lv := g.Add("ListView", "xm y+8 w920 r13 Multi", ["Repository", "Branch", "Status", "Path", " " Chr(0x21BB), Chr(0x2713), Chr(0x2193), Chr(0x2191), Chr(0x2713) Chr(0x2191)])
    ui.lv.ModifyCol(1, 160)
    ui.lv.ModifyCol(2, 120)
    ui.lv.ModifyCol(3, 250)
    ui.lv.ModifyCol(4, 240)
    ui.lv.ModifyCol(5, 28)
    ui.lv.ModifyCol(6, "28 Center")
    ui.lv.ModifyCol(7, "28 Center")
    ui.lv.ModifyCol(8, "28 Center")
    ui.lv.ModifyCol(9, "36 Center")
    ui.addFolder := g.Add("Button", "xm y+10 w110", "Add folder...")
    ui.remove := g.Add("Button", "x+7 yp w130", "Remove selected")
    ui.refresh := g.Add("Button", "x+7 yp w85", "Refresh")
    ui.logs := g.Add("Button", "x+7 yp w95", "Open logs")
    ui.syncAll := g.Add("Button", "x+7 yp w125", "Sync all")
    ui.statusLine := g.Add("Text", "xm y+10 w920 h36", "")
    ui.lv.OnEvent("ItemSelect", (*) => UA_GS_SelectionChanged(ui))
    ui.lv.OnEvent("Click", (ctrl, info) => UA_GS_RowClick(ui, ctrl, info))
    ui.lv.OnEvent("DoubleClick", (ctrl, info) => UA_GS_RowDoubleClick(ui, ctrl, info))
    ui.lv.OnEvent("ContextMenu", (ctrl, item, isRight, x, y) => UA_GS_RowContextMenu(ui, ctrl, item, isRight, x, y))
    ui.addFolder.OnEvent("Click", (*) => UA_GS_PickFolder(ui))
    ui.remove.OnEvent("Click", (*) => UA_GS_RemoveSelected(ui))
    ui.refresh.OnEvent("Click", (*) => UA_GS_Refresh(ui, true))
    ui.logs.OnEvent("Click", UA_GS_OpenLogs)
    ui.syncAll.OnEvent("Click", (*) => UA_GS_SyncAction(ui))
    g.OnEvent("Size", (guiObj, minMax, w, h) => UA_GS_Resize(ui, minMax, w, h))
    g.OnEvent("Close", UA_GS_Close.Bind(ui))
    g.OnEvent("Escape", UA_GS_Close.Bind(ui))
    g.Show("AutoSize")
    Theme.ApplyControls(g)
    UA_GS_Render(ui)
    UA_GS_Refresh(ui, false)
    return true
}

UA_GS_Resize(ui, minMax, width, height) {
    if !UA_GS_UiCurrent(ui) || minMax = -1
        return
    mX := 14
    topY := 12
    contentW := Max(width - (mX * 2), 400)
    introH := 22
    buttonH := 28
    statusH := 36
    lvY := topY + introH + 8
    bottomStack := 10 + buttonH + 10 + statusH + 12
    lvH := Max(height - lvY - bottomStack, 110)

    ui.intro.Move(mX, topY, contentW, introH)
    ui.lv.Move(mX, lvY, contentW, lvH)

    btnY := lvY + lvH + 10
    ui.addFolder.Move(mX, btnY)
    ui.remove.Move(mX + 117, btnY)
    ui.refresh.Move(mX + 254, btnY)
    ui.logs.Move(mX + 346, btnY)
    ui.syncAll.Move(mX + 448, btnY)
    ui.statusLine.Move(mX, btnY + buttonH + 10, contentW, statusH)

    fixedW := 160 + 120 + 28 + 28 + 28 + 28 + 36 + 24
    remW := Max(contentW - fixedW, 200)
    statusColW := Round(remW * 0.62)
    pathColW := Max(remW - statusColW, 90)
    ui.lv.ModifyCol(3, statusColW)
    ui.lv.ModifyCol(4, pathColW)
}

UA_GS_Close(ui, *) {
    global UA_GS_Gui
    if !IsObject(ui)
        return
    ui.alive := false
    if IsObject(UA_GS_Gui) && UA_GS_Gui = ui
        UA_GS_Gui := 0
    if IsObject(ui.branchPicker) {
        try ui.branchPicker.Destroy()
        ui.branchPicker := 0
    }
    if IsObject(ui.commitDialog) {
        try ui.commitDialog.Destroy()
        ui.commitDialog := 0
    }
    try ui.gui.Destroy()
}

UA_GS_Disable(*) {
    global UA_GS_Gui, UA_GS_SyncJob, UA_GS_CommitJob
    if IsObject(UA_GS_SyncJob)
        UA_GS_SyncJob.cancelled := true
    if IsObject(UA_GS_CommitJob)
        UA_GS_CommitJob.cancelled := true
    if IsObject(UA_GS_Gui) {
        ui := UA_GS_Gui
        UA_GS_Gui := 0
        ui.alive := false
        if IsObject(ui.branchPicker) {
            try ui.branchPicker.Destroy()
            ui.branchPicker := 0
        }
        if IsObject(ui.commitDialog) {
            try ui.commitDialog.Destroy()
            ui.commitDialog := 0
        }
        try ui.gui.Destroy()
    }
}

UA_GS_OpenLogs(*) {
    try dir := UA_GS_LogDir()
    catch as err {
        MsgBox("Could not open Git Sync logs: " err.Message, "Git Sync", 48)
        return
    }
    Run('explorer.exe "' dir '"')
}

UA_GS_RequestBranchPicker(ui, path) {
    global UA_GS_BranchJob
    if !UA_GS_UiCurrent(ui)
        return
    if UA_GS_Busy() {
        ui.statusLine.Text := "Git Sync is busy. Wait for it to finish."
        return
    }
    path := UA_GS_CleanPath(path)
    if path = "" || !DirExist(path) {
        ui.statusLine.Text := "Folder not found: " path
        return
    }
    key := UA_GS_PathKey(path)
    entry := ui.statuses.Get(key, 0)
    if !IsObject(entry) {
        ui.statusLine.Text := "Status is not available yet for " UA_GS_ItemLabel(path) ". Wait for refresh or click Refresh."
        return
    }
    if !entry.Get("valid", false) {
        ui.statusLine.Text := UA_GS_ItemLabel(path) " is not a Git repository."
        return
    }
    if ui.branchCache.Has(key) {
        cached := ui.branchCache[key]
        branches := cached.branches
        if IsObject(branches) && branches.Length {
            UA_GS_ShowBranchPicker(ui, path, branches, cached.current, entry.Get("name", ""))
            return
        }
    }
    ui.pendingBranchPickerKey := key
    ui.pendingBranchPickerPath := path
    if IsObject(UA_GS_BranchJob)
        return
    UA_GS_StartBranchJob(ui, "list", path)
}

UA_GS_ResolvePendingBranchPicker(ui, completedKey := "") {
    global UA_GS_BranchJob
    if !UA_GS_UiCurrent(ui) || ui.pendingBranchPickerKey = ""
        return
    key := ui.pendingBranchPickerKey
    path := ui.pendingBranchPickerPath
    if ui.branchCache.Has(key) {
        cached := ui.branchCache[key]
        branches := cached.branches
        if IsObject(branches) && branches.Length {
            ui.pendingBranchPickerKey := ""
            ui.pendingBranchPickerPath := ""
            entry := ui.statuses.Get(key, 0)
            name := IsObject(entry) ? entry.Get("name", "") : ""
            UA_GS_ShowBranchPicker(ui, path, branches, cached.current, name)
            return
        }
    }
    if IsObject(UA_GS_BranchJob)
        return
    if completedKey = key {
        ui.pendingBranchPickerKey := ""
        ui.pendingBranchPickerPath := ""
        return
    }
    if !UA_GS_Busy() && DirExist(path) {
        UA_GS_StartBranchJob(ui, "list", path)
        return
    }
    ui.pendingBranchPickerKey := ""
    ui.pendingBranchPickerPath := ""
}

UA_GS_SwitchBranch(ui, path, branch) {
    if !UA_GS_UiCurrent(ui)
        return
    if UA_GS_Busy() {
        ui.statusLine.Text := "Git Sync is busy. Wait for it to finish."
        return
    }
    if branch = "" {
        ui.statusLine.Text := "No branch selected."
        return
    }
    UA_GS_StartBranchJob(ui, "switch", path, branch)
}

UA_GS_StartBranchJob(ui, kind, path, branch := "") {
    global UA_GS_BranchJob
    if UA_GS_Busy() || IsObject(UA_GS_BranchJob)
        return
    data := Map("path", path)
    logPath := ""
    if kind = "switch" {
        data["branch"] := branch
        try logPath := UA_GS_NewLogPath()
        catch as err {
            UA_Diag_Record("Git Sync", "Create branch log", err)
            ui.statusLine.Text := "Could not create branch switch log: " err.Message
            return
        }
        data["logPath"] := logPath
        UA_GS_AppendLog(logPath, "Git Sync branch switch started " FormatTime(, "yyyy-MM-dd HH:mm:ss") " - " path " -> " branch)
    }
    command := kind = "list" ? "branches" : "switch"
    worker := UA_GS_StartWorker(command, data, "branch")
    job := {ui:ui, kind:kind, path:path, branch:branch, logPath:logPath,
        pid:worker.pid, request:worker.request, response:worker.response}
    if !worker.pid {
        UA_GS_BranchDone(job, Map("ok", false, "code", "launch_failed", "error", worker.error))
        UA_GS_EnsurePoll()
        return
    }
    UA_GS_BranchJob := job
    if kind = "list"
        ui.statusLine.Text := "Loading branches for " UA_GS_ItemLabel(path) "..."
    else
        ui.statusLine.Text := "Switching " UA_GS_ItemLabel(path) " to branch " branch "..."
    UA_GS_UpdateButtons(ui)
    UA_GS_EnsurePoll()
}

UA_GS_ShowBranchPicker(ui, path, branches, current, repoName) {
    if !UA_GS_UiCurrent(ui)
        return
    if IsObject(ui.branchPicker) {
        try ui.branchPicker.Destroy()
        ui.branchPicker := 0
    }
    chooser := Gui(, "Git Sync - Change Branch")
    ui.branchPicker := chooser
    Theme.ApplyWindow(chooser)
    chooser.MarginX := 14, chooser.MarginY := 12
    name := repoName != "" ? repoName : UA_GS_ItemLabel(path)
    chooser.Add("Text", "xm w360", "Repository: " name)
    chooser.Add("Text", "xm y+4 w360", "Current branch: " (current != "" ? current : "(detached HEAD)"))
    selectedIndex := 1
    for index, branch in branches {
        if branch = current {
            selectedIndex := index
            break
        }
    }
    ddl := chooser.Add("DropDownList", "xm y+10 w360 Choose" selectedIndex, branches)
    ok := chooser.Add("Button", "xm y+10 w140 Default", "Switch branch")
    cancel := chooser.Add("Button", "x+8 yp w100", "Cancel")
    ok.OnEvent("Click", (*) => UA_GS_ConfirmBranch(ui, path, chooser, ddl.Text))
    cancel.OnEvent("Click", (*) => UA_GS_CloseBranchPicker(ui, chooser))
    chooser.OnEvent("Close", (*) => UA_GS_CloseBranchPicker(ui, chooser))
    chooser.OnEvent("Escape", (*) => UA_GS_CloseBranchPicker(ui, chooser))
    chooser.Show()
    Theme.ApplyControls(chooser)
    try WinActivate("ahk_id " chooser.Hwnd)
}

UA_GS_CloseBranchPicker(ui, chooser) {
    if IsObject(ui) && IsObject(ui.branchPicker) && ui.branchPicker = chooser
        ui.branchPicker := 0
    try chooser.Destroy()
}

UA_GS_ConfirmBranch(ui, path, chooser, branch) {
    UA_GS_CloseBranchPicker(ui, chooser)
    if !UA_GS_UiCurrent(ui)
        return
    if branch = ""
        return
    UA_GS_SwitchBranch(ui, path, branch)
}

UA_GS_BranchDone(job, result) {
    ui := job.ui
    if job.logPath != "" {
        ok := result.Get("ok", false)
        line := ok ? "Result: ok code=" : "Failure: code="
        line .= result.Get("code", "") " " result.Get("error", "")
        UA_GS_AppendLog(job.logPath, Trim(line))
    }
    if !UA_GS_UiCurrent(ui)
        return
    key := UA_GS_PathKey(job.path)
    if job.kind = "list" {
        if !result.Get("ok", false) {
            ui.statusLine.Text := "Could not load branches: " result.Get("error", result.Get("code", "unknown error"))
            UA_GS_UpdateButtons(ui)
            UA_GS_ResolvePendingBranchPicker(ui, key)
            return
        }
        branches := result.Get("branches", [])
        if IsObject(branches) && branches.Length {
            ui.branchCache[key] := {branches:branches, current:result.Get("current", "")}
            ui.statusLine.Text := "Loaded branches for " UA_GS_ItemLabel(job.path) "."
        } else {
            ui.statusLine.Text := "No local branches found for " UA_GS_ItemLabel(job.path) "."
        }
        UA_GS_UpdateButtons(ui)
        UA_GS_ResolvePendingBranchPicker(ui, key)
        return
    }
    if result.Get("ok", false) {
        branch := result.Get("branch", job.branch)
        if ui.branchCache.Has(key)
            ui.branchCache[key].current := branch
        if result.Get("code", "") = "branch_unchanged" {
            ui.statusLine.Text := "Already on branch " branch " for " UA_GS_ItemLabel(job.path) "."
        } else {
            UA_GS_Refresh(ui, false)
            if UA_GS_UiCurrent(ui)
                ui.statusLine.Text := "Switched " UA_GS_ItemLabel(job.path) " to branch " branch ". Refreshing status..."
        }
    } else {
        ui.statusLine.Text := "Could not switch branch: " result.Get("error", result.Get("code", "switch failed"))
    }
    UA_GS_UpdateButtons(ui)
}

;-----------------------------------------------------------------------
; Commit orchestration (manual, current branch only)
;-----------------------------------------------------------------------

UA_GS_CommitSelected(ui, path := "") {
    UA_GS_OpenCommitDialog(ui, path, false)
}

UA_GS_CommitPushSelected(ui, path := "") {
    UA_GS_OpenCommitDialog(ui, path, true)
}

UA_GS_OpenCommitDialog(ui, path, pushAfter) {
    if !UA_GS_UiCurrent(ui)
        return
    if UA_GS_Busy() {
        ui.statusLine.Text := "Git Sync is busy. Wait for it to finish."
        return
    }
    if path != "" {
        paths := [path]
    } else {
        paths := UA_GS_SelectedPaths(ui)
        if !paths.Length {
            ui.statusLine.Text := pushAfter ? "Select one or more saved repositories to commit and push." : "Select one or more saved repositories to commit."
            UA_GS_UpdateButtons(ui)
            return
        }
    }
    valid := []
    for candidate in paths {
        if DirExist(candidate)
            valid.Push(candidate)
    }
    if !valid.Length {
        ui.statusLine.Text := path != "" ? "Repository folder not found: " path : "No selected repository folders were found."
        return
    }
    UA_GS_ShowCommitDialog(ui, valid, pushAfter)
}

UA_GS_ShortFileName(relPath) {
    relPath := Trim(StrReplace(relPath, "/", "\"), ' "')
    if InStr(relPath, " -> ")
        relPath := SubStr(relPath, InStr(relPath, " -> ") + 4)
    SplitPath(relPath, &name)
    return name != "" ? name : relPath
}

UA_GS_SuggestCommitMessage(paths, ui) {
    if paths.Length > 1
        return "Update changes across " paths.Length " repositories (" FormatTime(, "yyyy-MM-dd HH:mm") ")"
    repoPath := paths[1]
    key := UA_GS_PathKey(repoPath)
    entry := IsObject(ui) ? ui.statuses.Get(key, 0) : 0
    branch := IsObject(entry) ? entry.Get("branch", "") : ""
    tmp := A_Temp "\UA-gs-suggest-" A_TickCount "-" Random(1000, 9999) ".txt"
    output := ""
    try {
        RunWait(A_ComSpec ' /d /c git -C "' repoPath '" status --porcelain=v1 > "' tmp '" 2>NUL', , "Hide")
        if FileExist(tmp)
            output := FileRead(tmp, "UTF-8")
    } catch {
        output := ""
    } finally {
        try if FileExist(tmp)
            FileDelete(tmp)
    }
    added := [], modified := [], deleted := [], renamed := [], dirs := Map()
    for rawLine in StrSplit(output, "`n", "`r") {
        if StrLen(rawLine) < 4
            continue
        code := SubStr(rawLine, 1, 2)
        rel := Trim(SubStr(rawLine, 4), ' "')
        if rel = ""
            continue
        ; Track top-level folder for compact summaries of larger changesets.
        slashPos := InStr(rel, "/")
        if slashPos
            topDir := SubStr(rel, 1, slashPos - 1)
        else
            topDir := ""
        if topDir != ""
            dirs[topDir] := dirs.Get(topDir, 0) + 1
        if code = "??" || InStr(code, "A")
            added.Push(rel)
        else if InStr(code, "R")
            renamed.Push(rel)
        else if InStr(code, "D")
            deleted.Push(rel)
        else
            modified.Push(rel)
    }
    total := added.Length + modified.Length + deleted.Length + renamed.Length
    if total = 0
        return branch != "" ? "Update " branch : "Update repository"
    if total = 1 {
        if added.Length
            return "Add " UA_GS_ShortFileName(added[1])
        if deleted.Length
            return "Delete " UA_GS_ShortFileName(deleted[1])
        if renamed.Length {
            parts := StrSplit(renamed[1], " -> ")
            if parts.Length = 2
                return "Rename " UA_GS_ShortFileName(parts[1]) " to " UA_GS_ShortFileName(parts[2])
            return "Rename " UA_GS_ShortFileName(renamed[1])
        }
        return "Update " UA_GS_ShortFileName(modified[1])
    }
    if total <= 3 {
        all := []
        for f in modified
            all.Push(UA_GS_ShortFileName(f))
        for f in added
            all.Push(UA_GS_ShortFileName(f))
        for f in deleted
            all.Push(UA_GS_ShortFileName(f))
        for f in renamed
            all.Push(UA_GS_ShortFileName(f))
        verb := "Update"
        if added.Length = total
            verb := "Add"
        else if deleted.Length = total
            verb := "Delete"
        else if renamed.Length = total
            verb := "Rename"
        joined := ""
        for i, name in all
            joined .= (i = 1 ? "" : ", ") name
        return verb " " joined
    }
    ; 4+ files: summarize by action counts and optional dominant folder.
    parts := []
    if added.Length
        parts.Push("add " added.Length)
    if modified.Length
        parts.Push("update " modified.Length)
    if deleted.Length
        parts.Push("delete " deleted.Length)
    if renamed.Length
        parts.Push("rename " renamed.Length)
    summary := ""
    for i, part in parts
        summary .= (i = 1 ? "" : ", ") part
    summary := StrUpper(SubStr(summary, 1, 1)) SubStr(summary, 2) " files"
    if dirs.Count = 1 {
        for dirName in dirs {
            summary .= " in " dirName
            break
        }
    }
    return summary
}

UA_GS_ShowCommitDialog(ui, paths, pushAfter := false) {
    if !UA_GS_UiCurrent(ui)
        return
    if IsObject(ui.commitDialog) {
        try ui.commitDialog.Destroy()
        ui.commitDialog := 0
    }
    actionLabel := pushAfter ? "Commit & Push" : "Commit"
    dlg := Gui(, "Git Sync - " actionLabel)
    ui.commitDialog := dlg
    Theme.ApplyWindow(dlg)
    dlg.MarginX := 14, dlg.MarginY := 12
    if paths.Length = 1 {
        entry := ui.statuses.Get(UA_GS_PathKey(paths[1]), 0)
        branch := IsObject(entry) ? entry.Get("branch", "") : ""
        header := "Repository: " UA_GS_ItemLabel(paths[1]) (branch != "" ? " (" branch ")" : "")
    } else
        header := "Repositories (" paths.Length "): " UA_GS_ItemLabel(paths[1]) ", " UA_GS_ItemLabel(paths[2]) (paths.Length > 2 ? ", ..." : "")
    dlg.Add("Text", "xm w420", header)
    if pushAfter
        dlg.Add("Text", "xm y+4 w420", "Stages all changes including untracked files, commits locally, then pushes the current branch without force.")
    else
        dlg.Add("Text", "xm y+4 w420", "Stages all changes including untracked files, then commits locally. Nothing is pushed.")
    suggested := UA_GS_SuggestCommitMessage(paths, ui)
    msgEdit := dlg.Add("Edit", "xm y+10 w420 r4 Multi WantReturn", suggested)
    ok := dlg.Add("Button", "xm y+10 w140 Default", actionLabel)
    cancel := dlg.Add("Button", "x+8 yp w100", "Cancel")
    ok.OnEvent("Click", (*) => UA_GS_ConfirmCommit(ui, dlg, msgEdit, paths, pushAfter))
    cancel.OnEvent("Click", (*) => UA_GS_CloseCommitDialog(ui, dlg))
    dlg.OnEvent("Close", (*) => UA_GS_CloseCommitDialog(ui, dlg))
    dlg.OnEvent("Escape", (*) => UA_GS_CloseCommitDialog(ui, dlg))
    dlg.Show()
    Theme.ApplyControls(dlg)
    try WinActivate("ahk_id " dlg.Hwnd)
    try {
        msgEdit.Focus()
        SendMessage(0x00B1, 0, -1, msgEdit.Hwnd) ; EM_SETSEL: select all so typing replaces immediately
    }
}

UA_GS_CloseCommitDialog(ui, dlg) {
    if IsObject(ui) && IsObject(ui.commitDialog) && ui.commitDialog = dlg
        ui.commitDialog := 0
    try dlg.Destroy()
}

UA_GS_ConfirmCommit(ui, dlg, msgEdit, paths, pushAfter := false) {
    message := Trim(msgEdit.Text, " `t`r`n")
    if message = "" {
        MsgBox("Enter a commit message.", "Git Sync - " (pushAfter ? "Commit & Push" : "Commit"), 48)
        return
    }
    UA_GS_CloseCommitDialog(ui, dlg)
    if pushAfter
        UA_GS_StartCommitPush(ui, paths, message)
    else
        UA_GS_StartCommit(ui, paths, message)
}

UA_GS_StartCommit(ui, paths, message) {
    global UA_GS_CommitJob
    if !UA_ModuleEnabled("Git Sync", false)
        return UA_GS_Notify("Enable Git Sync from Tray > Modules.")
    if UA_GS_Busy() {
        notice := "Git Sync is already running. Wait for it to finish."
        if IsObject(ui) && UA_GS_UiCurrent(ui)
            ui.statusLine.Text := notice
        else
            UA_GS_Notify(notice)
        return false
    }
    message := Trim(message, " `t`r`n")
    if message = "" {
        if IsObject(ui) && UA_GS_UiCurrent(ui)
            ui.statusLine.Text := "Enter a commit message."
        else
            UA_GS_Notify("Enter a commit message.")
        return false
    }
    items := [], seen := Map()
    for path in paths {
        path := UA_GS_CleanPath(path)
        if path = "" || !DirExist(path)
            continue
        key := UA_GS_PathKey(path)
        if seen.Has(key)
            continue
        seen[key] := true
        items.Push(Map("path", path))
    }
    if !items.Length {
        if IsObject(ui) && UA_GS_UiCurrent(ui)
            ui.statusLine.Text := "No selected repository folders were found."
        else
            UA_GS_Notify("No selected repository folders were found.")
        return false
    }
    try logPath := UA_GS_NewLogPath()
    catch as err {
        UA_Diag_Record("Git Sync", "Create commit log", err)
        notice := "Could not create Git Sync log: " err.Message
        if IsObject(ui) && UA_GS_UiCurrent(ui)
            ui.statusLine.Text := notice
        else
            UA_GS_Notify(notice)
        return false
    }
    UA_GS_AppendLog(logPath, "Git Sync commit started " FormatTime(, "yyyy-MM-dd HH:mm:ss") " - " items.Length " repositor" (items.Length = 1 ? "y" : "ies"))
    UA_GS_AppendLog(logPath, "Message: " StrReplace(StrReplace(message, "`r", " "), "`n", " "))
    job := {
        ui:ui, logPath:logPath, queue:items, current:0, pid:0, request:"", response:"",
        results:[], total:items.Length, successes:0, skipped:0, failures:0,
        message:message, cancelled:false, originLabel:"Commit selected"
    }
    UA_GS_CommitJob := job
    if UA_GS_UiCurrent(ui) {
        for item in items
            ui.notes[UA_GS_PathKey(item["path"])] := "Queued"
        ui.statusLine.Text := "Committing " items.Length " repositor" (items.Length = 1 ? "y" : "ies") "..."
        UA_GS_UpdateButtons(ui)
        UA_GS_Render(ui)
    }
    UA_GS_CommitNext(job)
    return true
}

UA_GS_StartCommitPush(ui, paths, message) {
    global UA_GS_SyncJob
    if !UA_ModuleEnabled("Git Sync", false)
        return UA_GS_Notify("Enable Git Sync from Tray > Modules.")
    if UA_GS_Busy() {
        notice := "Git Sync is already running. Wait for it to finish."
        if IsObject(ui) && UA_GS_UiCurrent(ui)
            ui.statusLine.Text := notice
        else
            UA_GS_Notify(notice)
        return false
    }
    message := Trim(message, " `t`r`n")
    if message = "" {
        if IsObject(ui) && UA_GS_UiCurrent(ui)
            ui.statusLine.Text := "Enter a commit message."
        else
            UA_GS_Notify("Enter a commit message.")
        return false
    }
    items := [], seen := Map()
    for path in paths {
        path := UA_GS_CleanPath(path)
        if path = "" || !DirExist(path)
            continue
        key := UA_GS_PathKey(path)
        if seen.Has(key)
            continue
        seen[key] := true
        items.Push(Map("path", path, "mode", "commit_push", "message", message))
    }
    if !items.Length {
        if IsObject(ui) && UA_GS_UiCurrent(ui)
            ui.statusLine.Text := "No selected repository folders were found."
        else
            UA_GS_Notify("No selected repository folders were found.")
        return false
    }
    try logPath := UA_GS_NewLogPath()
    catch as err {
        UA_Diag_Record("Git Sync", "Create commit push log", err)
        notice := "Could not create Git Sync log: " err.Message
        if IsObject(ui) && UA_GS_UiCurrent(ui)
            ui.statusLine.Text := notice
        else
            UA_GS_Notify(notice)
        return false
    }
    UA_GS_AppendLog(logPath, "Git Sync commit & push started " FormatTime(, "yyyy-MM-dd HH:mm:ss") " - " items.Length " repositor" (items.Length = 1 ? "y" : "ies"))
    UA_GS_AppendLog(logPath, "Message: " StrReplace(StrReplace(message, "`r", " "), "`n", " "))
    if items.Length = 1 {
        job := {
            batch:false, headless:false, mode:"commit_push", message:message, ui:ui, logPath:logPath,
            queue:items, current:0, pid:0, request:"", response:"", results:[], total:1,
            successes:0, skipped:0, failures:0, declinedCredentials:false, cancelled:false,
            originLabel:"Commit & Push"
        }
        UA_GS_SyncJob := job
        if IsObject(ui) && UA_GS_UiCurrent(ui) {
            ui.notes[UA_GS_PathKey(items[1]["path"])] := "Committing..."
            ui.statusLine.Text := "Commit & Push: " UA_GS_ItemLabel(items[1]["path"]) "..."
            UA_GS_UpdateButtons(ui)
            UA_GS_Render(ui)
        }
        UA_GS_SyncNext(job)
        return true
    }
    job := {
        batch:true, headless:false, mode:"commit_push", ui:ui, logPath:logPath, queue:items, current:0,
        pid:0, request:"", response:"", progressPath:"", progressLines:0, results:[],
        total:items.Length, successes:0, skipped:0, failures:0,
        declinedCredentials:false, cancelled:false, originLabel:"Commit & Push"
    }
    UA_GS_SyncJob := job
    if IsObject(ui) && UA_GS_UiCurrent(ui) {
        for item in items
            ui.notes[UA_GS_PathKey(item["path"])] := "Queued"
        ui.statusLine.Text := "Commit & Push: " items.Length " repositor" (items.Length = 1 ? "y" : "ies") "..."
        UA_GS_UpdateButtons(ui)
        UA_GS_Render(ui)
    }
    UA_GS_SyncBatchNext(job, items)
    return true
}

UA_GS_CommitNext(job) {
    global UA_GS_CommitJob
    if !IsObject(UA_GS_CommitJob) || UA_GS_CommitJob != job
        return
    if job.cancelled || !job.queue.Length {
        UA_GS_FinishCommit(job)
        return
    }
    item := job.queue[1]
    job.current := item
    data := Map("path", item["path"], "message", job.message, "logPath", job.logPath)
    worker := UA_GS_StartWorker("commit", data, "commit")
    job.pid := worker.pid, job.request := worker.request, job.response := worker.response
    if UA_GS_UiCurrent(job.ui) {
        job.ui.notes[UA_GS_PathKey(item["path"])] := "Committing..."
        job.ui.statusLine.Text := "Commit: " (job.results.Length + 1) "/" job.total " - " UA_GS_ItemLabel(item["path"])
        UA_GS_Render(job.ui)
    }
    if !worker.pid {
        UA_GS_CommitResult(job, Map("ok", false, "code", "launch_failed", "error", worker.error))
        UA_GS_EnsurePoll()
        return
    }
    UA_GS_EnsurePoll()
}

UA_GS_CommitResult(job, result) {
    global UA_GS_CommitJob
    if !IsObject(UA_GS_CommitJob) || UA_GS_CommitJob != job
        return
    item := job.current
    path := IsObject(item) ? item["path"] : ""
    ok := result.Get("ok", false)
    job.results.Push({path:path, result:result})
    if ok
        job.successes += 1
    else if result.Get("skipped", false) || result.Get("code", "") = "nothing_to_commit"
        job.skipped += 1
    else
        job.failures += 1
    if job.queue.Length
        job.queue.RemoveAt(1)
    if UA_GS_UiCurrent(job.ui) {
        if path != ""
            UA_GS_MapDelete(job.ui.notes, UA_GS_PathKey(path))
        UA_GS_Render(job.ui)
    }
    if job.cancelled {
        job.skipped += job.queue.Length
        job.queue := []
        UA_GS_FinishCommit(job)
        return
    }
    if job.queue.Length {
        UA_GS_CommitNext(job)
        return
    }
    UA_GS_FinishCommit(job)
}

UA_GS_CommitResultLine(path, result) {
    name := result.Get("repo", "")
    if name = ""
        name := UA_GS_FolderName(path)
    if result.Get("ok", false) {
        hash := result.Get("commit", "")
        branch := result.Get("branch", "")
        detail := hash
        if branch != ""
            detail .= (detail != "" ? " on " : "") branch
        if detail = ""
            detail := "committed"
        return name ": Committed (" detail ")"
    }
    code := result.Get("code", "")
    if code = "nothing_to_commit"
        return name ": Skipped (nothing to commit)"
    message := result.Get("error", "")
    if message = ""
        message := code != "" ? code : "Commit failed."
    message := StrReplace(StrReplace(message, "`r", " "), "`n", " ")
    if StrLen(message) > 220
        message := SubStr(message, 1, 217) "..."
    return name ": Failed - " message
}

UA_GS_CommitSummaryText(job) {
    return "Git Sync Commit: " job.successes " committed, " job.skipped " skipped, " job.failures " failed."
}

UA_GS_CommitDetailsText(job) {
    lines := UA_GS_CommitSummaryText(job)
    shown := 0
    for entry in job.results {
        if shown >= 25 {
            lines .= Chr(10) "... " (job.results.Length - shown) " more (see log)"
            break
        }
        lines .= Chr(10) UA_GS_CommitResultLine(entry.path, entry.result)
        shown += 1
    }
    return lines Chr(10) "Log: " job.logPath
}

UA_GS_FinishCommit(job) {
    global UA_GS_CommitJob
    if UA_GS_CommitJob = job
        UA_GS_CommitJob := 0
    ui := job.ui
    summary := UA_GS_CommitSummaryText(job)
    UA_GS_AppendLog(job.logPath, "Summary: " job.successes " committed, " job.skipped " skipped, " job.failures " failed.")
    if UA_GS_UiCurrent(ui) {
        for entry in job.results
            UA_GS_MapDelete(ui.notes, UA_GS_PathKey(entry.path))
        ui.statusLine.Text := summary
        UA_GS_UpdateButtons(ui)
        UA_GS_Render(ui)
        if job.successes
            UA_GS_Refresh(ui, false)
    }
    if !UA_ModuleEnabled("Git Sync", false) || !job.results.Length
        return
    if job.results.Length = 1 && !job.failures {
        first := job.results[1]
        UA_GS_Notify("Git Sync: " UA_GS_CommitResultLine(first.path, first.result))
        return
    }
    lines := UA_GS_CommitDetailsText(job)
    MsgBox(lines, "Git Sync - Commit", job.failures ? 48 : 64)
}

;-----------------------------------------------------------------------
; Sync orchestration
;-----------------------------------------------------------------------

UA_GS_ItemLabel(path) => UA_GS_FolderName(path)

UA_GS_JobProgress(job) {
    return (job.total - job.queue.Length + 1) "/" job.total
}

UA_GS_SyncAction(ui) {
    if !UA_GS_UiCurrent(ui)
        return
    if UA_GS_SelectedKeys(ui).Length
        return UA_GS_SyncSelected(ui)
    return UA_GS_SyncAll(ui)
}

UA_GS_SyncSelected(ui) {
    if !UA_GS_UiCurrent(ui)
        return
    if UA_GS_Busy() {
        ui.statusLine.Text := "Git Sync is already running. Wait for it to finish."
        return
    }
    paths := UA_GS_SelectedPaths(ui)
    if !paths.Length {
        ui.statusLine.Text := "Select one or more saved repositories first."
        UA_GS_UpdateButtons(ui)
        return
    }
    if paths.Length = 1 {
        UA_GS_StartSingle(paths[1], ui)
        return
    }
    UA_GS_StartBatch(ui, paths, "Sync selected")
}

UA_GS_SyncAll(ui) {
    if !UA_GS_UiCurrent(ui)
        return
    if UA_GS_Busy() {
        ui.statusLine.Text := "Git Sync is already running. Wait for it to finish."
        return
    }
    if !ui.favorites.Length {
        ui.statusLine.Text := "No saved repositories. Use Add folder..."
        return
    }
    paths := []
    for path in ui.favorites
        paths.Push(path)
    UA_GS_StartBatch(ui, paths, "Sync all")
}

UA_GS_SyncCurrent(sourceHwnd := 0, folderOverride := "") {
    if !UA_ModuleEnabled("Git Sync", false) {
        UA_GS_Notify("Enable Git Sync from Tray > Modules.")
        return false
    }
    folder := folderOverride != "" ? folderOverride : UA_GS_FindExplorerFolder(sourceHwnd, "", false)
    folder := UA_GS_CleanPath(folder)
    if folder = "" || !DirExist(folder) {
        UA_GS_Notify("Open a Git repository folder in File Explorer, or add it in Git Sync Status.")
        return false
    }
    if IsObject(UA_GS_Gui) && UA_GS_UiCurrent(UA_GS_Gui)
        UA_GS_Gui.activeFolder := folder
    return UA_GS_StartSingle(folder)
}

UA_GS_SyncRepository(*) {
    if !UA_ModuleEnabled("Git Sync", false)
        return UA_GS_Notify("Enable Git Sync from Tray > Modules.")
    if UA_GS_Busy()
        return UA_GS_Notify("Git Sync is already running. Wait for it to finish.")
    start := UA_GS_FindExplorerFolder(0, "", false)
    if start = "" || !DirExist(start)
        start := A_MyDocuments
    picked := FileSelect("D", start, "Select a Git repository folder")
    if picked = ""
        return false
    return UA_GS_StartBatch(0, [picked], "Selected repository", true)
}

UA_GS_SyncAllFavorites(*) {
    if !UA_ModuleEnabled("Git Sync", false)
        return UA_GS_Notify("Enable Git Sync from Tray > Modules.")
    if UA_GS_Busy()
        return UA_GS_Notify("Git Sync is already running. Wait for it to finish.")
    paths := UA_GS_LoadFavorites()
    if !paths.Length
        return UA_GS_Notify("Git Sync: no saved repositories. Add repositories in Git Sync Status.")
    return UA_GS_StartBatch(0, paths, "All repositories", true)
}

UA_GS_SyncFolders(paths) {
    global UA_GS_SyncJob
    if !UA_ModuleEnabled("Git Sync", false)
        return UA_GS_Notify("Enable Git Sync from Tray > Modules.")
    if UA_GS_Busy()
        return UA_GS_Notify("Git Sync is already running. Wait for it to finish.")
    valid := [], seen := Map()
    for path in paths {
        path := UA_GS_CleanPath(path)
        if path = "" || !DirExist(path)
            continue
        key := UA_GS_PathKey(path)
        if seen.Has(key)
            continue
        seen[key] := true
        valid.Push(path)
    }
    if !valid.Length
        return false
    if valid.Length = 1
        return UA_GS_StartSingle(valid[1])
    return UA_GS_StartBatch(0, valid, "Explorer selection")
}

UA_GS_StartSingle(path, ui := 0, mode := "sync") {
    global UA_GS_SyncJob
    if !UA_ModuleEnabled("Git Sync", false)
        return UA_GS_Notify("Enable Git Sync from Tray > Modules.")
    if UA_GS_Busy() {
        message := "Git Sync is already running. Wait for it to finish."
        if IsObject(ui) && UA_GS_UiCurrent(ui) {
            ui.statusLine.Text := message
            UA_GS_UpdateButtons(ui)
        } else
            UA_GS_Notify(message)
        return false
    }
    path := UA_GS_CleanPath(path)
    if path = "" || !DirExist(path) {
        message := "No Git repository folder selected."
        if IsObject(ui) && UA_GS_UiCurrent(ui)
            ui.statusLine.Text := message
        else
            UA_GS_Notify(message)
        return false
    }
    try logPath := UA_GS_NewLogPath()
    catch as err {
        UA_Diag_Record("Git Sync", "Create log", err)
        message := "Could not create Git Sync log: " err.Message
        if IsObject(ui) && UA_GS_UiCurrent(ui)
            ui.statusLine.Text := message
        else
            UA_GS_Notify(message)
        return false
    }
    UA_GS_AppendLog(logPath, "Git Sync (" mode ") started " FormatTime(, "yyyy-MM-dd HH:mm:ss") " - " path)
    job := {
        batch:false, headless:false, mode:mode, ui:ui, logPath:logPath, queue:[Map("path", path, "mode", mode)],
        current:0, pid:0, request:"", response:"", results:[], total:1,
        successes:0, skipped:0, failures:0, declinedCredentials:false,
        cancelled:false, originLabel:"Current repository"
    }
    UA_GS_SyncJob := job
    if IsObject(ui) && UA_GS_UiCurrent(ui)
        UA_GS_UpdateButtons(ui)
    UA_GS_SyncNext(job)
    return true
}

UA_GS_StartBatch(ui, paths, label, headless := false) {
    global UA_GS_SyncJob
    if !UA_ModuleEnabled("Git Sync", false)
        return UA_GS_Notify("Enable Git Sync from Tray > Modules.")
    if UA_GS_Busy() {
        message := "Git Sync is already running. Wait for it to finish."
        if IsObject(ui) && UA_GS_UiCurrent(ui) {
            ui.statusLine.Text := message
            UA_GS_UpdateButtons(ui)
        } else
            UA_GS_Notify(message)
        return false
    }
    items := [], seen := Map()
    for path in paths {
        path := UA_GS_CleanPath(path)
        if path = "" || !DirExist(path)
            continue
        key := UA_GS_PathKey(path)
        if seen.Has(key)
            continue
        seen[key] := true
        items.Push(Map("path", path))
    }
    if !items.Length {
        if IsObject(ui) && UA_GS_UiCurrent(ui)
            ui.statusLine.Text := "No saved repositories to sync."
        else if headless
            UA_GS_Notify("Git Sync: no repository folders selected.")
        return false
    }
    try logPath := UA_GS_NewLogPath()
    catch as err {
        UA_Diag_Record("Git Sync", "Create log", err)
        message := "Could not create Git Sync log: " err.Message
        if IsObject(ui) && UA_GS_UiCurrent(ui)
            ui.statusLine.Text := message
        else
            UA_GS_Notify(message)
        return false
    }
    UA_GS_AppendLog(logPath, "Git Sync batch started " FormatTime(, "yyyy-MM-dd HH:mm:ss") " - " label " (" items.Length " repositor" (items.Length = 1 ? "y" : "ies") ")")
    job := {
        batch:true, headless:headless, ui:ui, logPath:logPath, queue:items, current:0,
        pid:0, request:"", response:"", progressPath:"", progressLines:0, results:[],
        total:items.Length, successes:0, skipped:0, failures:0,
        declinedCredentials:false, cancelled:false, originLabel:label
    }
    UA_GS_SyncJob := job
    if IsObject(ui) && UA_GS_UiCurrent(ui) {
        for item in items
            ui.notes[UA_GS_PathKey(item["path"])] := "Queued"
        ui.statusLine.Text := label ": syncing " items.Length " repositor" (items.Length = 1 ? "y" : "ies") "..."
        UA_GS_Render(ui)
    }
    UA_GS_SyncBatchNext(job, items)
    return true
}

UA_GS_SyncBatchNext(job, items) {
    global UA_GS_SyncJob
    if !IsObject(UA_GS_SyncJob) || UA_GS_SyncJob != job || !items.Length
        return
    if job.HasOwnProp("cancelled") && job.cancelled {
        UA_GS_FinishSync(job)
        return
    }
    job.queue := items
    job.current := items[1]
    progressPath := A_Temp "\UA-GS-prog-" FormatTime(, "yyyyMMdd-HHmmss") "-" A_TickCount "-" Random(1000, 9999) ".jsonl"
    job.progressPath := progressPath
    job.progressLines := 0
    data := Map(
        "items", items,
        "declinedCredentials", job.declinedCredentials,
        "logPath", job.logPath,
        "progressPath", progressPath
    )
    worker := UA_GS_StartWorker("sync_batch", data, "batch")
    job.pid := worker.pid, job.request := worker.request, job.response := worker.response
    if UA_GS_UiCurrent(job.ui) {
        key := UA_GS_PathKey(items[1]["path"])
        firstMode := items[1].Has("mode") ? items[1]["mode"] : "sync"
        job.ui.notes[key] := firstMode = "commit_push" ? "Committing..." : "Syncing..."
        job.ui.statusLine.Text := job.originLabel ": " (job.results.Length + 1) "/" job.total " - " UA_GS_ItemLabel(items[1]["path"])
        UA_GS_Render(job.ui)
    }
    if !worker.pid {
        UA_GS_CleanupWorker(job)
        UA_GS_SyncBatchResult(job, Map("ok", false, "code", "launch_failed", "error", worker.error))
        UA_GS_EnsurePoll()
        return
    }
    UA_GS_EnsurePoll()
}

UA_GS_RecordBatchEntries(job, entries) {
    if !IsObject(entries)
        return
    for entry in entries {
        if !(entry is Map)
            continue
        p := entry.Get("path", "")
        res := entry.Get("result", 0)
        if !IsObject(res)
            res := Map("ok", false, "code", "invalid_result", "error", "Missing batch result.")
        item := Map("path", p)
        if job.queue.Length && UA_GS_PathKey(job.queue[1]["path"]) = UA_GS_PathKey(p)
            UA_GS_RecordResult(job, job.queue[1], res)
        else {
            ok := res.Get("ok", false)
            job.results.Push({path:p, result:res})
            if ok
                job.successes += 1
            else if res.Get("skipped", false)
                job.skipped += 1
            else
                job.failures += 1
            if UA_GS_UiCurrent(job.ui)
                UA_GS_MapDelete(job.ui.notes, UA_GS_PathKey(p))
        }
    }
    if UA_GS_UiCurrent(job.ui)
        UA_GS_Render(job.ui)
}

UA_GS_SyncBatchResult(job, result) {
    global UA_GS_SyncJob
    if !IsObject(UA_GS_SyncJob) || UA_GS_SyncJob != job
        return
    UA_GS_RecordBatchEntries(job, result.Get("results", []))
    code := result.Get("code", "")
    if code = "batch_needs_credential" && !(job.HasOwnProp("cancelled") && job.cancelled) && UA_ModuleEnabled("Git Sync", false) {
        remaining := result.Get("remaining", [])
        if IsObject(remaining) && remaining.Length {
            prompt := "GitHub HTTPS remotes are configured, but GitHub CLI is not the Git credential helper for github.com." Chr(10)
            prompt .= "Allow Unified Assist to run `"gh auth setup-git`" so Git can use your existing GitHub CLI authentication?" Chr(10)
            prompt .= "This updates your Git configuration for GitHub hosts. Decline to leave Git configuration unchanged."
            if MsgBox(prompt, "Git Sync - GitHub Credentials", "YesNo Default2 Icon!") = "Yes" {
                remaining[1]["allowCredentialSetup"] := true
                UA_GS_AppendLog(job.logPath, "User approved gh auth setup-git.")
            } else {
                job.declinedCredentials := true
                UA_GS_AppendLog(job.logPath, "User declined gh auth setup-git.")
            }
            UA_GS_SyncBatchNext(job, remaining)
            return
        }
    }
    if code != "batch_complete" && job.queue.Length {
        errMsg := result.Get("error", "")
        if errMsg = ""
            errMsg := code != "" ? code : "Batch worker failed."
        while job.queue.Length {
            UA_GS_RecordResult(job, job.queue[1], Map("ok", false, "code", code != "" ? code : "batch_failed", "error", errMsg))
        }
    }
    UA_GS_FinishSync(job)
}

UA_GS_SyncNext(job) {
    global UA_GS_SyncJob
    if !IsObject(UA_GS_SyncJob) || UA_GS_SyncJob != job || !job.queue.Length
        return
    item := job.queue[1]
    job.current := item
    mode := item.Get("mode", job.HasOwnProp("mode") ? job.mode : "sync")
    data := Map(
        "path", item["path"],
        "mode", mode,
        "setUpstream", item.Get("setUpstream", false),
        "allowCredentialSetup", item.Get("allowCredentialSetup", false),
        "message", item.Get("message", job.HasOwnProp("message") ? job.message : ""),
        "alreadyCommitted", item.Get("alreadyCommitted", false),
        "commit", item.Get("commit", ""),
        "logPath", job.logPath
    )
    worker := UA_GS_StartWorker("sync", data, "sync")
    job.pid := worker.pid, job.request := worker.request, job.response := worker.response
    if UA_GS_UiCurrent(job.ui) {
        key := UA_GS_PathKey(item["path"])
        verb := mode = "fetch" ? "Fetching" : mode = "pull" ? "Pulling" : mode = "push" ? "Pushing" : mode = "commit_push" ? "Committing & pushing" : "Syncing"
        job.ui.notes[key] := verb "..."
        if job.batch
            job.ui.statusLine.Text := job.originLabel ": " UA_GS_JobProgress(job) " - " UA_GS_ItemLabel(item["path"])
        else
            job.ui.statusLine.Text := verb " " UA_GS_ItemLabel(item["path"]) "..."
        UA_GS_Render(job.ui)
    }
    if !worker.pid {
        UA_GS_SyncResult(job, item, Map("ok", false, "code", "launch_failed", "error", worker.error))
        UA_GS_EnsurePoll()
        return
    }
    UA_GS_EnsurePoll()
}

UA_GS_ResultLine(path, result) {
    name := result.Get("repo", "")
    if name = ""
        name := UA_GS_FolderName(path)
    if result.Get("ok", false) {
        resCode := result.Get("code", "")
        if resCode = "fetched" {
            remote := result.Get("remote", "origin")
            return name ": Fetched (" remote ")"
        }
        if resCode = "pulled" {
            if !result.Get("pulled", false)
                return name ": Pulled (up to date)"
            return name ": Pulled (" (result.Get("submodules", false) ? "fast-forward, submodules updated" : "fast-forward") ")"
        }
        if resCode = "committed_pushed" {
            hash := result.Get("commit", "")
            if !result.Get("pushed", false)
                return name ": Committed" (hash != "" ? " (" hash ")" : "") " - nothing to push"
            if result.Get("newUpstream", false)
                return name ": Committed & pushed" (hash != "" ? " (" hash ")" : "") " -u origin/" result.Get("branch", "")
            return name ": Committed & pushed" (hash != "" ? " (" hash ")" : "")
        }
        if resCode = "pushed" {
            if !result.Get("pushed", false)
                return name ": Pushed (up to date)"
            if result.Get("newUpstream", false)
                return name ": Pushed (-u origin/" result.Get("branch", "") ")"
            return name ": Pushed"
        }
        detail := ""
        if result.Get("pulled", false)
            detail .= (detail = "" ? "" : ", ") "pulled"
        if result.Get("submodules", false)
            detail .= (detail = "" ? "" : ", ") "submodules updated"
        if result.Get("pushed", false) {
            if result.Get("newUpstream", false)
                detail .= (detail = "" ? "" : ", ") "pushed -u origin/" result.Get("branch", "")
            else
                detail .= (detail = "" ? "" : ", ") "pushed"
        }
        if detail = ""
            detail := "up to date"
        return name ": Synced (" detail ")"
    }
    code := result.Get("code", "")
    if code = "missing_upstream" || code = "cancelled_upstream" {
        suffix := code = "cancelled_upstream" ? "; push declined" : ""
        line := name ": Skipped (no upstream" suffix ")"
        if result.Get("committed", false) {
            hash := result.Get("commit", "")
            line .= " - committed" (hash != "" ? " " hash : "") " locally"
        }
        return line
    }
    message := result.Get("error", "")
    if message = ""
        message := code != "" ? code : "Sync failed."
    message := StrReplace(StrReplace(message, "`r", " "), "`n", " ")
    if StrLen(message) > 220
        message := SubStr(message, 1, 217) "..."
    if result.Get("committed", false) {
        hash := result.Get("commit", "")
        return name ": Committed" (hash != "" ? " " hash : "") " locally; push failed - " message
    }
    return name ": Failed - " message
}

UA_GS_SyncResult(job, item, result) {
    global UA_GS_SyncJob
    if !IsObject(UA_GS_SyncJob) || UA_GS_SyncJob != job
        return
    code := result.Get("code", "")
    if code = "missing_upstream" && !job.batch && !item.Get("setUpstream", false) && item.Get("mode", "sync") != "pull" {
        repoLabel := result.Get("repo", "")
        if repoLabel = ""
            repoLabel := UA_GS_ItemLabel(item["path"])
        branch := result.Get("branch", "")
        prompt := 'Branch "' branch '" in ' repoLabel " has no upstream." Chr(10)
        prompt .= "Push it to origin/" branch " and set its upstream tracking branch?" Chr(10)
        if item.Get("mode", "sync") = "push" || item.Get("mode", "sync") = "commit_push"
            prompt .= "Unified Assist will run:" Chr(10) "git push -u origin " branch
        else
            prompt .= "Unified Assist will fetch origin and tags, fast-forward if origin/" branch " exists, update submodules if present, then run:" Chr(10) "git push -u origin " branch
        committed := result.Get("committed", false)
        commitHash := result.Get("commit", "")
        if MsgBox(prompt, "Git Sync - New Branch", "YesNo Icon?") = "Yes" {
            item["setUpstream"] := true
            item["alreadyCommitted"] := committed
            item["commit"] := commitHash
            UA_GS_AppendLog(job.logPath, "User approved git push -u origin " branch " for " repoLabel)
            UA_GS_SyncNext(job)
            return
        }
        result := Map("ok", false, "code", "cancelled_upstream", "skipped", true,
            "error", "No upstream configured; push was not approved.", "repo", repoLabel, "branch", branch,
            "committed", committed, "commit", commitHash)
        code := "cancelled_upstream"
    } else if code = "gh_helper_missing" && !item.Get("allowCredentialSetup", false) {
        committed := result.Get("committed", false)
        commitHash := result.Get("commit", "")
        if job.declinedCredentials {
            result := Map("ok", false, "code", "credential_declined",
                "error", "GitHub CLI credential helper setup was declined.", "repo", result.Get("repo", ""),
                "committed", committed, "commit", commitHash)
            code := "credential_declined"
        } else {
            prompt := "GitHub HTTPS remotes are configured, but GitHub CLI is not the Git credential helper for github.com." Chr(10)
            prompt .= "Allow Unified Assist to run `"gh auth setup-git`" so Git can use your existing GitHub CLI authentication?" Chr(10)
            prompt .= "This updates your Git configuration for GitHub hosts. Decline to leave Git configuration unchanged."
            if MsgBox(prompt, "Git Sync - GitHub Credentials", "YesNo Default2 Icon!") = "Yes" {
                item["allowCredentialSetup"] := true
                item["alreadyCommitted"] := committed
                item["commit"] := commitHash
                UA_GS_AppendLog(job.logPath, "User approved gh auth setup-git.")
                UA_GS_SyncNext(job)
                return
            }
            job.declinedCredentials := true
            result := Map("ok", false, "code", "credential_declined",
                "error", "GitHub CLI credential helper setup was declined.", "repo", result.Get("repo", ""),
                "committed", committed, "commit", commitHash)
            code := "credential_declined"
        }
    }

    hasMore := UA_GS_RecordResult(job, item, result)
    if hasMore && !(job.HasOwnProp("cancelled") && job.cancelled) {
        UA_GS_SyncNext(job)
        return
    }
    UA_GS_FinishSync(job)
}

UA_GS_RecordResult(job, item, result) {
    ok := result.Get("ok", false)
    job.results.Push({path:item["path"], result:result})
    if ok
        job.successes += 1
    else if result.Get("skipped", false)
        job.skipped += 1
    else
        job.failures += 1
    job.queue.RemoveAt(1)
    if UA_GS_UiCurrent(job.ui) {
        UA_GS_MapDelete(job.ui.notes, UA_GS_PathKey(item["path"]))
        UA_GS_Render(job.ui)
    }
    return job.queue.Length > 0
}

UA_GS_SummaryText(job) {
    verb := job.originLabel = "Commit & Push" ? "succeeded" : "synced"
    return "Git Sync " job.originLabel ": " job.successes " " verb ", " job.skipped " skipped, " job.failures " failed."
}

UA_GS_NotificationText(job) {
    return UA_GS_SummaryText(job) " Log: " job.logPath
}

UA_GS_DetailsText(job) {
    lines := UA_GS_SummaryText(job)
    shown := 0
    for entry in job.results {
        if shown >= 25 {
            lines .= Chr(10) "... " (job.results.Length - shown) " more (see log)"
            break
        }
        lines .= Chr(10) UA_GS_ResultLine(entry.path, entry.result)
        shown += 1
    }
    return lines Chr(10) "Log: " job.logPath
}

UA_GS_FinishSync(job) {
    global UA_GS_SyncJob
    if UA_GS_SyncJob = job
        UA_GS_SyncJob := 0
    ui := job.ui
    summary := UA_GS_SummaryText(job)
    UA_GS_AppendLog(job.logPath, "Summary: " job.successes " synced, " job.skipped " skipped, " job.failures " failed.")
    if UA_GS_UiCurrent(ui) {
        for entry in job.results
            UA_GS_MapDelete(ui.notes, UA_GS_PathKey(entry.path))
        ui.statusLine.Text := summary
        UA_GS_Render(ui)
        UA_GS_Refresh(ui, false)
    }
    if !UA_ModuleEnabled("Git Sync", false)
        return
    lines := UA_GS_DetailsText(job)
    if job.HasOwnProp("headless") && job.headless {
        UA_GS_TrayTip(UA_GS_NotificationText(job))
        if job.failures
            MsgBox(lines, "Git Sync - " job.originLabel, 48)
        return
    }
    if job.batch {
        MsgBox(lines, "Git Sync - " job.originLabel, job.failures ? 48 : 64)
        return
    }
    if !job.results.Length
        return
    first := job.results[1]
    result := first.result
    if result.Get("ok", false) {
        UA_GS_Notify("Git Sync: " UA_GS_ResultLine(first.path, result))
        return
    }
    if result.Get("code", "") = "cancelled_upstream" {
        if result.Get("committed", false)
            UA_GS_Notify("Git Sync: " UA_GS_ResultLine(first.path, result))
        else
            UA_GS_Notify("Git Sync skipped: no upstream configured.")
        return
    }
    detail := "Git Sync stopped: " UA_GS_ResultLine(first.path, result)
    detail .= Chr(10) "Stage: " result.Get("stage", "unknown")
    detail .= Chr(10) "Log: " job.logPath
    detail .= Chr(10) Chr(10) "Open log in File Explorer?"
    if MsgBox(detail, "Git Sync", "YesNo Icon!") = "Yes" && FileExist(job.logPath)
        Run('explorer.exe /select,"' job.logPath '"')
}
