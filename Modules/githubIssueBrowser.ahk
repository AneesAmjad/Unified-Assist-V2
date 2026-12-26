; GitHub Issue Browser belongs to the optional GitHub Quick Issue module.
; It shares CLI, configuration and theme, but uses an independent read-only job slot.
global UA_GHB_UI := 0

UA_GHB_Current(ui) {
    global UA_GHB_UI
    return IsObject(UA_GHB_UI) && UA_GHB_UI = ui && UA_ModuleEnabled("GitHub Quick Issue", false)
}
UA_GHB_Cache(login) => UA_GH_Path("issues-" RegExReplace(login, "[^a-zA-Z0-9_.-]", "_") ".json")
UA_GHB_Scope() => UA_GH_ProjectKey() "|" Trim(UA_GH_Read("Repositories"))
UA_GHB_ColumnNames() => ["#", "Issue", "Repository", "Labels", "State", "Issue status", "Project status", "Rank", "Created", "Updated", "URL", "Local"]
UA_GHB_LoadColumnVisibility() {
    names := UA_GHB_ColumnNames()
    visible := []
    loop names.Length
        visible.Push(true)
    raw := Trim(UA_GH_Read("HiddenColumns", "", "Browser"))
    if raw = ""
        return visible
    hidden := Map()
    for name in StrSplit(raw, ",")
        hidden[Trim(name)] := true
    shown := 0
    for index, name in names {
        if hidden.Has(name)
            visible[index] := false
        else
            shown++
    }
    if !shown
        visible[2] := true
    return visible
}
UA_GHB_SaveColumnVisibility(ui) {
    hidden := []
    for index, name in UA_GHB_ColumnNames()
        if !ui.colVisible[index]
            hidden.Push(name)
    text := ""
    for name in hidden
        text .= (text = "" ? "" : ",") name
    try UA_GH_Write("HiddenColumns", text, "Browser")
}
UA_GHB_ShowViewMenu(ui, *) {
    if !UA_GHB_Current(ui)
        return
    names := UA_GHB_ColumnNames()
    m := Menu()
    for index, name in names
        m.Add(name, UA_GHB_ToggleColumn.Bind(ui, index))
    for index, name in names
        if ui.colVisible[index]
            m.Check(name)
    m.Add()
    m.Add("Show all columns", UA_GHB_ShowAllColumns.Bind(ui))
    m.Show()
}
UA_GHB_ToggleColumn(ui, index, *) {
    if !UA_GHB_Current(ui)
        return
    if ui.colVisible[index] {
        shown := 0
        ; v2 gives the value, not the index, when a single loop variable is used.
        for visible in ui.colVisible
            if visible
                shown++
        if shown <= 1 {
            ui.note := "Keep at least one column visible."
            UA_GHB_RenderMessage(ui)
            return
        }
    }
    ui.colVisible[index] := !ui.colVisible[index]
    UA_GHB_ApplyColumns(ui)
    UA_GHB_SaveColumnVisibility(ui)
    UA_GHB_RenderMessage(ui)
}
UA_GHB_ShowAllColumns(ui, *) {
    if !UA_GHB_Current(ui)
        return
    for index, visible in ui.colVisible
        ui.colVisible[index] := true
    UA_GHB_ApplyColumns(ui)
    UA_GHB_SaveColumnVisibility(ui)
    UA_GHB_RenderMessage(ui)
}
UA_GHB_ApplyColumns(ui) {
    ; Widths come from the live control and the stored baselines, never from the
    ; creation-time layout snapshot: a window whose snapshot is missing used to tick the
    ; menu and save the setting while leaving every column exactly where it was.
    x := 0, y := 0, w := 0, h := 0
    ui.lv.GetPos(&x, &y, &w, &h)
    ui.lv.Opt("-Redraw")
    try
        UA_GHB_ResizeColumns(ui, w)
    finally
        ui.lv.Opt("+Redraw")
    UA_GHB_VerifyColumns(ui)
}
; A zero width is the only way to hide a ListView column, so report when the control
; leaves a hidden column expanded instead of making the menu look dead.
UA_GHB_VerifyColumns(ui) {
    stuck := ""
    for index, name in UA_GHB_ColumnNames() {
        if ui.colVisible[index]
            continue
        width := 0
        try width := ui.lv.GetColWidth(index, false)
        if width > 0
            stuck .= (stuck = "" ? "" : ", ") name " " width "px"
    }
    if stuck = ""
        return
    ui.note := "Windows kept hidden columns expanded: " stuck
    UA_Diag_Record("GitHub Quick Issue", "Hide column ignored (AutoHotkey " A_AhkVersion ")", ui.note)
}
; Width the fixed baselines leave over for the URL column, measured from the shown control
; so it follows this machine's DPI instead of a hard-coded remainder.
UA_GHB_UrlCol(ui) {
    x := 0, y := 0, w := 0, h := 0
    ui.lv.GetPos(&x, &y, &w, &h)
    declared := 0
    for colWidth in ui.lvCols
        declared += colWidth
    return Max(w - 18 - declared, 120)
}
UA_GHB_Close(*) {
    global UA_GHB_UI
    if IsObject(UA_GHB_UI) {
        oldUi := UA_GHB_UI
        UA_GHB_UI := 0
        oldUi.gui.Destroy()
    }
}
UA_GHB_Show(*) {
    global UA_GHB_UI
    if !UA_ModuleEnabled("GitHub Quick Issue", false)
        return UA_GH_Notify("Enable GitHub Quick Issue from Tray > Modules.")
    if IsObject(UA_GHB_UI) {
        UA_GHB_UI.gui.Show()
        UA_GHB_UI.search.Focus()
        return
    }
    g := Gui("+Resize +MinSize760x560", "GitHub Issue Browser")
    Theme.ApplyWindow(g)
    g.MarginX := 12, g.MarginY := 12
    ui := {gui:g, data:Map(), byUrl:Map(), repoIds:[], repoNames:Map(), localIndex:Map(), login:"", scope:UA_GHB_Scope(), note:"No cached issues yet.", rendering:false, projectInfo:0}
    UA_GHB_UI := ui
    inputColors := " c" Theme.Get("TextPrimary") " Background" Theme.Get("Input")
    ui.searchLabel := g.Add("Text", "xm w409", "Search title, number, description or label")
    ui.search := g.Add("Edit", "xm y+4 w409" inputColors)
    ui.refresh := g.Add("Button", "x+8 yp w100", "Refresh")
    ui.create := g.Add("Button", "x+8 yp w165", "New issue")
    ui.settings := g.Add("Button", "x+8 yp w100", "Settings")
    ui.view := g.Add("Button", "x+8 yp w70", "View")
    ui.repoLabel := g.Add("Text", "xm y+10 w180", "Repository")
    ui.stateLabel := g.Add("Text", "x+8 yp w105", "Issue state")
    ui.issueStatusLabel := g.Add("Text", "x+8 yp w170", "Issue status")
    ui.labelLabel := g.Add("Text", "x+8 yp w210", "Label / subsystem")
    ui.statusLabel := g.Add("Text", "x+8 yp w267", "Project status")
    ui.repo := g.Add("DropDownList", "xm y+4 w180" inputColors, ["All repositories"])
    ui.state := g.Add("DropDownList", "x+8 yp w105" inputColors, ["Open", "Closed", "All states"])
    ui.issueStatus := g.Add("DropDownList", "x+8 yp w170" inputColors, ["All issue statuses"])
    ui.labelFilter := g.Add("DropDownList", "x+8 yp w210" inputColors, ["All labels"])
    ui.projectStatus := g.Add("DropDownList", "x+8 yp w267" inputColors, ["All statuses"])
    for ctl in [ui.repo, ui.state, ui.issueStatus, ui.labelFilter, ui.projectStatus]
        ctl.Choose(1)
    ui.lv := g.Add("ListView", "xm y+10 w964 r15 -Multi", UA_GHB_ColumnNames())
    ui.lvCols := [45, 220, 105, 105, 55, 95, 85, 45, 95, 95, 0, 95]
    ui.colVisible := UA_GHB_LoadColumnVisibility()
    for col, colWidth in ui.lvCols
        ui.lv.ModifyCol(col, ui.colVisible[col] ? colWidth : 0)
    ui.lv.ModifyCol(1, "Integer")
    ui.lv.ModifyCol(8, "Float")
    ui.detail := g.Add("Edit", "xm y+10 w964 r10 ReadOnly Multi +Wrap +VScroll" inputColors)
    ui.message := g.Add("Text", "xm y+8 w964 h48", ui.note)
    ui.search.OnEvent("Change", (*) => UA_GHB_Render(ui))
    for ctl in [ui.repo, ui.state, ui.issueStatus, ui.labelFilter, ui.projectStatus]
        ctl.OnEvent("Change", (*) => UA_GHB_Render(ui))
    ui.lv.OnEvent("ItemSelect", (*) => UA_GHB_Preview(ui))
    ui.lv.OnEvent("DoubleClick", (ctrl, row) => UA_GH_Show(UA_GHB_SelectedIssue(ui, row)))
    ui.lv.OnEvent("ContextMenu", (ctrl, item, isRight, x, y) => UA_GHB_RowContextMenu(ui, ctrl, item, isRight, x, y))
    ui.refresh.OnEvent("Click", (*) => UA_GHB_Refresh(ui))
    ui.create.OnEvent("Click", (*) => UA_GH_Show())
    ui.settings.OnEvent("Click", UA_GH_Settings)
    ui.view.OnEvent("Click", (*) => UA_GHB_ShowViewMenu(ui))
    g.OnEvent("Close", UA_GHB_Close)
    g.OnEvent("Escape", UA_GHB_Close)
    g.OnEvent("Size", (guiObj, minMax, width, height) => UA_GHB_Resize(ui, minMax, width, height))
    g.Show("AutoSize")
    Theme.ApplyControls(g)
    ui.urlCol := UA_GHB_UrlCol(ui)
    ; Apply the saved visibility before measuring, so a stored hidden set is honoured on
    ; the first paint and never depends on the layout snapshot.
    UA_GHB_ApplyColumns(ui)
    ui.layout := UA_GHB_Measure(ui)
    ui.search.Focus()
    repoCache := UA_GH_Json(UA_GH_Path("repositories.json"))
    accountCache := UA_GH_Json(UA_GH_Path("browser-account.json"))
    ui.login := accountCache.Get("login", repoCache.Get("login", ""))
    if repoCache.Has("login") && UA_GH_Fresh(repoCache, 60)
        ui.login := repoCache["login"]
    if ui.login != "" {
        cached := UA_GH_Json(UA_GHB_Cache(ui.login))
        if cached.Get("scope", "") = ui.scope && cached.Has("issues") && cached.Get("schema", 0) = 2 {
            UA_GHB_Apply(ui, cached, "Cached data (last refresh UTC: " cached.Get("fetched", "unknown") ").")
            if UA_GH_Fresh(cached) && !cached.Get("partial", false)
                return
        }
    }
    UA_GHB_Refresh(ui)
}
UA_GHB_Measure(ui) {
    layout := { margin: 0 }
    ; v2 enumerates plain objects only through OwnProps().
    for name, ctl in ui.OwnProps()
        if IsObject(ctl) && ctl.HasProp("GetPos") {
            x := 0, y := 0, w := 0, h := 0
            ctl.GetPos(&x, &y, &w, &h)
            layout.DefineProp(name, { Value: { x: x, y: y, w: w, h: h } })
        }
    layout.margin := layout.lv.x
    return layout
}
UA_GHB_Resize(ui, minMax, width, height) {
    if !UA_GHB_Current(ui) || minMax = -1 || !ui.HasProp("layout") || !IsObject(ui.layout)
        return
    b := ui.layout
    m := b.margin
    cw := Max(width - 2 * m, 100)
    gap := 8
    ; Top search row: label spans full width, edit stretches, buttons anchor right.
    ui.searchLabel.Move(m, b.searchLabel.y, cw)
    fixedBtns := b.refresh.w + b.create.w + b.settings.w + b.view.w + gap * 4
    searchW := Max(cw - fixedBtns, 120)
    ui.search.Move(m, b.search.y, searchW)
    btnX := m + searchW + gap
    for pair in [[ui.refresh, b.refresh], [ui.create, b.create], [ui.settings, b.settings], [ui.view, b.view]] {
        pair[1].Move(btnX, pair[2].y)
        btnX += pair[2].w + gap
    }
    ; Filter columns: distribute the content width proportionally to the baseline widths.
    cols := [["repo", ui.repoLabel, ui.repo], ["state", ui.stateLabel, ui.state],
        ["issueStatus", ui.issueStatusLabel, ui.issueStatus],
        ["labelFilter", ui.labelLabel, ui.labelFilter], ["projectStatus", ui.statusLabel, ui.projectStatus]]
    total := 0
    for c in cols {
        geo := b.%c[1]%
        total += geo.w
    }
    scale := total ? (cw - gap * (cols.Length - 1)) / total : 0
    x := m
    for c in cols {
        geo := b.%c[1]%
        colW := Max(Round(geo.w * scale), 40)
        c[2].Move(x, geo.y, colW)
        c[3].Move(x, geo.y, colW)
        x += colW + gap
    }
    ; Vertical: fixed search/filter block, then stretch the ListView and detail box.
    lvY := b.lv.y
    gapLvDetail := b.detail.y - (b.lv.y + b.lv.h)
    gapDetailBtn := b.message.y - (b.detail.y + b.detail.h)
    btnRowH := b.message.h
    remaining := Max(height - lvY - gapLvDetail
        - gapDetailBtn - btnRowH - m, b.lv.h + b.detail.h)
    ratio := b.lv.h + b.detail.h
    lvH := Max(120, Round(remaining * b.lv.h / ratio))
    detailH := Max(60, remaining - lvH)
    ui.lv.Move(m, lvY, cw, lvH)
    UA_GHB_ResizeColumns(ui, cw)
    detailY := lvY + lvH + gapLvDetail
    ui.detail.Move(m, detailY, cw, detailH)
    btnY := detailY + detailH + gapDetailBtn
    ui.message.Move(m, btnY, cw)
}
UA_GHB_ResizeColumns(ui, contentW) {
    ; Number, State, Rank and the date columns hold short fixed-format values, so the
    ; visible text columns and URL keep the baseline proportions and absorb the width
    ; change. Hidden columns get width 0 and give their space to the visible stretch
    ; columns, so no row data is lost when they are shown again.
    base := ui.lvCols
    fixedCols := [1, 5, 8, 9, 10, 12]
    stretchCols := [2, 3, 4, 6, 7, 11]
    mins := Map(2, 110, 3, 65, 4, 65, 6, 70, 7, 65, 11, 40)
    fixedSum := 0
    for col in fixedCols {
        if !ui.colVisible[col] {
            ui.lv.ModifyCol(col, 0)
        } else {
            ui.lv.ModifyCol(col, base[col])
            fixedSum += base[col]
        }
    }
    baseSum := 0, minSum := 0, lastCol := 0
    for col in stretchCols {
        if !ui.colVisible[col] {
            ui.lv.ModifyCol(col, 0)
            continue
        }
        baseSum += col = 11 ? ui.urlCol : base[col]
        minSum += mins[col]
        lastCol := col
    }
    if !lastCol
        return
    room := Max(contentW - 18 - fixedSum, 80)
    ; Holding the minimums when they no longer fit pushes the tail columns behind a
    ; horizontal scrollbar, where hiding one changes nothing the user can see; the
    ; minimums are a preference while the list still fits, not a reason to overflow.
    fit := minSum <= room
    smallest := fit ? 0 : 40
    scale := baseSum ? room / baseSum : 0
    used := 0
    for col in stretchCols {
        if !ui.colVisible[col] || col = lastCol
            continue
        width := Max(Round((col = 11 ? ui.urlCol : base[col]) * scale), fit ? mins[col] : smallest)
        ui.lv.ModifyCol(col, width)
        used += width
    }
    ui.lv.ModifyCol(lastCol, Max(room - used, fit ? mins[lastCol] : smallest))
}
UA_GHB_Refresh(ui, *) {
    if !UA_GHB_Current(ui)
        return
    ui.scope := UA_GHB_Scope()
    if ui.data.Has("scope") && ui.data["scope"] != ui.scope
        UA_GHB_Apply(ui, Map(), "Configuration changed.")
    request := Map("shortlist", UA_GH_Read("Repositories"))
    incremental := false
    if (ui.data.Get("scope", "") = ui.scope
        && ui.data.Get("schema", 0) = 2
        && !ui.data.Get("partial", false)
        && RegExMatch(ui.data.Get("fetched", ""), "^\d{14}$")
        && ui.data.Has("repos")) {
        incremental := true
        request["since"] := ui.data["fetched"]
        request["knownRepos"] := ui.data.Get("repos", [])
        knownIssues := []
        for issue in ui.data.Get("issues", []) {
            if !IsObject(issue) || issue.Get("stale", false)
                continue
            if issue.Get("repo", "") = "" || issue.Get("url", "") = ""
                continue
            knownIssues.Push(Map("repo", issue.Get("repo", ""), "number", issue.Get("number", 0), "url", issue.Get("url", "")))
        }
        request["knownIssues"] := knownIssues
    }
    ui.note := incremental ? "Refreshing issues incrementally..." : "Refreshing issues from GitHub..."
    ui.refresh.Enabled := false
    UA_GHB_RenderMessage(ui)
    started := UA_GH_Start("browse", request, UA_GHB_Done.Bind(ui, ui.scope, incremental), false, "", () => UA_GHB_Current(ui))
    if started = 2
        ui.note := "Refresh queued behind the current read."
    else if !started {
        ui.note := "Request queue is full. Try Refresh again in a moment."
        ui.refresh.Enabled := true
    }
    UA_GHB_RenderMessage(ui)
}
UA_GHB_SortIssues(issues) {
    n := issues.Length
    loop n - 1 {
        i := A_Index
        val := issues[i + 1]
        j := i
        while (j >= 1 && StrCompare(issues[j].Get("updated", ""), val.Get("updated", "")) < 0) {
            issues[j + 1] := issues[j]
            j--
        }
        issues[j + 1] := val
    }
}
UA_GHB_Done(ui, scopeKey, incremental, result, request) {
    global UA_GHB_UI
    if !UA_GHB_Current(ui) {
        if IsObject(UA_GHB_UI) && UA_GHB_Current(UA_GHB_UI)
            UA_GHB_Refresh(UA_GHB_UI)
        return
    }
    ui.refresh.Enabled := true
    if scopeKey != UA_GHB_Scope() {
        UA_GHB_Refresh(ui)
        return
    }
    if result.Get("ok", false) {
        ui.login := result["login"]
        previous := UA_GH_Json(UA_GHB_Cache(ui.login))
        if previous.Get("scope", "") != scopeKey
            previous := Map()
        mergedIncremental := incremental && result.Get("incremental", false) && previous.Has("issues")
        result["scope"] := scopeKey
        result["schema"] := 2
        result["fetched"] := A_NowUTC
        errors := result.Get("errors", [])
        projectError := result.Get("projectError", "")
        result["partial"] := !!(errors.Length || (projectError != "" && !InStr(projectError, "Authorize Project scope")))
        ; Keep old rows only for repositories whose fetch failed, never for
        ; removed repositories or a different account/configuration.
        completed := Map(), allowed := Map()
        for repo in result.Get("completed", [])
            completed[repo] := true
        for repo in result.Get("repos", [])
            allowed[repo] := true
        if mergedIncremental {
            ; Incremental refresh returns only issues updated since the last fetch.
            ; Overlay them (and fresh Project values) onto the cached rows.
            merged := Map()
            for issue in previous.Get("issues", []) {
                if IsObject(issue) && allowed.Has(issue.Get("repo", "")) && issue.Get("url", "") != ""
                    merged[issue["url"]] := issue
            }
            for issue in result.Get("issues", []) {
                if IsObject(issue) && allowed.Has(issue.Get("repo", "")) && issue.Get("url", "") != ""
                    merged[issue["url"]] := issue
            }
            mergedIssues := []
            for url, issue in merged
                mergedIssues.Push(issue)
            result["issues"] := mergedIssues
        }
        issues := result.Get("issues", [])
        if errors.Length && !mergedIncremental {
            for issue in previous.Get("issues", []) {
                if IsObject(issue) && allowed.Has(issue.Get("repo", "")) && !completed.Has(issue.Get("repo", ""))
                    issues.Push(issue)
            }
        }
        projectValues := result.Get("projectValues", 0)
        projectKnown := (projectError = "") && IsObject(projectValues) && (projectValues is Map)
        for issue in issues {
            repoName := issue.Get("repo", "")
            if !allowed.Has(repoName)
                continue
            if !completed.Has(repoName) {
                issue["stale"] := true
                ; Even a successful project fetch may not reflect stale rows.
                issue["status"] := "", issue["rank"] := ""
                continue
            }
            issue["stale"] := false
            if projectKnown {
                url := issue.Get("url", "")
                if projectValues.Has(url) {
                    value := projectValues[url]
                    issue["status"] := IsObject(value) ? value.Get("status", "") : ""
                    issue["rank"] := IsObject(value) ? value.Get("rank", "") : ""
                } else {
                    issue["status"] := "", issue["rank"] := ""
                }
            }
        }
        UA_GHB_SortIssues(issues)
        result["issues"] := issues
        note := errors.Length ? "Partial refresh. " errors.Length " repository warning(s)." : (mergedIncremental ? "Up to date (incremental)." : "Up to date.")
        if result.Get("projectItemsCached", false)
            note .= " Project Status/Rank from cache."
        if errors.Length
            note .= " " errors[1] (errors.Length > 1 ? " (+" (errors.Length - 1) " more)" : "")
        if projectError != ""
            note .= " Project fields unavailable: " projectError
        ; A cache write failure must not prevent showing successful live results.
        try {
            UA_GH_Save(UA_GHB_Cache(ui.login), result)
            UA_GH_Save(UA_GH_Path("browser-account.json"), Map("login", ui.login))
        } catch as err {
            note .= " Could not save cache."
            UA_Diag_Record("GitHub Quick Issue", "Save browser cache", err)
        }
        UA_GHB_Apply(ui, result, note)
    } else {
        ui.note := "Refresh failed; cached rows may be stale. " result.Get("error", "")
        UA_GHB_RenderMessage(ui)
    }
}
UA_GHB_IssueCreated(request) {
    global UA_GHB_UI
    ; A successful capture invalidates the browser cache even when closed.
    login := UA_GH_Json(request).Get("login", "")
    if login != "" {
        try {
            path := UA_GHB_Cache(login)
            cached := UA_GH_Json(path)
            if cached.Has("issues") {
                cached["fetched"] := "20000101000000"
                UA_GH_Save(path, cached)
            }
        } catch as err
            UA_Diag_Record("GitHub Quick Issue", "Invalidate browser cache", err)
    }
    if IsObject(UA_GHB_UI) && UA_GHB_Current(UA_GHB_UI)
        UA_GHB_Refresh(UA_GHB_UI)
}
UA_GHB_ConfigChanged(*) {
    global UA_GHB_UI
    if IsObject(UA_GHB_UI) && UA_GHB_Current(UA_GHB_UI) && UA_GHB_UI.scope != UA_GHB_Scope()
        UA_GHB_Refresh(UA_GHB_UI)
}
UA_GHB_Apply(ui, data, note) {
    oldRepo := UA_GHB_SelectedRepo(ui)
    oldLabel := ui.labelFilter.Text, oldStatus := ui.projectStatus.Text
    oldIssueStatus := ui.issueStatus.Value ? ui.issueStatus.Text : ""
    ui.data := data, ui.note := note
    ; Git Sync's last status snapshot, so local state is shown without running git here.
    ui.localIndex := UA_GS_ReadRepoIndex()
    ui.projectInfo := data.Get("project", 0)
    choices := UA_GH_RepoChoices(data.Get("repos", []))
    names := ["All repositories"], ui.repoIds := [""], ui.repoNames := Map()
    selectedRepo := names[1]
    for index, repo in choices.ids {
        ui.repoIds.Push(repo)
        names.Push(choices.names[index])
        ui.repoNames[repo] := choices.names[index]
        if repo = oldRepo
            selectedRepo := choices.names[index]
    }
    UA_GH_Fill(ui.repo, names, selectedRepo)
    uniqueLabels := Map(), uniqueStatuses := Map(), uniqueIssueStatuses := Map(), statusCategories := Map()
    labels := [], statuses := [], issueStatuses := []
    for issue in data.Get("issues", []) {
        for label in issue.Get("labels", [])
            if !uniqueLabels.Has(label) {
                uniqueLabels[label] := true
                labels.Push(label)
            }
        statusName := issue.Get("status", "")
        if statusName != "" && !uniqueStatuses.Has(statusName) {
            uniqueStatuses[statusName] := true
            statuses.Push(statusName)
        }
        issueStatusName := issue.Get("issueStatus", "")
        if issueStatusName != "" && !uniqueIssueStatuses.Has(issueStatusName) {
            uniqueIssueStatuses[issueStatusName] := true
            issueStatuses.Push(issueStatusName)
        }
        category := issue.Get("issueStatusCategory", "")
        if issueStatusName != "" && category != "" && !statusCategories.Has(issueStatusName)
            statusCategories[issueStatusName] := category
    }
    ui.issueStatusCategories := statusCategories
    UA_MM_SortNames(labels)
    UA_MM_SortNames(statuses)
    UA_MM_SortNames(issueStatuses)
    labels.InsertAt(1, "All labels")
    statuses.InsertAt(1, "All statuses")
    issueStatuses.InsertAt(1, "All issue statuses")
    UA_GH_Fill(ui.labelFilter, labels, oldLabel)
    UA_GH_Fill(ui.projectStatus, statuses, oldStatus)
    UA_GH_Fill(ui.issueStatus, issueStatuses, oldIssueStatus)
    UA_GHB_Render(ui)
}
UA_GHB_SelectedRepo(ui) {
    selectedIndex := ui.repo.Value
    return selectedIndex > 0 && selectedIndex <= ui.repoIds.Length ? ui.repoIds[selectedIndex] : ""
}
UA_GHB_Join(items) {
    joined := ""
    for item in items
        joined .= (joined = "" ? "" : ", ") item
    return joined
}
UA_GHB_Matches(issue, query, repo, stateName, labelName, statusName, issueStatusName := "") {
    if repo != "" && issue.Get("repo", "") != repo
        return false
    if stateName != "All states" && stateName != "" && issue.Get("state", "") != StrLower(stateName)
        return false
    if statusName != "" && statusName != "All statuses" && issue.Get("status", "") != statusName
        return false
    if issueStatusName != "" && issueStatusName != "All issue statuses" && issue.Get("issueStatus", "") != issueStatusName
        return false
    if labelName != "" && labelName != "All labels" {
        found := false
        for label in issue.Get("labels", [])
            if label = labelName {
                found := true
                break
            }
        if !found
            return false
    }
    query := StrLower(Trim(query))
    if query = ""
        return true
    if RegExMatch(query, "^#?(\d+)$", &numberMatch)
        return String(issue.Get("number", "")) = numberMatch[1]
    haystack := StrLower(issue.Get("title", "") " " issue.Get("body", "") " " issue.Get("repo", "") " " UA_GHB_Join(issue.Get("labels", [])))
    for term in StrSplit(query, " ")
        if term != "" && !InStr(haystack, term)
            return false
    return true
}
UA_GHB_Render(ui, *) {
    if !UA_GHB_Current(ui) || ui.rendering
        return
    selected := UA_GHB_SelectedIssue(ui)
    oldUrl := IsObject(selected) ? selected.Get("url", "") : ""
    repo := UA_GHB_SelectedRepo(ui)
    ui.byUrl := Map()
    visibleRow := 0
    ui.rendering := true
    ui.lv.Opt("-Redraw")
    try {
        ui.lv.Delete()
        for issue in ui.data.Get("issues", []) {
            if !UA_GHB_Matches(issue, ui.search.Value, repo, ui.state.Text, ui.labelFilter.Text, ui.projectStatus.Text, ui.issueStatus.Text)
                continue
            issueUrl := issue.Get("url", "")
            if issueUrl = "" || ui.byUrl.Has(issueUrl)
                continue
            ui.byUrl[issueUrl] := issue
            shortRepo := ui.repoNames.Get(issue["repo"], issue["repo"])
            if issue.Get("stale", false)
                shortRepo .= " *"
            row := ui.lv.Add("", issue["number"], issue["title"], shortRepo,
                UA_GHB_Join(issue.Get("labels", [])), issue["state"], issue.Get("issueStatus", ""),
                issue.Get("status", ""), issue.Get("rank", ""),
                SubStr(issue.Get("created", ""), 1, 10), SubStr(issue.Get("updated", ""), 1, 10), issueUrl,
                UA_GHB_LocalLabel(ui, issue.Get("repo", "")))
            if oldUrl = issueUrl
                visibleRow := row
        }
        ; Native sorting may have changed row positions while inserting rows.
        ; Resolve the preserved selection by the stable URL, not row order.
        if visibleRow {
            Loop ui.lv.GetCount()
                if ui.lv.GetText(A_Index, 11) = oldUrl {
                    visibleRow := A_Index
                    break
                }
            ui.lv.Modify(visibleRow, "Select Focus Vis")
        } else if ui.lv.GetCount()
            ui.lv.Modify(1, "Select Focus Vis")
    } finally {
        ui.lv.Opt("+Redraw")
        ui.rendering := false
    }
    UA_GHB_Preview(ui)
    UA_GHB_RenderMessage(ui)
}
UA_GHB_RenderMessage(ui) {
    ui.message.Text := ui.lv.GetCount() " of " ui.data.Get("issues", []).Length " issues. " ui.note
}
UA_GHB_SelectedIssue(ui, row := 0) {
    if !row
        row := ui.lv.GetNext()
    if !row || row > ui.lv.GetCount()
        return 0
    return ui.byUrl.Get(ui.lv.GetText(row, 11), 0)
}
UA_GHB_Preview(ui, *) {
    if !UA_GHB_Current(ui) || ui.rendering
        return
    issue := UA_GHB_SelectedIssue(ui)
    if !IsObject(issue) {
        ui.detail.Value := "Select an issue"
        return
    }
    body := Trim(issue.Get("body", ""), " `t`r`n")
    ; Cached bodies carry bare LF breaks; the read-only Edit needs CRLF to break lines.
    body := StrReplace(StrReplace(body, Chr(13) Chr(10), Chr(10)), Chr(10), Chr(13) Chr(10))
    ui.detail.Value := "Title: " issue.Get("title", "")
        . Chr(13) Chr(10) "State: " issue["state"] " | Issue status: " issue.Get("issueStatus", "")
        . " | Project status: " issue.Get("status", "") " | Rank: " issue.Get("rank", "")
        . Chr(13) Chr(10) "Labels: " UA_GHB_Join(issue.Get("labels", []))
        . (issue.Get("stale", false) ? Chr(13) Chr(10) "Cached row: refresh failed for this repository." : "")
        . Chr(13) Chr(10) Chr(13) Chr(10) "Description:" Chr(13) Chr(10) (body = "" ? "(No description)" : body)
}
UA_GHB_LocalEntry(ui, repoName) {
    if !IsObject(ui.localIndex) || repoName = ""
        return 0
    entry := ui.localIndex.Get(StrLower(repoName), 0)
    return IsObject(entry) ? entry : 0
}
; Working-copy badge for the repository: branch, commit drift, then a dirty marker.
UA_GHB_LocalLabel(ui, repoName) {
    entry := UA_GHB_LocalEntry(ui, repoName)
    if !IsObject(entry)
        return ""
    label := Trim(String(entry.Get("branch", "")))
    if label = ""
        label := "(detached)"
    ahead := Integer(entry.Get("ahead", 0)), behind := Integer(entry.Get("behind", 0))
    if ahead
        label .= " " ahead Chr(0x2191)
    if behind
        label .= " " behind Chr(0x2193)
    if entry.Get("dirty", false)
        label .= " *"
    return label
}
UA_GHB_LocalPath(ui, repoName) {
    entry := UA_GHB_LocalEntry(ui, repoName)
    return IsObject(entry) ? entry.Get("path", "") : ""
}
UA_GHB_Open(ui, row := 0) {
    if !UA_GHB_Current(ui)
        return
    issue := UA_GHB_SelectedIssue(ui, row)
    if IsObject(issue) && RegExMatch(issue.Get("url", ""), "^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/issues/\d+$")
        Run(issue["url"])
}
UA_GHB_Copy(ui) {
    if !UA_GHB_Current(ui)
        return
    issue := UA_GHB_SelectedIssue(ui)
    if IsObject(issue) {
        A_Clipboard := issue["url"]
        UA_GH_Notify("Issue link copied.")
    }
}
UA_GHB_RowContextMenu(ui, ctrl, item, isRight, x, y) {
    if !UA_GHB_Current(ui) || item < 1 || item > ui.lv.GetCount()
        return
    ui.lv.Modify(item, "Select Focus Vis")
    UA_GHB_Preview(ui)
    if !IsObject(UA_GHB_SelectedIssue(ui))
        return
    m := Menu()
    m.Add("Open in GitHub", (*) => UA_GHB_Open(ui, item))
    m.Add("Copy link", (*) => UA_GHB_Copy(ui))
    m.Add()
    m.Add("Edit issue", (*) => UA_GH_Show(UA_GHB_SelectedIssue(ui)))
    localPath := UA_GHB_LocalPath(ui, UA_GHB_SelectedIssue(ui).Get("repo", ""))
    if localPath != "" {
        m.Add()
        m.Add("Sync this repo", (*) => UA_GS_StartSingle(localPath, 0, "sync"))
        m.Add("Open folder", (*) => Run('explorer.exe "' localPath '"'))
    }
    m.Show(x, y)
}
