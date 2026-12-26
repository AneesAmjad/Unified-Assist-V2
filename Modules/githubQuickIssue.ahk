; Optional GitHub issue capture. GitHub owns metadata; this module owns UI,
; a per-account cache, and durable submission receipts. No startup network I/O.
global UA_GH_UI := 0
global UA_GH_EDIT_UI := 0
global UA_GH_Job := 0
global UA_GH_BrowseJob := 0
global UA_GH_ReadQueue := []
global UA_GH_WriteQueue := []
global UA_GH_QueueLimit := 6
global UA_GH_Config := A_MyDocuments "\UnifiedAssist\GitHubIssue.ini"
global UA_GH_Dir := A_MyDocuments "\UnifiedAssist\GitHubIssue"

UA_GH_Read(key, fallback := "", section := "Settings") {
    global UA_GH_Config
    return IniRead(UA_GH_Config, section, key, fallback)
}
UA_GH_Write(key, value, section := "Settings") {
    global UA_GH_Config
    IniWrite(value, UA_GH_Config, section, key)
}
UA_GH_Json(path) {
    try return Json.parse(FileRead(path, "UTF-8"))
    catch
        return Map()
}
UA_GH_Save(path, value) {
    temp := path ".partial"
    if FileExist(temp)
        FileDelete(temp)
    FileAppend(Json.stringify(value), temp, "UTF-8-RAW")
    FileMove(temp, path, 1)
}
UA_GH_Path(name) {
    global UA_GH_Dir
    if !DirExist(UA_GH_Dir)
        DirCreate(UA_GH_Dir)
    return UA_GH_Dir "\" name
}
UA_GH_ProjectKey() => UA_GH_Read("ProjectOwner", "@me") "/" UA_GH_Read("ProjectNumber")
UA_GH_MetaPath(repo, login) => UA_GH_Path("meta-" RegExReplace(login "/" repo, "[^a-zA-Z0-9_.-]", "_") ".json")
UA_GH_Fresh(data, minutes := 15) {
    try return DateDiff(A_NowUTC, data["fetched"], "Minutes") < minutes
    catch
        return false
}
UA_GH_Current(ui) {
    global UA_GH_UI, UA_GH_EDIT_UI
    slotHeld := (IsObject(UA_GH_UI) && UA_GH_UI = ui) || (IsObject(UA_GH_EDIT_UI) && UA_GH_EDIT_UI = ui)
    return IsObject(ui) && slotHeld && UA_ModuleEnabled("GitHub Quick Issue", false)
}
UA_GH_Notify(message) {
    ToolTip(message)
    SetTimer(() => ToolTip(), -5000)
}
UA_GH_Disable(*) {
    global UA_GH_ReadQueue, UA_GH_WriteQueue
    UA_GH_ReadQueue := []
    UA_GH_WriteQueue := []
    UA_GH_CloseCapture()
    UA_GHB_Close()
}
; Capture and editing occupy separate slots, and closing one window destroys only that
; window, so opening an editor never throws away an unsent draft.
UA_GH_CloseWindow(ui) {
    global UA_GH_UI, UA_GH_EDIT_UI
    if !IsObject(ui)
        return
    if IsObject(UA_GH_UI) && UA_GH_UI = ui
        UA_GH_UI := 0
    else if IsObject(UA_GH_EDIT_UI) && UA_GH_EDIT_UI = ui
        UA_GH_EDIT_UI := 0
    try ui.gui.Destroy()
    if !IsObject(UA_GH_UI) && !IsObject(UA_GH_EDIT_UI) {
        OnMessage(0x100, UA_GH_WordKeyDown, 0)
        OnMessage(0x102, UA_GH_WordChar, 0)
    }
}
UA_GH_CloseCapture(*) {
    global UA_GH_UI, UA_GH_EDIT_UI
    if IsObject(UA_GH_EDIT_UI)
        UA_GH_CloseWindow(UA_GH_EDIT_UI)
    if IsObject(UA_GH_UI)
        UA_GH_CloseWindow(UA_GH_UI)
    ; An already-started POST is allowed to finish and record its receipt.
}
UA_GH_IsWordEdit(hwnd) {
    global UA_GH_UI, UA_GH_EDIT_UI
    for slot in [UA_GH_UI, UA_GH_EDIT_UI] {
        if !IsObject(slot) || !slot.HasProp("wordEdits")
            continue
        for editHwnd in slot.wordEdits
            if editHwnd = hwnd
                return true
    }
    return false
}
UA_GH_CharKind(ch) {
    if RegExMatch(ch, "^[\s\p{Z}]$")
        return "space"
    if RegExMatch(ch, "^[\p{L}\p{N}\p{M}_]$")
        return "word"
    return "punct"
}
UA_GH_PrevWordStart(text, caret) {
    pos := Min(caret, StrLen(text))
    while pos > 0 && UA_GH_CharKind(SubStr(text, pos, 1)) = "space"
        pos--
    if pos = 0
        return 0
    kind := UA_GH_CharKind(SubStr(text, pos, 1))
    while pos > 0 && UA_GH_CharKind(SubStr(text, pos, 1)) = kind
        pos--
    return pos
}
UA_GH_DeleteWordLeft(hwnd) {
    sel := Buffer(8, 0)
    SendMessage(0x00B0, sel.Ptr, sel.Ptr + 4, hwnd) ; EM_GETSEL
    start := NumGet(sel, 0, "UInt"), end := NumGet(sel, 4, "UInt")
    if start != end {
        if start > end
            start := end, end := NumGet(sel, 0, "UInt")
    } else {
        length := SendMessage(0x000E, 0, 0, hwnd) ; WM_GETTEXTLENGTH
        if length = 0
            return
        textBuf := Buffer((length + 1) * 2, 0)
        SendMessage(0x000D, length + 1, textBuf.Ptr, hwnd) ; WM_GETTEXT
        text := StrGet(textBuf, "UTF-16")
        start := UA_GH_PrevWordStart(text, Min(end, length))
        if start = end
            return
    }
    SendMessage(0x00B1, start, end, hwnd) ; EM_SETSEL
    empty := Buffer(2, 0)
    SendMessage(0x00C2, 1, empty.Ptr, hwnd) ; EM_REPLACESEL
    SendMessage(0x00B7, 0, 0, hwnd) ; EM_SCROLLCARET
}
UA_GH_WordKeyDown(wParam, lParam, msg, hwnd) {
    global UA_GH_UI
    if wParam != 0x08 || !UA_GH_IsWordEdit(hwnd)
        return
    if !GetKeyState("Ctrl", "P") || GetKeyState("Alt", "P")
        return
    UA_GH_DeleteWordLeft(hwnd)
    return 1
}
UA_GH_WordChar(wParam, lParam, msg, hwnd) {
    ; Ctrl+Backspace also produces WM_CHAR 0x7F; swallow it after handling
    ; the key so the standard Edit control does not process it again.
    if !UA_GH_IsWordEdit(hwnd)
        return
    if wParam = 0x7F || (wParam = 0x08 && GetKeyState("Ctrl", "P"))
        return 1
}
; Closing a window never cancels a request: the bridge owns the POST and the durable
; receipt is already on disk, so the outcome is reported by UA_GH_SubmitDone instead.
UA_GH_Close(ui, *) {
    if UA_GH_Current(ui)
        UA_GH_CloseWindow(ui)
}
; Returns 1 when started, 2 when queued behind the running job, 0 when refused.
UA_GH_Start(command, data, callback, durable := false, request := "", alive := 0) {
    global UA_GH_Job, UA_GH_BrowseJob
    ; Issue history uses the browser read slot so it never blocks capture POST.
    browse := (command = "browse") || (command = "issue")
    if !UA_ModuleEnabled("GitHub Quick Issue", false)
        return false
    if IsObject(browse ? UA_GH_BrowseJob : UA_GH_Job) {
        ; A durable POST is never replayed on its own, so it is refused rather than queued.
        if durable
            return false
        return UA_GH_Enqueue(browse, command, data, callback, alive)
    }
    try {
        if request = "" {
            id := FormatTime(, "yyyyMMdd-HHmmss") "-" A_TickCount "-" Random(1000, 9999)
            if durable {
                folder := UA_GH_Path("Outbox")
                if !DirExist(folder)
                    DirCreate(folder)
                request := folder "\" id ".request.json"
            } else
                request := A_Temp "\UA_GH-" id ".request.json"
            data["command"] := command
            data["projectOwner"] := UA_GH_Read("ProjectOwner", "@me")
            data["projectNumber"] := UA_GH_Read("ProjectNumber")
            if command = "browse" || command = "update"
                data["projectItemsPath"] := UA_GH_Path("project-items.json")
            if command = "browse"
                data["projectCachePath"] := UA_GH_Path("project-cache.json")
            UA_GH_Save(request, data)
        }
        response := StrReplace(request, ".request.json", ".result.json")
        if FileExist(response)
            FileDelete(response)
        Run(UA_PS_WorkerCommand("github", request, response), , "Hide", &pid)
        job := {pid:pid, request:request, response:response, callback:callback, durable:durable, browse:browse}
        if browse
            UA_GH_BrowseJob := job
        else
            UA_GH_Job := job
        SetTimer(UA_GH_Poll, 150)
        return 1
    } catch as err {
        if !durable && request != ""
            try FileDelete(request)
        failure := Map("ok", false, "stage", "not_created", "error", err.Message)
        if durable && request != "" && FileExist(request)
            try UA_GH_Save(StrReplace(request, ".request.json", ".result.json"), failure)
        callback.Call(failure, request)
        return false
    }
}
; One write and one read run at a time; anything else queues instead of being refused.
UA_GH_QueueKey(command, data) {
    key := command
    repo := data.Get("repo", "")
    if repo != ""
        key .= ":" repo "#" data.Get("number", "")
    else if command = "browse" || command = "repositories"
        key .= ":" Trim(String(data.Get("shortlist", "")))
    return key
}
UA_GH_Enqueue(browse, command, data, callback, alive) {
    global UA_GH_ReadQueue, UA_GH_WriteQueue, UA_GH_QueueLimit
    queue := browse ? UA_GH_ReadQueue : UA_GH_WriteQueue
    if queue.Length >= UA_GH_QueueLimit
        return 0
    key := UA_GH_QueueKey(command, data)
    ; A newer request for the same target replaces the older queued one.
    for index, item in queue {
        if item.key = key {
            queue.RemoveAt(index)
            break
        }
    }
    queue.Push({key:key, command:command, data:data, callback:callback, alive:alive})
    return 2
}
UA_GH_Dequeue(browse) {
    global UA_GH_ReadQueue, UA_GH_WriteQueue
    queue := browse ? UA_GH_ReadQueue : UA_GH_WriteQueue
    while queue.Length {
        item := queue[1]
        queue.RemoveAt(1)
        if IsObject(item.alive) && !item.alive.Call()
            continue
        if UA_GH_Start(item.command, item.data, item.callback)
            return 1
    }
    return 0
}
UA_GH_Poll(*) {
    global UA_GH_Job, UA_GH_BrowseJob, UA_GH_ReadQueue, UA_GH_WriteQueue
    ; Browser reads cannot block a capture POST. Clear a completed slot before
    ; invoking callbacks, which can start another job.
    if IsObject(UA_GH_Job) && !ProcessExist(UA_GH_Job.pid) {
        completedJob := UA_GH_Job
        UA_GH_Job := 0
        UA_GH_FinishJob(completedJob)
    }
    if IsObject(UA_GH_BrowseJob) && !ProcessExist(UA_GH_BrowseJob.pid) {
        completedJob := UA_GH_BrowseJob
        UA_GH_BrowseJob := 0
        UA_GH_FinishJob(completedJob)
    }
    ; A callback may have taken the freed slot itself, so drain only what is still idle.
    if !IsObject(UA_GH_Job) && UA_GH_WriteQueue.Length
        UA_GH_Dequeue(false)
    if !IsObject(UA_GH_BrowseJob) && UA_GH_ReadQueue.Length
        UA_GH_Dequeue(true)
    if !IsObject(UA_GH_Job) && !IsObject(UA_GH_BrowseJob) && !UA_GH_WriteQueue.Length && !UA_GH_ReadQueue.Length
        SetTimer(UA_GH_Poll, 0)
}
UA_GH_FinishJob(job) {
    result := UA_GH_Json(job.response)
    if !result.Has("ok") {
        result := Map("ok", false, "stage", "uncertain", "error", "Bridge ended without a confirmed response.")
        if job.durable
            UA_GH_Save(job.response, result)
    }
    if result.Get("intermediate", false)
        result["error"] := "Issue exists, but Project updates were interrupted."
    if !job.durable {
        try FileDelete(job.request)
        try FileDelete(job.response)
    }
    try job.callback.Call(result, job.request)
    catch as err
        UA_Diag_Record("GitHub Quick Issue", "Handle bridge response", err)
    ; A second window that could not claim the slot while this job ran gets its turn.
    UA_GH_ResumeCurrent()
}
UA_GH_Fill(control, items, selected := "") {
    control.Delete()
    if items.Length {
        control.Add(items)
        index := 1
        for i, item in items
            if item = selected {
                index := i
                break
            }
        control.Choose(index)
    }
}
UA_GH_RepoList(data) {
    shortlist := StrSplit(UA_GH_Read("Repositories"), ",")
    output := []
    if Trim(UA_GH_Read("Repositories")) = ""
        return data.Get("repos", [])
    for repo in data.Get("repos", []) {
        leaf := RegExReplace(repo, "^.*/")
        for item in shortlist
            if Trim(item) = repo || Trim(item) = leaf {
                output.Push(repo)
                break
            }
    }
    return output
}
; Keep the full owner/repo identity separate from the visible short name.
; Include owner only when two repositories have the same name (case-insensitive).
UA_GH_RepoChoices(repos) {
    counts := Map(), byDisplay := Map(), names := [], ids := []
    for repo in repos {
        shortName := RegExReplace(repo, "^.*/")
        key := StrLower(shortName)
        counts[key] := counts.Get(key, 0) + 1
    }
    for repo in repos {
        shortName := RegExReplace(repo, "^.*/")
        repoOwner := RegExReplace(repo, "/[^/]+$")
        display := counts[StrLower(shortName)] > 1 ? shortName " (" repoOwner ")" : shortName
        byDisplay[display] := repo
        names.Push(display)
    }
    UA_MM_SortNames(names)
    for display in names
        ids.Push(byDisplay[display])
    return {names:names, ids:ids}
}

UA_GH_Show(editIssue := 0, *) {
    global UA_GH_UI, UA_GH_EDIT_UI, UA_GH_Job
    if !UA_ModuleEnabled("GitHub Quick Issue", false)
        return UA_GH_Notify("Enable GitHub Quick Issue from Tray > Modules.")
    editing := IsObject(editIssue) && (editIssue is Map) && editIssue.Get("url", "") != ""
    if editing {
        if IsObject(UA_GH_EDIT_UI) {
            ui := UA_GH_EDIT_UI
            if ui.editIssue.Get("url", "") != editIssue.Get("url", "") && UA_GH_HasUnsent(ui) {
                ui.gui.Show()
                return UA_GH_Notify("Finish or close the open edit window first.")
            }
            UA_GH_BeginEdit(ui, editIssue)
            ui.gui.Show()
            ui.title.Focus()
            return
        }
        ; An untouched capture window may become the editor; one with a draft must not.
        if IsObject(UA_GH_UI) && !UA_GH_HasUnsent(UA_GH_UI) && !IsObject(UA_GH_Job) {
            stale := UA_GH_UI
            UA_GH_UI := 0
            UA_GH_CloseWindow(stale)
        }
    } else if IsObject(UA_GH_UI) {
        UA_GH_UI.gui.Show()
        UA_GH_UI.title.Focus()
        return
    }
    g := Gui("+AlwaysOnTop", editing ? "GitHub Quick Issue - Edit" : "GitHub Quick Issue")
    Theme.ApplyWindow(g)
    ui := {gui:g, login:"", repoName:"", repoIds:[], appliedRepo:"", appliedProject:"", labels:[], project:0,
        ready:false, advanced:editing, wordEdits:[], editIssue:0, issueCtrls:[], historyCtrls:[],
        issueStatusCategories:Map(), historyLoaded:false, historyPending:false, historyUrl:"", extras:[],
        originalLabels:[], originalState:"", originalIssueStatus:"", originalTitle:"", originalBody:"",
        originalStatus:"", originalRank:""}
    if editing
        UA_GH_EDIT_UI := ui
    else
        UA_GH_UI := ui
    inputColors := " c" Theme.Get("TextPrimary") " Background" Theme.Get("Input")
    ; The strip only selects a pane; both panes are shown and hidden explicitly, so the
    ; existing positioning and control theming stay untouched (Text Snippets does this).
    ui.tabs := g.Add("Tab3", "xm w590 h30 Choose1 c" Theme.Get("TextPrimary") " Background" Theme.Get("Background"),
        editing ? ["Issue", "History"] : ["Issue"])
    ui.tabs.UseTab()
    ui.issueCtrls.Push(g.Add("Text", "xm y+8 w190", editing ? "Repository (locked)" : "Repository"))
    ui.issueCtrls.Push(g.Add("Text", "x+10 yp w190", "Category (label)"))
    ui.issueCtrls.Push(g.Add("Text", "x+10 yp w190", "Sub System"))
    ui.repo := g.Add("DropDownList", "xm y+4 w190" inputColors, [])
    ui.category := g.Add("DropDownList", "x+10 yp w190" inputColors, [])
    ui.area := g.Add("DropDownList", "x+10 yp w190" inputColors, [])
    ui.issueCtrls.Push(ui.repo, ui.category, ui.area)
    ui.issueCtrls.Push(g.Add("Text", "xm y+10 w590", editing ? "Issue title (saved on update)" : "Issue title"))
    ui.title := g.Add("Edit", "xm y+4 w590" inputColors)
    ui.issueCtrls.Push(ui.title)
    ; Description sits outside the More options group so it is always reachable.
    ui.issueCtrls.Push(g.Add("Text", "xm y+10 w590", editing ? "Description (saved on update)" : "Description (optional)"))
    ui.body := g.Add("Edit", "xm y+4 w590 r4 Multi +Wrap +VScroll" inputColors)
    ui.issueCtrls.Push(ui.body)
    ui.more := g.Add("Button", "xm y+10 w108", "More options")
    ui.refresh := g.Add("Button", "x+6 yp w80", "Refresh")
    ui.submit := g.Add("Button", "x+6 yp w184 Default", editing ? "Update issue" : "Create issue")
    ui.issueCtrls.Push(ui.more, ui.refresh, ui.submit)
    ui.statusLine := g.Add("Text", "xm y+8 w590 h62", "Loading GitHub metadata...")
    ui.issueCtrls.Push(ui.statusLine)
    ui.extra := Map()
    UA_GH_AddExtra(ui, g.Add("Text", "xm y+4 w590", "Extra labels (Ctrl+click to select multiple)"))
    ui.additional := UA_GH_AddExtra(ui, g.Add("ListBox", "xm y+4 w590 r4 Multi" inputColors, []))
    UA_GH_AddExtra(ui, g.Add("Text", "xm y+8 w190", "Issue status"))
    UA_GH_AddExtra(ui, g.Add("Text", "x+8 yp w190", "Status (Project)"))
    UA_GH_AddExtra(ui, g.Add("Text", "x+8 yp w190", "Rank (1-5)"))
    ui.issueStatus := UA_GH_AddExtra(ui, g.Add("DropDownList", "xm y+4 w190" inputColors, []))
    ui.status := UA_GH_AddExtra(ui, g.Add("DropDownList", "x+8 yp w190" inputColors, []))
    ui.rank := UA_GH_AddExtra(ui, g.Add("Edit", "x+8 yp w190" inputColors))
    if editing {
        UA_GH_AddExtra(ui, g.Add("Text", "xm y+8 w190", "Issue state"))
        ui.state := UA_GH_AddExtra(ui, g.Add("DropDownList", "x+8 yp w190" inputColors, ["Open", "Closed"]))
        ; History pane. Created after the form, then shifted up to the form's top by
        ; UA_GH_AlignHistory so both panes share a single region. The description is
        ; edited on the Issue tab, so this pane only lists comments and events.
        ui.historyCtrls.Push(g.Add("Text", "xm y+10 w590", "History (comments and events)"))
        ui.histText := g.Add("Edit", "xm y+4 w590 r16 ReadOnly Multi +Wrap +VScroll" inputColors)
        ui.historyCtrls.Push(ui.histText)
        ui.histRefresh := g.Add("Button", "xm y+8 w120", "Refresh history")
        ui.histOpen := g.Add("Button", "x+8 yp w120", "Open in GitHub")
        ui.histCopy := g.Add("Button", "x+8 yp w90", "Copy link")
        ui.histNote := g.Add("Text", "x+10 yp w240 h20", "")
        ui.historyCtrls.Push(ui.histRefresh, ui.histOpen, ui.histCopy, ui.histNote)
        for ctl in ui.historyCtrls
            ctl.Visible := false
    }
    ui.wordEdits := [ui.title.Hwnd, ui.body.Hwnd, ui.rank.Hwnd]
    OnMessage(0x100, UA_GH_WordKeyDown)
    OnMessage(0x102, UA_GH_WordChar)
    ui.repo.OnEvent("Change", (*) => UA_GH_SelectRepo(ui))
    ui.more.OnEvent("Click", (*) => UA_GH_Toggle(ui))
    ui.refresh.OnEvent("Click", (*) => UA_GH_Refresh(ui))
    ui.submit.OnEvent("Click", (*) => UA_GH_Submit(ui))
    ui.tabs.OnEvent("Change", (*) => UA_GH_ShowTab(ui))
    if editing {
        ui.histRefresh.OnEvent("Click", (*) => UA_GH_LoadHistory(ui, true))
        ui.histOpen.OnEvent("Click", (*) => UA_GH_HistoryOpen(ui))
        ui.histCopy.OnEvent("Click", (*) => UA_GH_HistoryCopy(ui))
        ui.issueStatus.OnEvent("Change", (*) => UA_GH_EditStatusChanged(ui))
    }
    g.OnEvent("Close", UA_GH_Close.Bind(ui))
    g.OnEvent("Escape", UA_GH_Close.Bind(ui))
    ui.submit.Enabled := false
    if editing {
        UA_GH_BeginEdit(ui, editIssue)
        for ctl in ui.extra
            ctl.Visible := true
    }
    g.Show("AutoSize")
    Theme.ApplyControls(g)
    Theme.ApplyTabControl(ui.tabs.Hwnd)
    if editing
        UA_GH_AlignHistory(ui)
    ui.title.Focus()
    cache := UA_GH_Json(UA_GH_Path("repositories.json"))
    if cache.Has("repos") && cache.Has("login") {
        UA_GH_ShowRepos(ui, cache)
        if !UA_GH_Fresh(cache, 60) && !IsObject(UA_GH_Job)
            UA_GH_Refresh(ui)
    } else
        UA_GH_Refresh(ui)
}
UA_GH_Toggle(ui) {
    ui.advanced := !ui.advanced
    onHistory := UA_GH_OnHistoryTab(ui)
    for ctl in ui.extra
        ctl.Visible := ui.advanced && !onHistory
    ui.more.Text := ui.advanced ? "Less options" : "More options"
    ui.gui.Show("AutoSize")
}
UA_GH_OnHistoryTab(ui) {
    return ui.HasProp("tabs") && ui.tabs.Visible && ui.tabs.Value = 2
}
UA_GH_AddExtra(ui, ctl) {
    ui.extra[ctl] := true
    ui.issueCtrls.Push(ctl)
    ctl.Visible := false
    return ctl
}
UA_GH_ShowTab(ui, *) {
    if !UA_GH_Current(ui)
        return
    onHistory := ui.tabs.Value = 2
    for ctl in ui.issueCtrls
        ctl.Visible := !onHistory && (!ui.extra.Has(ctl) || ui.advanced)
    for ctl in ui.historyCtrls
        ctl.Visible := onHistory
    ui.gui.Show("AutoSize")
    if onHistory && !ui.historyLoaded
        UA_GH_LoadHistory(ui)
}
UA_GH_AlignHistory(ui) {
    ; The history pane is created after the form, so its relative y is below every
    ; control. Shift the whole group up to the form's top so both panes overlap.
    if !ui.historyCtrls.Length
        return
    ix := 0, iy := 0, iw := 0, ih := 0
    ui.issueCtrls[1].GetPos(&ix, &iy, &iw, &ih)
    hx := 0, hy := 0, hw := 0, hh := 0
    ui.historyCtrls[1].GetPos(&hx, &hy, &hw, &hh)
    dy := iy - hy
    if dy = 0
        return
    for ctl in ui.historyCtrls {
        cx := 0, cy := 0, cw := 0, ch := 0
        ctl.GetPos(&cx, &cy, &cw, &ch)
        ctl.Move(cx, cy + dy, cw, ch)
    }
}
; GitHub requires a completed/not-planned Issue status to go with a closed state, and an
; open status with an open state, so the state selector follows the status choice.
UA_GH_EditStatusChanged(ui) {
    if !UA_GH_Current(ui) || !ui.HasProp("state") || !IsObject(ui.editIssue)
        return
    category := ui.issueStatusCategories.Get(ui.issueStatus.Text, "")
    if category = ""
        return
    closed := (category = "completed" || category = "not_planned" || category = "duplicate")
    ui.state.Choose(closed ? "Closed" : "Open")
}
UA_GH_BeginEdit(ui, issue) {
    if !IsObject(issue) || !(issue is Map)
        return
    ui.editIssue := issue
    ui.originalLabels := UA_GH_CopyList(issue.Get("labels", []))
    ui.originalState := issue.Get("state", "")
    ui.originalIssueStatus := issue.Get("issueStatus", "")
    ui.originalTitle := issue.Get("title", "")
    ui.originalBody := issue.Get("body", "")
    ui.originalStatus := issue.Get("status", "")
    ui.originalRank := issue.Get("rank", "")
    ui.historyUrl := issue.Get("url", "")
    ui.historyLoaded := false
    ui.repo.Enabled := false
    ui.tabs.Visible := true
    ui.gui.Title := "GitHub Quick Issue - Edit #" issue.Get("number", "")
    if ui.ready
        UA_GH_ApplyEdit(ui)
}
; Metadata arrives asynchronously, so the prefill runs after every ApplyMeta.
UA_GH_ApplyEdit(ui) {
    issue := ui.editIssue
    if !IsObject(issue) || !(issue is Map)
        return
    ui.title.Value := ui.originalTitle
    ui.body.Value := ui.originalBody
    ; Choose() adds to a multi-select ListBox, so reset it before prefilling a new target.
    ui.additional.Delete()
    if ui.extras.Length
        ui.additional.Add(ui.extras)
    for label in ui.originalLabels {
        if InStr(StrLower(label), "area:") = 1
            UA_GH_TryChoose(ui.area, label)
        else if RegExMatch(label, "i)^(bug|feature|enhancement|task|initiative|improvement|research|type:.+)$")
            UA_GH_TryChoose(ui.category, label)
        else
            UA_GH_TryChoose(ui.additional, label)
    }
    UA_GH_TryChoose(ui.issueStatus, ui.originalIssueStatus != "" ? ui.originalIssueStatus : "(Default)")
    UA_GH_TryChoose(ui.status, ui.originalStatus != "" ? ui.originalStatus : "(No status)")
    ui.rank.Value := ui.originalRank
    if ui.HasProp("state")
        UA_GH_TryChoose(ui.state, ui.originalState = "closed" ? "Closed" : "Open")
    if UA_GH_OnHistoryTab(ui)
        UA_GH_LoadHistory(ui)
}
UA_GH_TryChoose(control, text) {
    if text = ""
        return false
    try {
        control.Choose(text)
        return true
    } catch
        return false
}
UA_GH_CopyList(items) {
    output := []
    for item in items
        output.Push(item)
    return output
}
UA_GH_ListHas(items, value) {
    for item in items
        if item = value
            return true
    return false
}
; Order-insensitive compare: GitHub returns labels in its own order.
UA_GH_SameLabels(left, right) {
    if left.Length != right.Length
        return false
    for item in left
        if !UA_GH_ListHas(right, item)
            return false
    return true
}
UA_GH_CollectLabels(ui) {
    labels := []
    if ui.area.Text != "General" && ui.area.Text != ""
        labels.Push(ui.area.Text)
    if ui.category.Text != "(No category)" && ui.category.Text != ""
        labels.Push(ui.category.Text)
    selected := ui.additional.Text
    if selected is Array
        for label in selected
            labels.Push(label)
    else if selected != ""
        labels.Push(selected)
    return labels
}
UA_GH_Crlf(text) {
    return StrReplace(StrReplace(text, Chr(13) Chr(10), Chr(10)), Chr(10), Chr(13) Chr(10))
}
UA_GH_Update(ui) {
    global UA_GH_Job
    issue := ui.editIssue
    data := Map("repo", ui.repoName, "number", issue.Get("number", 0), "login", ui.login)
    title := Trim(ui.title.Value)
    if title = "" {
        ui.title.Focus()
        return
    }
    if title != ui.originalTitle
        data["title"] := title
    ; The Edit control returns CRLF while the cached body carries LF, so compare canonically:
    ; otherwise every update resends an untouched description and can revert an edit made
    ; in GitHub since the last refresh.
    if UA_GH_Crlf(ui.body.Value) != UA_GH_Crlf(ui.originalBody)
        data["body"] := ui.body.Value
    labels := UA_GH_CollectLabels(ui)
    if !UA_GH_SameLabels(labels, ui.originalLabels)
        data["labels"] := labels
    stateValue := ui.state.Text = "Closed" ? "closed" : "open"
    if stateValue != ui.originalState
        data["state"] := stateValue
    issueStatusValue := ui.issueStatus.Text = "(Default)" ? "" : ui.issueStatus.Text
    if issueStatusValue != "" && issueStatusValue != ui.originalIssueStatus {
        category := ui.issueStatusCategories.Get(issueStatusValue, "")
        if category = "duplicate" {
            ui.statusLine.Text := "Marking an issue as duplicate must be done in GitHub."
            return
        }
        if category != "" && data.Has("state") {
            closed := (category = "completed" || category = "not_planned")
            if closed != (stateValue = "closed") {
                ui.statusLine.Text := "Issue state must match the selected Issue status."
                return
            }
        }
        data["issueStatus"] := issueStatusValue
    }
    rankText := Trim(ui.rank.Value)
    if rankText != "" && (!RegExMatch(rankText, "^\d+(\.\d+)?$") || Number(rankText) < 1 || Number(rankText) > 5) {
        ui.statusLine.Text := "Rank must be between 1 and 5, or blank to clear."
        return
    }
    statusName := Trim(ui.status.Text)
    if statusName = "(Project default)" || statusName = "(No status)"
        statusName := ""
    if statusName != ui.originalStatus || rankText != Trim(ui.originalRank) {
        if !IsObject(ui.project) || !(ui.project is Map) || ui.project.Get("id", "") = "" {
            ui.statusLine.Text := "Project Status/Rank need the configured Project. Fix Settings before updating."
            return
        }
        data["projectId"] := ui.project["id"]
        data["status"] := statusName
        data["rank"] := rankText
    }
    if data.Count = 3 {
        ui.statusLine.Text := "No changes to update."
        return
    }
    ui.submit.Enabled := false
    ui.statusLine.Text := "Updating GitHub..."
    started := UA_GH_Start("update", data, UA_GH_UpdateDone.Bind(ui), false, "", () => UA_GH_Current(ui))
    if started = 2
        ui.statusLine.Text := "Queued: updating GitHub..."
    else if !started {
        ui.submit.Enabled := true
        ui.statusLine.Text := "Could not start the update. The request queue is full or the module is disabled."
    }
}
UA_GH_UpdateDone(ui, result, request) {
    global UA_GH_UI, UA_GHB_UI
    ok := result.Get("ok", false)
    repo := ui.editIssue ? ui.editIssue.Get("repo", "") : ""
    issueNumber := ui.editIssue ? ui.editIssue.Get("number", 0) : 0
    login := ui.login
    if !ok {
        if UA_GH_Current(ui) {
            ui.submit.Enabled := true
            ui.statusLine.Text := "Update failed: " result.Get("error", "GitHub did not confirm the update.")
            return
        }
        return UA_GH_Notify("Issue update failed: " result.Get("error", ""))
    }
    if UA_GH_Current(ui)
        UA_GH_CloseWindow(ui)
    UA_GH_Notify("GitHub issue updated.")
    if repo != ""
        try FileDelete(UA_GH_HistoryPath(login, repo, issueNumber))
    if IsObject(UA_GHB_UI) && UA_GHB_Current(UA_GHB_UI)
        UA_GHB_Refresh(UA_GHB_UI)
}
UA_GH_HistoryPath(login, repo, issueNumber) {
    return UA_GH_Path("history-" RegExReplace(login "/" repo "/" issueNumber, "[^a-zA-Z0-9_.-]", "_") ".json")
}
UA_GH_LoadHistory(ui, force := false) {
    global UA_GH_BrowseJob
    issue := ui.editIssue
    if !IsObject(issue) || !(issue is Map) || !ui.HasProp("histText")
        return
    repo := issue.Get("repo", ""), issueNumber := issue.Get("number", 0)
    cached := UA_GH_Json(UA_GH_HistoryPath(ui.login, repo, issueNumber))
    if cached.Has("issue") {
        UA_GH_RenderHistory(ui, cached, "Cached history (last fetched UTC: " cached.Get("fetched", "unknown") ").")
        if !force && UA_GH_Fresh(cached)
            return
    }
    ui.histNote.Text := "Loading description and history..."
    started := UA_GH_Start("issue", Map("repo", repo, "number", issueNumber),
        UA_GH_HistoryDone.Bind(ui, repo, issueNumber, ui.login), false, "", () => UA_GH_Current(ui))
    if started {
        ui.historyPending := true
        ui.histRefresh.Enabled := false
        if started = 2
            ui.histNote.Text := "Queued: loading description and history..."
    } else
        ui.histNote.Text := "History queue is full; try Refresh history shortly."
}
UA_GH_HistoryDone(ui, repo, issueNumber, login, result, request) {
    ui.historyPending := false
    if ui.HasProp("histRefresh")
        ui.histRefresh.Enabled := true
    if !UA_GH_Current(ui)
        return
    if result.Get("ok", false) {
        result["fetched"] := A_NowUTC
        try UA_GH_Save(UA_GH_HistoryPath(login, repo, issueNumber), result)
        catch as err
            UA_Diag_Record("GitHub Quick Issue", "Save issue history cache", err)
        UA_GH_RenderHistory(ui, result, "Live from GitHub (UTC: " FormatTime(, "yyyy-MM-dd HH:mm:ss") ").")
        return
    }
    cached := UA_GH_Json(UA_GH_HistoryPath(login, repo, issueNumber))
    if cached.Has("issue")
        UA_GH_RenderHistory(ui, cached, "History refresh failed; showing cached data. " result.Get("error", ""))
    else
        ui.histNote.Text := "History unavailable: " result.Get("error", "")
}
UA_GH_RenderHistory(ui, data, note) {
    if !ui.HasProp("histText")
        return
    issue := data.Get("issue", 0)
    if IsObject(issue) && (issue is Map) && issue.Get("url", "") != ""
        ui.historyUrl := issue["url"]
    historyText := UA_GH_FormatHistory(data.Get("comments", []), data.Get("events", []))
    ui.histText.Value := historyText = "" ? "(No comments or history events yet.)" : historyText
    ui.histNote.Text := note
    ui.historyLoaded := true
}
UA_GH_HistoryOpen(ui, *) {
    url := ui.historyUrl != "" ? ui.historyUrl : (IsObject(ui.editIssue) ? ui.editIssue.Get("url", "") : "")
    if RegExMatch(url, "^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/issues/\d+$")
        Run(url)
}
UA_GH_HistoryCopy(ui, *) {
    url := ui.historyUrl != "" ? ui.historyUrl : (IsObject(ui.editIssue) ? ui.editIssue.Get("url", "") : "")
    if url != "" {
        A_Clipboard := url
        UA_GH_Notify("Issue link copied.")
    }
}
UA_GH_FormatHistory(comments, events) {
    entries := []
    for comment in comments {
        if !IsObject(comment)
            continue
        created := comment.Get("created", "")
        author := comment.Get("author", "")
        entries.Push({created: created, text: "[" created "] " (author = "" ? "unknown" : author) " commented:" Chr(10) comment.Get("body", "")})
    }
    for ev in events {
        if !IsObject(ev)
            continue
        created := ev.Get("created", "")
        actor := ev.Get("actor", "")
        eventName := ev.Get("event", "")
        detail := ""
        switch eventName {
            case "labeled":
                detail := "added label " ev.Get("label", "")
            case "unlabeled":
                detail := "removed label " ev.Get("label", "")
            case "closed":
                reason := ev.Get("stateReason", "")
                detail := "closed this issue" (reason != "" ? " (" reason ")" : "")
            case "reopened":
                detail := "reopened this issue"
            case "assigned":
                detail := "assigned " ev.Get("assignee", "")
            case "unassigned":
                detail := "unassigned " ev.Get("assignee", "")
            case "milestoned":
                detail := "added to milestone " ev.Get("milestone", "")
            case "demilestoned":
                detail := "removed from milestone " ev.Get("milestone", "")
            case "renamed":
                detail := 'renamed title: "' ev.Get("from", "") '" -> "' ev.Get("to", "") '"'
            case "locked":
                detail := "locked this issue"
            case "unlocked":
                detail := "unlocked this issue"
            case "referenced":
                commitId := ev.Get("commitId", "")
                detail := "referenced this issue" (commitId != "" ? " in commit " SubStr(commitId, 1, 10) : "")
            case "committed":
                detail := "added commit " SubStr(ev.Get("commitId", ""), 1, 10)
            case "cross-referenced":
                sourceTitle := ev.Get("sourceTitle", "")
                detail := "referenced from " ev.Get("sourceUrl", "") (sourceTitle != "" ? " (" sourceTitle ")" : "")
            case "mentioned":
                detail := "mentioned this issue"
            default:
                detail := StrReplace(eventName, "_", " ")
        }
        entries.Push({created: created, text: "[" created "] " (actor = "" ? "someone" : actor) " " detail})
    }
    n := entries.Length
    loop n - 1 {
        i := A_Index
        val := entries[i + 1]
        j := i
        while (j >= 1 && StrCompare(entries[j].created, val.created) > 0) {
            entries[j + 1] := entries[j]
            j--
        }
        entries[j + 1] := val
    }
    text := ""
    for entry in entries
        text .= (text = "" ? "" : "`r`n`r`n") entry.text
    return text
}
UA_GH_Refresh(ui, *) {
    global UA_GH_Job
    if !UA_GH_Current(ui) || IsObject(UA_GH_Job)
        return
    ; Keep cached selections usable if the network is unavailable.
    ui.submit.Enabled := false
    ui.statusLine.Text := "Refreshing repositories..."
    UA_GH_Start("repositories", Map(), UA_GH_ReposDone.Bind(ui))
}
UA_GH_ReposDone(ui, result, request) {
    if result.Get("ok", false) {
        result["fetched"] := A_NowUTC
        UA_GH_Save(UA_GH_Path("repositories.json"), result)
    }
    if !UA_GH_Current(ui) {
        UA_GH_ResumeCurrent()
        return
    }
    if !result.Get("ok", false) {
        ui.statusLine.Text := result.Get("error", "GitHub unavailable.") (ui.ready ? " Cached metadata: capture will be saved locally if offline." : " Use Settings to install/authenticate.")
        ui.submit.Enabled := ui.ready
        return
    }
    UA_GH_ShowRepos(ui, result, true)
}
UA_GH_ShowRepos(ui, data, force := false) {
    ui.login := data["login"]
    repos := UA_GH_CopyList(UA_GH_RepoList(data))
    target := IsObject(ui.editIssue) ? ui.editIssue.Get("repo", "") : ""
    ; An edited issue must stay selectable even when the shortlist hides its repository.
    if target != "" && !UA_GH_ListHas(repos, target)
        repos.Push(target)
    previous := target != "" ? target : (ui.repoName != "" ? ui.repoName : UA_GH_Read("LastRepo", "", "Last"))
    choices := UA_GH_RepoChoices(repos)
    ui.repoIds := choices.ids
    selectedName := ""
    for index, fullName in ui.repoIds {
        if fullName = previous {
            selectedName := choices.names[index]
            break
        }
    }
    UA_GH_Fill(ui.repo, choices.names, selectedName)
    if target != ""
        ui.repo.Enabled := false
    if ui.repoIds.Length
        UA_GH_SelectRepo(ui, force)
    else {
        ui.repoName := ""
        ui.ready := false
        ui.submit.Enabled := false
        UA_GH_Fill(ui.area, [])
        UA_GH_Fill(ui.category, [])
        ui.statusLine.Text := "No matching repositories. Check your account or shortlist in Settings."
    }
}
UA_GH_SelectRepo(ui, force := false) {
    global UA_GH_Job
    if !UA_GH_Current(ui)
        return
    ui.ready := false
    ui.submit.Enabled := false
    ; DDL retains native type-to-select, arrow keys and Alt+Down.
    selectedIndex := ui.repo.Value
    ui.repoName := selectedIndex > 0 && selectedIndex <= ui.repoIds.Length ? ui.repoIds[selectedIndex] : ""
    if ui.repoName = ""
        return
    cached := UA_GH_Json(UA_GH_MetaPath(ui.repoName, ui.login))
    if cached.Has("labels") && cached.Get("projectKey", "") = UA_GH_ProjectKey()
        UA_GH_ApplyMeta(ui, cached)
    if !force && ui.ready && UA_GH_Fresh(cached, 60) && cached.Has("planningStatuses")
        return
    ui.statusLine.Text := "Loading labels and Project fields..."
    started := UA_GH_Start("metadata", Map("repo", ui.repoName),
        UA_GH_MetaDone.Bind(ui, ui.repoName, ui.login, UA_GH_ProjectKey()), false, "", () => UA_GH_Current(ui))
    if started = 2
        ui.statusLine.Text := "Queued: loading labels and Project fields..."
    else if !started
        ui.statusLine.Text := "Request queue is full. Try Refresh in a moment."
}
UA_GH_MetaDone(ui, repo, login, projectKey, result, request) {
    if result.Get("ok", false) {
        result["fetched"] := A_NowUTC
        result["projectKey"] := projectKey
        UA_GH_Save(UA_GH_MetaPath(repo, result["login"]), result)
    }
    if !UA_GH_Current(ui) {
        UA_GH_ResumeCurrent()
        return
    }
    if ui.repoName != repo || UA_GH_ProjectKey() != projectKey {
        UA_GH_SelectRepo(ui)
        return
    }
    if !result.Get("ok", false) {
        ui.statusLine.Text := result.Get("error", "Metadata unavailable.") " Cached selections may be stale."
        ui.submit.Enabled := ui.ready
        return
    }
    if result["login"] != login {
        UA_GH_Refresh(ui)
        return
    }
    UA_GH_ApplyMeta(ui, result)
}
UA_GH_ResumeCurrent() {
    global UA_GH_Job, UA_GH_UI, UA_GH_EDIT_UI
    if IsObject(UA_GH_Job)
        return
    for slot in [UA_GH_UI, UA_GH_EDIT_UI] {
        if !IsObject(slot) || !UA_GH_Current(slot)
            continue
        if !slot.repoIds.Length
            UA_GH_Refresh(slot)
        else if !slot.ready
            UA_GH_SelectRepo(slot)
    }
}
; True when the window holds input that GitHub has not received: a typed draft in
; capture mode, or any field differing from the issue in edit mode.
UA_GH_HasUnsent(ui) {
    if !IsObject(ui)
        return false
    if !IsObject(ui.editIssue)
        return Trim(ui.title.Value) != "" || Trim(ui.body.Value) != ""
    if Trim(ui.title.Value) != Trim(ui.originalTitle)
        return true
    if UA_GH_Crlf(ui.body.Value) != UA_GH_Crlf(ui.originalBody)
        return true
    if !UA_GH_SameLabels(UA_GH_CollectLabels(ui), ui.originalLabels)
        return true
    if (ui.state.Text = "Closed" ? "closed" : "open") != ui.originalState
        return true
    if (ui.issueStatus.Text = "(Default)" ? "" : ui.issueStatus.Text) != ui.originalIssueStatus
        return true
    statusName := Trim(ui.status.Text)
    if statusName = "(Project default)" || statusName = "(No status)"
        statusName := ""
    if statusName != ui.originalStatus
        return true
    return Trim(ui.rank.Value) != Trim(ui.originalRank)
}
UA_GH_ApplyMeta(ui, data) {
    sameRepo := ui.appliedRepo = ui.repoName
    sameProject := sameRepo && ui.appliedProject = UA_GH_ProjectKey()
    oldArea := sameRepo ? ui.area.Text : ""
    oldCategory := sameRepo ? ui.category.Text : ""
    oldStatus := sameProject ? ui.status.Text : ""
    oldRank := sameProject ? ui.rank.Value : ""
    oldIssueStatus := sameRepo && ui.issueStatus.Value ? ui.issueStatus.Text : ""
    ui.labels := data.Get("labels", [])
    ui.project := data.Get("project", 0)
    areas := ["General"], categories := ["(No category)"], extras := []
    for label in ui.labels {
        if InStr(StrLower(label), "area:") = 1
            areas.Push(label)
        else if RegExMatch(label, "i)^(bug|feature|enhancement|task|initiative|improvement|research|type:.+)$")
            categories.Push(label)
        else
            extras.Push(label)
    }
    last := ui.repoName
    UA_GH_Fill(ui.area, areas, sameRepo ? oldArea : UA_GH_Read(last "_area", "General", "Last"))
    UA_GH_Fill(ui.category, categories, sameRepo ? oldCategory : UA_GH_Read(last "_category", "bug", "Last"))
    issueStatusChoices := ["(Default)"]
    ui.issueStatusCategories := Map()
    for option in data.Get("planningStatuses", []) {
        if !IsObject(option) || !option.Has("name") || option.Get("name", "") = ""
            continue
        category := option.Get("category", "")
        ui.issueStatusCategories[option["name"]] := category
        if category = "completed" || category = "not_planned" || category = "duplicate"
            continue
        issueStatusChoices.Push(option["name"])
    }
    editing := IsObject(ui.editIssue)
    if editing && ui.originalIssueStatus != "" && !UA_GH_ListHas(issueStatusChoices, ui.originalIssueStatus) {
        if ui.issueStatusCategories.Get(ui.originalIssueStatus, "") != "duplicate"
            issueStatusChoices.Push(ui.originalIssueStatus)
    }
    UA_GH_Fill(ui.issueStatus, issueStatusChoices,
        sameRepo ? oldIssueStatus : UA_GH_Read(last "_issueStatus", "", "Last"))
    ui.issueStatus.Enabled := issueStatusChoices.Length > 1
    ui.additional.Delete()
    ui.extras := extras
    if extras.Length
        ui.additional.Add(extras)
    statuses := editing ? ["(Project default)", "(No status)"] : ["(Project default)"]
    if ui.project is Map
        for option in ui.project.Get("statuses", [])
            statuses.Push(option["name"])
    UA_GH_Fill(ui.status, statuses, sameProject ? oldStatus : UA_GH_Read("DefaultStatus", "Backlog"))
    ui.rank.Value := (ui.project is Map && ui.project.Get("rankId", "") != "") ? (sameProject ? oldRank : UA_GH_Read("DefaultRank", "3")) : ""
    ui.appliedRepo := ui.repoName
    ui.appliedProject := UA_GH_ProjectKey()
    ui.status.Enabled := (ui.project is Map && ui.project.Get("statuses", []).Length > 0)
    ui.rank.Enabled := ui.project is Map && ui.project.Get("rankId", "") != ""
    ui.ready := true
    ui.submit.Enabled := true
    projectError := data.Get("projectError", "")
    ui.statusLine.Text := projectError != "" ? "Project unavailable: " projectError " Fix Settings before submitting." : (ui.project is Map ? "Project: " ui.project.Get("title", "") : "Repository issue (no Project). Issue status is saved directly on the issue.")
    if editing {
        ; Label, state and Issue status updates do not need the Project, so a Project
        ; failure must not block the update; UA_GH_Update guards the Project fields.
        UA_GH_ApplyEdit(ui)
        return
    }
    if projectError != "" && UA_GH_Read("ProjectNumber") != ""
        ui.ready := false, ui.submit.Enabled := false
}
UA_GH_Submit(ui, *) {
    global UA_GH_Job
    if !UA_GH_Current(ui) || !ui.ready
        return
    if IsObject(ui.editIssue)
        return UA_GH_Update(ui)
    if IsObject(UA_GH_Job) {
        ; A capture POST is deliberately never queued or replayed, so explain the refusal
        ; instead of leaving the button looking dead while a write slot is held.
        ui.statusLine.Text := "Another GitHub request is still running. Try again once it clears."
        return
    }
    title := Trim(ui.title.Value)
    if title = "" {
        ui.title.Focus()
        return
    }
    rank := Trim(ui.rank.Value)
    if rank != "" && (!RegExMatch(rank, "^\d+(\.\d+)?$") || Number(rank) < 1 || Number(rank) > 5) {
        ui.statusLine.Text := "Rank must be between 1 and 5."
        return
    }
    labels := UA_GH_CollectLabels(ui)
    status := ui.status.Text = "(Project default)" ? "" : ui.status.Text
    issueStatus := ui.issueStatus.Text = "(Default)" ? "" : ui.issueStatus.Text
    data := Map("repo", ui.repoName, "login", ui.login, "title", title, "body", ui.body.Value,
        "labels", labels, "status", status, "rank", rank, "issueStatus", issueStatus)
    UA_GH_Write("LastRepo", ui.repoName, "Last")
    UA_GH_Write(ui.repoName "_area", ui.area.Text, "Last")
    UA_GH_Write(ui.repoName "_category", ui.category.Text, "Last")
    UA_GH_Write(ui.repoName "_issueStatus", ui.issueStatus.Text, "Last")
    ui.submit.Enabled := false
    ui.repo.Enabled := false
    ui.statusLine.Text := "Submitting... a local recovery copy is saved first."
    if !UA_GH_Start("submit", data, UA_GH_SubmitDone.Bind(ui), true) {
        ; A launch failure reports itself through the callback, which also closes the
        ; window; any other refusal leaves the draft on screen for a corrected retry.
        if UA_GH_Current(ui) {
            ui.submit.Enabled := ui.ready
            ui.repo.Enabled := true
            ui.statusLine.Text := "Not sent: the module is disabled or the write slot was taken."
        }
        return
    }
    ; The recovery copy is on disk and the bridge owns the POST, so there is no draft
    ; left to protect: close now and let the receipt report the outcome in the background.
    UA_GH_Notify("Sending to GitHub in the background: " title)
    UA_GH_CloseWindow(ui)
}
UA_GH_SubmitDone(ui, result, request) {
    url := result.Get("url", "")
    if url != ""
        UA_GHB_IssueCreated(request)
    if result.Get("ok", false) {
        if UA_GH_Current(ui) {
            ; A replayed Outbox submit can still own a window; a capture submit closes
            ; itself as soon as the request file and bridge exist.
            UA_GH_CloseWindow(ui)
        }
        UA_GH_Notify("GitHub issue created: #" result.Get("number", "") " - " url)
        return
    }
    message := url != "" ? "Issue created: " url Chr(10) "Project update failed; do not create it again." : "Not confirmed. Draft saved; check GitHub before retrying."
    message .= Chr(10) result.Get("error", "") Chr(10) request
    if UA_GH_Current(ui) {
        ; Prevent an accidental duplicate after a possibly successful POST.
        UA_GH_CloseWindow(ui)
    }
    if UA_ModuleEnabled("GitHub Quick Issue", false)
        MsgBox(message, "GitHub Quick Issue")
}
; Escape hatch for the removed Full refresh checkbox: clear every cached GitHub read so the
; next request refetches. Only cache files are touched; the Outbox subfolder keeps its
; durable receipts, and nothing is sent to GitHub.
UA_GH_ForceReload(*) {
    global UA_GH_Dir, UA_GH_UI, UA_GH_EDIT_UI, UA_GHB_UI, UA_GH_Job, UA_GH_BrowseJob, UA_GH_ReadQueue, UA_GH_WriteQueue
    if !UA_ModuleEnabled("GitHub Quick Issue", false)
        return UA_GH_Notify("Enable GitHub Quick Issue from Tray > Modules.")
    ; A worker writes its result into this folder; deleting it mid-run loses that response,
    ; and queued work would immediately repopulate the caches.
    if IsObject(UA_GH_Job) || IsObject(UA_GH_BrowseJob) || UA_GH_ReadQueue.Length || UA_GH_WriteQueue.Length
        return UA_GH_Notify("A GitHub request is running or queued. Try again once it clears.")
    prompt := "Clear all cached GitHub data: issue lists, descriptions and history, per-repository labels and Project fields, and the repository list?"
    prompt .= Chr(10) Chr(10) "Nothing is sent to GitHub and no receipt is deleted, but the next request refetches everything and will take longer than usual."
    if MsgBox(prompt, "GitHub Quick Issue", "YesNo Icon?") != "Yes"
        return
    removed := 0
    Loop Files UA_GH_Dir "\*" {
        if !InStr(StrLower(A_LoopFileName), ".json")
            continue
        try {
            FileDelete(A_LoopFileFullPath)
            removed++
        } catch as err
            UA_Diag_Record("GitHub Quick Issue", "Clear cache", err)
    }
    if IsObject(UA_GHB_UI) && UA_GHB_Current(UA_GHB_UI)
        UA_GHB_Refresh(UA_GHB_UI)
    for slot in [UA_GH_UI, UA_GH_EDIT_UI] {
        if !IsObject(slot) || !UA_GH_Current(slot)
            continue
        slot.ready := false
        slot.submit.Enabled := false
        UA_GH_Refresh(slot)
    }
    return UA_GH_Notify(removed " cached file(s) cleared.")
}
UA_GH_OpenOutbox(*) {
    folder := UA_GH_Path("Outbox")
    if !DirExist(folder)
        DirCreate(folder)
    Run('explorer.exe "' folder '"')
}
UA_GH_Retry(*) {
    global UA_GH_UI, UA_GH_Job
    if !UA_ModuleEnabled("GitHub Quick Issue", false) || IsObject(UA_GH_Job)
        return
    folder := UA_GH_Path("Outbox")
    if !DirExist(folder)
        DirCreate(folder)
    path := FileSelect(1, folder, "Select saved request", "JSON (*.request.json)")
    if path = ""
        return
    SplitPath(path, , &parent)
    if parent != folder || !RegExMatch(path, "\.request\.json$")
        return MsgBox("Choose a request from the GitHub Issue Outbox.")
    result := UA_GH_Json(StrReplace(path, ".request.json", ".result.json"))
    if result.Get("stage", "") != "not_created"
        return MsgBox("The previous POST may have succeeded. Check the receipt and GitHub; automatic retry is blocked.")
    data := UA_GH_Json(path)
    if data.Get("command", "") != "submit"
        return
    if MsgBox("Retry this saved issue?" Chr(10) data.Get("repo", "") Chr(10) data.Get("title", ""), "GitHub Quick Issue", "YesNo") != "Yes"
        return
    UA_GH_Start("submit", data, UA_GH_SubmitDone.Bind(UA_GH_UI), true, path)
}
UA_GH_Settings(*) {
    g := Gui("+AlwaysOnTop", "GitHub Quick Issue Settings")
    Theme.ApplyWindow(g)
    inputColors := " c" Theme.Get("TextPrimary") " Background" Theme.Get("Input")
    g.Add("Text", "xm w480", "GitHub CLI must be installed and authenticated.")
    install := g.Add("Button", "xm y+8 w140", "Install GitHub CLI")
    auth := g.Add("Button", "x+8 yp w140", "Authenticate")
    scope := g.Add("Button", "x+8 yp w184", "Authorize Project scope")
    install.OnEvent("Click", (*) => Run("https://cli.github.com/"))
    auth.OnEvent("Click", (*) => Run(A_ComSpec ' /k gh auth login --hostname github.com'))
    scope.OnEvent("Click", (*) => Run(A_ComSpec ' /k gh auth refresh --hostname github.com -s project'))
    g.Add("Text", "xm y+12 w480", "Repository shortlist (comma-separated; repo name or owner/repo; blank = all)")
    repos := g.Add("Edit", "xm y+4 w480" inputColors, UA_GH_Read("Repositories"))
    g.Add("Text", "xm y+10 w230", "Project owner (@me or organization)")
    g.Add("Text", "x+10 yp w240", "Project number (blank = auto-detect)")
    owner := g.Add("Edit", "xm y+4 w230" inputColors, UA_GH_Read("ProjectOwner", "@me"))
    projectNumberEdit := g.Add("Edit", "x+10 yp w240" inputColors, UA_GH_Read("ProjectNumber"))
    g.Add("Text", "xm y+10 w230", "Default Status")
    g.Add("Text", "x+10 yp w240", "Default Rank")
    status := g.Add("Edit", "xm y+4 w230" inputColors, UA_GH_Read("DefaultStatus", "Backlog"))
    rank := g.Add("Edit", "x+10 yp w240" inputColors, UA_GH_Read("DefaultRank", "3"))
    outbox := g.Add("Button", "xm y+12 w145", "Open outbox")
    retry := g.Add("Button", "x+8 yp w145", "Retry safe draft")
    save := g.Add("Button", "x+8 yp w174 Default", "Save")
    force := g.Add("Button", "xm y+10 w145", "Force reload")
    g.Add("Text", "x+10 yp w320 h20", "Clears cached GitHub data and refetches; nothing is sent.")
    outbox.OnEvent("Click", UA_GH_OpenOutbox)
    retry.OnEvent("Click", UA_GH_Retry)
    force.OnEvent("Click", (*) => UA_GH_ForceReload())
    save.OnEvent("Click", (*) => UA_GH_SaveSettings(g, repos.Value, owner.Value, projectNumberEdit.Value, status.Value, rank.Value))
    g.OnEvent("Close", (*) => g.Destroy())
    g.OnEvent("Escape", (*) => g.Destroy())
    g.Show("AutoSize")
    Theme.ApplyControls(g)
}
UA_GH_SaveSettings(g, repos, owner, projectNumber, status, rank) {
    global UA_GH_UI, UA_GH_EDIT_UI, UA_GH_Job
    owner := Trim(owner), projectNumber := Trim(projectNumber), rank := Trim(rank)
    if projectNumber != "" && (!RegExMatch(projectNumber, "^[1-9][0-9]*$") || !RegExMatch(owner, "i)^(?:@me|[a-z0-9-]+)$"))
        return MsgBox("Enter a valid Project owner and number.")
    if rank != "" && (!RegExMatch(rank, "^\d+(\.\d+)?$") || Number(rank) < 1 || Number(rank) > 5)
        return MsgBox("Default Rank must be between 1 and 5, or blank.")
    for key, value in Map("Repositories", repos, "ProjectOwner", owner, "ProjectNumber", projectNumber, "DefaultStatus", status, "DefaultRank", rank)
        UA_GH_Write(key, value)
    g.Destroy()
    UA_GHB_ConfigChanged()
    for slot in [UA_GH_UI, UA_GH_EDIT_UI] {
        if !IsObject(slot)
            continue
        if IsObject(UA_GH_Job) {
            slot.ready := false
            slot.submit.Enabled := false
            slot.statusLine.Text := "Settings saved. Refresh after the current request finishes."
        } else
            UA_GH_Refresh(slot)
    }
}
