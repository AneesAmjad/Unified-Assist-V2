;=======================================================================
; CONTEXT ACTION PALETTE
;=======================================================================
; Sources belong to the palette, independently of QAP and pie configuration.
global UA_AP_Sources := Map(
    "folders", [Map("provider", "favorite_folders"), Map("provider", "recent_folders")],
    "windows", [Map("provider", "recent_windows", "limit", 0)],
    "files", [Map("provider", "recent_files")],
    "queue", [Map("provider", "clipboard_queue", "limit", 0)])
global UA_AP_Aliases := Map("actions", "All available actions", "folders", "Favorite and recent folders",
    "windows", "Recent open windows", "files", "Recent files", "queue", "Clipboard file queue", "scripts", "External Run scripts")
global UA_AP_SourceCache := Map()

UA_ShowActionPalette() {
    Global UA_AP_Search, UA_AP_List, UA_AP_Context, UA_AP_ListHwnd, UA_AP_SourceHwnd
    Global ActionPalette, ogcEditUA_AP_Search, ogcUA_AP_List

    ; Capture the active window context before the palette takes focus.
    global UA_AP_SourceCache
    try {
        if IsObject(ActionPalette) && WinActive("ahk_id " ActionPalette.Hwnd) {
            ogcEditUA_AP_Search.Focus()
            return
        }
    }
    ; One search snapshot per opening, including the original window's context.
    started := UA_Diag_NowMs()
    UA_AP_SourceCache := Map()
    UA_AP_SourceHwnd := WinExist("A")
    UA_AP_Context := UA_Context_Capture("keyboard", UA_AP_SourceHwnd)
    UA_AP_Context["focus"] := UA_AP_SourceHwnd ? UA_TS_Focus(UA_AP_SourceHwnd) : 0
    ; Snapshot eligible chords while the original window still has focus.
    UA_AP_Context["chordLabels"] := UA_AP_CaptureChordLabels()
    Try ActionPalette.Destroy()

    ; Keep the palette closeable only through its in-window standard button.
    ActionPalette := Gui("+AlwaysOnTop +ToolWindow -SysMenu", "Context Action Palette")
    ActionPalette.OnEvent("Close", ActionPaletteGuiClose)
    ActionPalette.MarginX := 10
    ActionPalette.MarginY := 10
    Theme.ApplyWindow(ActionPalette)
    ; Give chords a dedicated column without forcing the palette off a narrow monitor.
    apWork := UA_Chord_GuideWorkArea(UA_AP_SourceHwnd)
    apWidth := Max(320, Min(680, Floor((apWork[3] - apWork[1]) * 96 / A_ScreenDPI) - 64))
    apInnerWidth := apWidth - 2
    ; Borderless Edit prevents Windows from drawing a light focus outline.
    ActionPalette.Add("Text", "w" apWidth " h32 Background" Theme.Get("Border"))
    ogcEditUA_AP_Search := ActionPalette.Add("Edit", "xp+1 yp+1 w" apInnerWidth " h30 -Border vUA_AP_Search c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
    ogcEditUA_AP_Search.OnEvent("Change", UA_AP_SearchChanged.Bind("Normal"))

    DllCall("SendMessageW", "Ptr", ogcEditUA_AP_Search.Hwnd, "UInt", 0x1501, "Ptr", 1, "Str", "Search actions or type @ for sources")
    ActionPalette.Add("Text", "xm y+6 w" apWidth " h20 c" Theme.Get("TextSecondary"), "Type @ to browse sources | Enter to open selected result")
    ; Dark frame replaces the native light ListView border.
    ActionPalette.Add("Text", "xm y+10 w" apWidth " h262 Background" Theme.Get("Border"))
    ogcUA_AP_List := ActionPalette.Add(
        "ListView",
        "xp+1 yp+1 w" apInnerWidth " h260 vUA_AP_List AltSubmit -Multi Hdr -Border -E0x200",
        ["Action / result", "Shortcut", "Chord", "ID"]
    )
    UA_AP_ListHwnd := ogcUA_AP_List.Hwnd
    apDirectWidth := Min(165, Floor(apInnerWidth * 0.25))
    apChordWidth := 72 ; Compact: at most three follow-up keys (e.g. F A O).
    ogcUA_AP_List.ModifyCol(1, Max(80, apInnerWidth - apDirectWidth - apChordWidth - 24))
    ogcUA_AP_List.ModifyCol(2, "Right " apDirectWidth)
    ogcUA_AP_List.ModifyCol(3, "Center " apChordWidth)
    ogcUA_AP_List.ModifyCol(4, 0)
    ogcUA_AP_List.OnEvent("DoubleClick", UA_AP_ListDoubleClick.Bind("DoubleClick"))
    ogcUA_AP_List.OnEvent("ColClick", UA_AP_SortByColumn)
    OnMessage(0x4E, UA_AP_WM_NOTIFY)
    OnMessage(0x0006, UA_AP_WM_ACTIVATE) ; WM_ACTIVATE

    UA_AP_Refresh("")

    ActionPalette.Show("AutoSize")
    Theme.ApplyNative(ActionPalette)

    ogcEditUA_AP_Search.Focus()
    UA_Diag_PerfRecord("Palette open (ms)", UA_Diag_NowMs() - started)
}

UA_GetContext() => UA_Context_Capture()["uaContext"]

UA_AP_GetContext() => UA_GetContext()

UA_AP_GetActions() {
    return UA_GetActions()
}

UA_ScrollActiveNote(Lines) {
    ; EM_LINESCROLL (0x00B6) scrolls a multiline edit even when its scrollbar is hidden.
    NoteEditHwnd := ControlGetHwnd("Edit1", "A")
    if (NoteEditHwnd)
        DllCall("SendMessage", "Ptr", NoteEditHwnd, "UInt", 0x00B6, "Ptr", 0, "Ptr", Lines)
}

UA_AP_Refresh(UA_query) {
    Global UA_AP_FilteredActions, UA_AP_Context, ogcUA_AP_List
    ; Keep old rows visible while matching, but do not let Enter dispatch
    ; a stale selection during a potentially slow first provider request.
    UA_AP_FilteredActions := []
    started := UA_Diag_NowMs()
    apMatches := UA_AP_SearchItems(UA_query, UA_AP_Context)
    ogcUA_AP_List.Opt("-Redraw")
    try {
        ogcUA_AP_List.Delete()
        for apIndex, item in apMatches
            ogcUA_AP_List.Add("", item["label"], item.Get("shortcut", ""), item.Get("chord", ""), apIndex)

        if (apMatches.Length = 0)
            ogcUA_AP_List.Add("", SubStr(Trim(UA_query), 1, 1) = "@" ? "(No results in this source — type @ for sources)" : "(No matching actions)", "")

        ogcUA_AP_List.Modify(1, "Select Focus Vis")
        UA_AP_FilteredActions := apMatches
    } finally ogcUA_AP_List.Opt("+Redraw")
    UA_Diag_PerfRecord("Palette refresh (ms)", UA_Diag_NowMs() - started)
}

UA_AP_SearchItems(query, context) {
    global UA_AP_Sources, UA_AP_SourceCache, UA_AP_Aliases
    candidates := [], query := LTrim(query)
    if SubStr(query, 1, 1) = "@" {
        RegExMatch(query, "^@([^\s]*)\s*(.*)$", &match)
        alias := StrLower(match[1]), query := match[2]
        if !UA_AP_Aliases.Has(alias) {
            for name, description in UA_AP_Aliases
                if alias = "" || InStr(name, alias) = 1
                    candidates.Push(Map("type", "palette_source", "label", "@" name " — " description, "alias", name))
            return candidates
        }
        if alias = "actions" || alias = "scripts"
            candidates := UA_AP_ActionItems(context, alias = "scripts")
        else {
            if !UA_AP_SourceCache.Has(alias) {
                entries := []
                for request in UA_AP_Sources[alias] {
                    request := request.Clone(), request["limit"] := 0
                    UA_AP_Flatten(UA_Provider_Get(request, context), entries)
                }
                UA_AP_SourceCache[alias] := entries
            }
            candidates := UA_AP_SourceCache[alias]
        }
    } else
        candidates := UA_AP_ActionItems(context)
    result := []
    for item in candidates
        if query = "" || InStr(item["paletteSearch"], query)
            result.Push(item)
    return result
}

UA_AP_IndexItem(item) {
    ; Preserve the original case-insensitive substring search, including all
    ; alternate chord sequences, but concatenate the fields only once.
    item["paletteSearch"] := item["label"] " " item.Get("shortcut", "") " " item.Get("chordSearch", item.Get("chord", ""))
    return item
}

UA_AP_CaptureChordLabels() {
    global UA_Chord_Config, UA_Settings_Ready
    labels := Map()
    leaderEntry := UA_Chord_FindBinding("chord_leader")
    if !IsObject(leaderEntry) || !UA_Settings_ScopeActive(leaderEntry) || A_IsSuspended
        return labels
    leaderKey := UA_Settings_Ready ? leaderEntry["Registered"] : leaderEntry["Key"]
    leaderLabel := UA_Settings_Pretty(leaderKey)
    if leaderLabel = ""
        return labels
    ; The chord engine already resolves scope, exclusions and app precedence.
    ; Reuse its winning candidates instead of reading unfiltered defaults.
    return UA_AP_BuildChordLabels(leaderLabel, UA_Chord_Candidates(), UA_Chord_Config.Get("custom", Map()))
}

UA_AP_BuildChordLabels(leaderLabel, candidates, customItems) {
    labels := Map()
    if leaderLabel = ""
        return labels
    for sequence, entry in candidates {
        bindingId := entry["Id"]
        chordLabel := sequence
        if entry.Get("Custom", false) {
            item := customItems.Get(bindingId, 0)
            if !IsObject(item) || item.Get("type", "") != "ua_action"
                continue
            ; A custom shortcut targeting a built-in action is another way
            ; of invoking that same palette action.
            bindingId := "action:" item["action"]
        }
        existing := labels.Get(bindingId, "")
        if existing = ""
            labels[bindingId] := chordLabel
        else if !InStr(" / " existing " / ", " / " chordLabel " / ")
            labels[bindingId] := existing " / " chordLabel
    }
    return labels
}

UA_AP_ActionChord(actionKey, labels) {
    chordLabel := UA_Settings_ActionShortcut(actionKey, "", labels)
    customLabel := labels.Get("action:" actionKey, "")
    if customLabel != "" && !InStr(" / " chordLabel " / ", " / " customLabel " / ")
        chordLabel .= (chordLabel = "" ? "" : " / ") customLabel
    return chordLabel
}

UA_AP_PrimaryChord(chordLabel) {
    ; Prefer the registered action's chord. Keep alternate assignments
    ; searchable, but never expand the visible column beyond one sequence.
    separator := InStr(chordLabel, " / ")
    return separator ? SubStr(chordLabel, 1, separator - 1) : chordLabel
}

UA_AP_ActionItems(context, scriptsOnly := false) {
    global UA_AP_SourceCache
    ; Both normal search and @actions/@scripts share the same session index.
    ; Do not rebuild the catalogue, resolve shortcuts or probe script paths
    ; for every character typed. Dispatch rechecks live availability.
    if !UA_AP_SourceCache.Has("actions") {
        apItems := [], apScripts := [], labels := context.Get("chordLabels", Map())
        for action in UA_GetActions() {
            if !UA_Action_Availability(action.key, context, action)["available"]
                continue
            chordLabel := UA_AP_ActionChord(action.key, labels)
            apEntry := UA_AP_IndexItem(Map("type", "ua_action", "action", action.key, "label", action.name,
                "shortcut", action.shortcut, "chord", UA_AP_PrimaryChord(chordLabel), "chordSearch", chordLabel))
            apItems.Push(apEntry)
            if UA_ER_Has(action.key)
                apScripts.Push(apEntry)
        }
        UA_AP_SourceCache["actions"] := apItems
        UA_AP_SourceCache["scripts"] := apScripts
    }
    return UA_AP_SourceCache[scriptsOnly ? "scripts" : "actions"]
}

UA_AP_Flatten(items, result, prefix := "", depth := 0) {
    if depth > 8
        return
    for item in items {
        if item.Get("type", "") = "submenu"
            UA_AP_Flatten(item.Get("items", []), result, prefix item.Get("label", "") " / ", depth + 1)
        else if item.Get("type", "") != "separator" {
            entry := item.Clone()
            entry["label"] := prefix item.Get("label", "")
            result.Push(UA_AP_IndexItem(entry))
        }
    }
}

UA_AP_SortByColumn(listView, column) {
    static lastColumn := 0
    static descending := false

    descending := (column = lastColumn) ? !descending : false
    lastColumn := column
    listView.ModifyCol(column, descending ? "SortDesc" : "Sort")
}

UA_AP_WM_ACTIVATE(wParam, lParam, msg, hwnd) {
    global ActionPalette
    static WA_INACTIVE := 0

    ; Hide only when this palette loses focus; other application windows also
    ; receive WM_ACTIVATE, so the HWND check is essential. The Gui may already
    ; be destroyed by the time this fires (Destroy() delivers a final
    ; WA_INACTIVE), so accessing .Hwnd throws "Gui has no window" — guard it.
    try {
        if (IsObject(ActionPalette) && hwnd = ActionPalette.Hwnd && (wParam & 0xFFFF) = WA_INACTIVE)
            ActionPalette.Hide()
    }
}

; Give the shortcut sub-column a restrained accent while the Selected token
; marks the full-row selection state.
UA_AP_WM_NOTIFY(UA_wParam, UA_lParam, UA_msg, UA_hwnd) {
    Global UA_AP_ListHwnd

    Static NM_CUSTOMDRAW := -12
    Static CDDS_PREPAINT := 0x00000001
    Static CDDS_ITEMPREPAINT := 0x00010001
    Static CDDS_SUBITEMPREPAINT := 0x00030001

    Static CDRF_NEWFONT := 0x00000002
    Static CDRF_NOTIFYITEMDRAW := 0x00000020
    Static CDRF_NOTIFYSUBITEMDRAW := 0x00000020

    Static CDIS_SELECTED := 0x0001

    ; COLORREF values use Windows BGR byte order; colors come from theme tokens.
    Static UA_normalTextColor := Theme.BGR("TextPrimary")
    Static UA_shortcutColor := Theme.BGR("Accent")
    Static UA_selectedTextColor := Theme.BGR("TextPrimary")
    Static UA_selectedBackground := Theme.BGR("Selected")

    UA_fromHwnd := NumGet(UA_lParam + 0, 0, "Ptr")
    if (UA_fromHwnd != UA_AP_ListHwnd)
        return

    UA_code := NumGet(UA_lParam + 0, A_PtrSize * 2, "Int")
    if (UA_code != NM_CUSTOMDRAW)
        return

    UA_drawStageOffset := (A_PtrSize = 8) ? 24 : 12
    UA_customDrawSize := (A_PtrSize = 8) ? 80 : 48
    UA_stateOffset := (A_PtrSize = 8) ? 64 : 40
    UA_drawStage := NumGet(UA_lParam + 0, UA_drawStageOffset, "UInt")

    if (UA_drawStage = CDDS_PREPAINT)
        return CDRF_NOTIFYITEMDRAW

    if (UA_drawStage = CDDS_ITEMPREPAINT)
        return CDRF_NOTIFYSUBITEMDRAW

    if (UA_drawStage = CDDS_SUBITEMPREPAINT) {
        UA_itemState := NumGet(UA_lParam + 0, UA_stateOffset, "UInt")
        UA_subItem := NumGet(UA_lParam + 0, UA_customDrawSize + 8, "Int")

        if (UA_itemState & CDIS_SELECTED) {
            NumPut("UInt", UA_selectedTextColor, UA_lParam + 0, UA_customDrawSize)
            NumPut("UInt", UA_selectedBackground, UA_lParam + 0, UA_customDrawSize + 4)
            return CDRF_NEWFONT
        }

        UA_textColor := (UA_subItem = 1 || UA_subItem = 2) ? UA_shortcutColor : UA_normalTextColor
        NumPut("UInt", UA_textColor, UA_lParam + 0, UA_customDrawSize)
        return CDRF_NEWFONT
    }
}

UA_AP_Execute(UA_key) {
    global UA_AP_Context
    return UA_Action_Invoke(UA_key, UA_AP_Context)
}

UA_OpenTerminalHere(UA_sourceHwnd := 0) {
    UA_folderPath := UA_GetActiveFolderPath(UA_sourceHwnd)
    if (UA_folderPath != "")
        Run('wt.exe -d "' . UA_folderPath . '"')
    else
        Run("wt.exe")
}

UA_GetActiveFolderPath(UA_hwnd := 0) {
    if !UA_hwnd
        UA_hwnd := WinExist("A")
    if !UA_hwnd
        return ""

    try UA_winClass := WinGetClass("ahk_id " . UA_hwnd)
    catch
        return ""

    if (UA_winClass = "CabinetWClass" || UA_winClass = "ExploreWClass") {
        try {
            for UA_window in ComObject("Shell.Application").Windows {
                if (UA_window.HWND != UA_hwnd)
                    continue
                UA_path := UA_window.Document.Folder.Self.Path
                ; Shell namespaces such as This PC are not valid terminal paths.
                return DirExist(UA_path) ? UA_path : ""
            }
        }
        return ""
    }

    if (UA_winClass = "Progman" || UA_winClass = "WorkerW")
        return A_Desktop

    return ""
}


UA_AP_SearchChanged(A_GuiEvent := "", A_GuiControl := "", Info := "", *) {
    Global ogcEditUA_AP_Search
    UA_AP_Refresh(ogcEditUA_AP_Search.Value)
}

UA_AP_ListDoubleClick(A_GuiEvent := "", A_GuiControl := "", Info := "", *) {
    if (A_GuiEvent = "DoubleClick")
        UA_AP_RunDefault()
}

UA_AP_RunDefault(*) {
    Global UA_AP_FilteredActions, ogcUA_AP_List, ActionPalette

    UA_AP_sel := ogcUA_AP_List.GetNext(0, "F")
    if (!UA_AP_sel)
        UA_AP_sel := ogcUA_AP_List.GetNext()
    if (UA_AP_sel = "" || UA_AP_sel < 1)
        return

    id := ogcUA_AP_List.GetText(UA_AP_sel, 4)
    if !IsInteger(id) || id < 1 || id > UA_AP_FilteredActions.Length
        return
    item := UA_AP_FilteredActions[Integer(id)]
    global UA_AP_Context, ogcEditUA_AP_Search
    if item["type"] = "palette_source" {
        ogcEditUA_AP_Search.Value := "@" item["alias"] " "
        ogcEditUA_AP_Search.Focus()
        SendMessage(0xB1, -1, -1, , "ahk_id " ogcEditUA_AP_Search.Hwnd)
        UA_AP_Refresh(ogcEditUA_AP_Search.Value)
        return
    }
    context := UA_Item_Clone(UA_AP_Context)
    Try ActionPalette.Destroy()
    SetTimer(UA_AP_Dispatch.Bind(item, context), -1)
}

UA_AP_Dispatch(item, context) {
    ; Don't send Enter into the original editor when choosing an action.
    if GetKeyState("Enter", "P") && !KeyWait("Enter", "T1")
        return UA_Item_Notify("Release Enter and try again.")
    key := item.Get("action", "")
    if item.Get("type", "") = "ua_action" && InStr(key, "text_") = 1 {
        hwnd := context.Get("hwnd", 0), focus := context.Get("focus", 0)
        if hwnd && WinExist("ahk_id " hwnd) && WinGetPID("ahk_id " hwnd) = context.Get("pid", 0) {
            WinActivate("ahk_id " hwnd)
            if !WinWaitActive("ahk_id " hwnd, , 1)
                return UA_Item_Notify("Original window could not be activated.")
            if focus && focus != hwnd && UA_TS_Focus(hwnd) != focus
                && DllCall("user32\GetAncestor", "Ptr", focus, "UInt", 2, "Ptr") = hwnd
                try ControlFocus(focus)
        }
    }
    return UA_Item_Invoke(item, context, "Action Palette")
}

UA_AP_Close(*) {
    Global ActionPalette
    Try ActionPalette.Destroy()
}

ActionPaletteGuiClose(*) {
    Global ActionPalette
    Try ActionPalette.Destroy()
}

#HotIf UA_ModuleEnabled("Action Palette") && WinActive("Context Action Palette")
Enter::UA_AP_RunDefault()
Esc::UA_AP_Close()
#HotIf
