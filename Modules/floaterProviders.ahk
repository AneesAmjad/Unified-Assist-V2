;=======================================================================
; FLOATER PROVIDER ADAPTERS
; Bridges from existing Unified Assist modules to Floater bubbles and
; surfaces. Providers own their data and business logic; Floater only
; renders what these adapters hand over.
;
; - Shelf: latest entries (reuses Shelf storage and duplicate handling);
;   revealed only after the drop toast, expanded when contents changed
; - Clipboard File Queue: current copy/cut queue plus its existing actions
; - Quick Capture Inbox: today's capture count (capture input lives in
;   surfaces; no separate task database is introduced)
; - Recent exports: configurable shallow/recursive snapshot reconcile;
;   entry signature and two stable observations before publishing
; - Status bridge: blocked / needs-input / completion statuses surface
;   as bubbles; routine "running" chatter stays in the panel
;=======================================================================
global UA_FP_ExportWatch := Map()   ; folderLower -> baseline, pending and sequential batches
global UA_FP_ExportTimer := false
global UA_FP_ExportTimerInterval := 0
global UA_FP_ExportScanBusy := false
global UA_FP_SettingsGui := 0
global UA_FP_SettingsList := 0

UA_FP_Init() {
    UA_FB_SetSource("shelf", UA_FP_ShelfSpec)
    UA_FB_SetSource("queue", UA_FP_QueueSpec)
    UA_FB_SetSource("inbox", UA_FP_InboxSpec)
    ; The owner starts watchers only when Floater is enabled.
}

UA_FP_DownloadsPath() {
    ; Downloads is a Known Folder (not reliably %USERPROFILE%\Downloads,
    ; because the Windows folder can be redirected).
    fallbackHome := EnvGet("USERPROFILE")
    fallbackDownloads := fallbackHome != "" ? fallbackHome "\Downloads" : ""
    guid := Buffer(16, 0)
    if DllCall("ole32\CLSIDFromString", "WStr",
        "{374DE290-123F-4565-9164-39C4925E467B}", "Ptr", guid.Ptr, "Int") != 0
        return fallbackDownloads
    outputPtr := 0
    if DllCall("shell32\SHGetKnownFolderPath", "Ptr", guid.Ptr, "UInt", 0,
        "Ptr", 0, "Ptr*", &outputPtr, "Int") != 0
        return fallbackDownloads
    try return StrGet(outputPtr, "UTF-16")
    finally DllCall("ole32\CoTaskMemFree", "Ptr", outputPtr)
}

UA_FP_SeedWatchFolders(existing) {
    folders := UA_Item_Clone(existing)
    for preset in [A_Desktop, UA_FP_DownloadsPath()] {
        if preset = ""
            continue
        already := false
        for folder in folders
            if StrLower(RTrim(folder, "\")) = StrLower(RTrim(preset, "\")) {
                already := true
                break
            }
        if !already
            folders.Push(preset)
    }
    return folders
}

UA_FP_DefaultProviders() {
    return Map("exportFolders", UA_FP_SeedWatchFolders([]), "exportSubfolders", [],
        "exportExcludes", Map(), "watchCooldownSeconds", 15,
        "watchDefaultsInitialized", true, "bridgeStatus", true)
}

UA_FP_MigrateProviders(providers) {
    ; One-time upgrade: pre-existing Floater.json configurations receive
    ; the two optional presets once. Removing them later stays removed.
    if !providers.Has("watchDefaultsInitialized") {
        providers["exportFolders"] := UA_FP_SeedWatchFolders(
            providers.Get("exportFolders", []))
        providers["watchDefaultsInitialized"] := true
    }
    return providers
}

UA_FP_ValidateProviders(providers) {
    if !(providers is Map)
        throw ValueError("Floater provider settings must be an object.")
    for key, value in providers
        if !UA_FP_DefaultProviders().Has(key)
            throw ValueError("Unknown provider setting: " key)
    folders := providers.Get("exportFolders", [])
    if !(folders is Array)
        throw ValueError("Export folders must be an array of paths.")
    for folder in folders
        if Type(folder) != "String"
            throw ValueError("Export folders must be an array of paths.")
    recursiveFolders := providers.Get("exportSubfolders", [])
    if !(recursiveFolders is Array)
        throw ValueError("Subfolder watches must be an array of paths.")
    for folder in recursiveFolders
        if Type(folder) != "String"
            throw ValueError("Subfolder watches must be an array of paths.")
    masksByFolder := providers.Get("exportExcludes", Map())
    if !(masksByFolder is Map)
        throw ValueError("Watched folder exclusions must be an object.")
    for folder, masks in masksByFolder {
        if Type(folder) != "String" || !(masks is Array)
            throw ValueError("Watched folder exclusions must be arrays of filename patterns.")
        UA_FP_ValidateMasks(masks)
    }
    if !(providers.Get("watchDefaultsInitialized", true) = true
        || providers.Get("watchDefaultsInitialized", true) = false)
        throw ValueError("Invalid watch preset marker.")
    cooldown := providers.Get("watchCooldownSeconds", 15)
    if !(cooldown is Integer) || cooldown < 0 || cooldown > 300
        throw ValueError("Watch notification cooldown must be between 0 and 300 seconds.")
    bridge := providers.Get("bridgeStatus", true)
    if !(bridge is Integer)
        throw ValueError("bridgeStatus must be true or false.")
}

; File exclusions are per watched folder, case-insensitive filename masks.
; They apply equally to top-level and recursive scans. No path/regex syntax:
; *.psd, backup-*, Thumbs.db. Matched directories are not traversed.
UA_FP_ParseMasks(raw) {
    masks := [], seen := Map()
    raw := StrReplace(StrReplace(raw, ",", ";"), Chr(10), ";")
    for part in StrSplit(raw, ";") {
        mask := Trim(part, " " Chr(9) Chr(13))
        if mask = ""
            continue
        if !seen.Has(StrLower(mask)) {
            seen[StrLower(mask)] := true
            masks.Push(mask)
        }
    }
    UA_FP_ValidateMasks(masks)
    return masks
}

UA_FP_ValidateMasks(masks) {
    if !(masks is Array) || masks.Length > 32
        throw ValueError("Enter no more than 32 exclusion patterns per folder.")
    for mask in masks {
        if Type(mask) != "String" || StrLen(mask) > 128 || Trim(mask) = ""
            || InStr(mask, "\") || InStr(mask, "/") || InStr(mask, Chr(10))
            throw ValueError("Use filename patterns such as *.tmp or backup-* (no folder paths).")
    }
}

UA_FP_ExcludeMasks(folder) {
    global UA_Floater_Config
    providers := UA_Floater_Config.Get("providers", 0)
    if !(providers is Map)
        return []
    exclusions := providers.Get("exportExcludes", Map())
    return exclusions is Map ? exclusions.Get(StrLower(RTrim(folder, "\")), []) : []
}

; Build wildcard expressions once per scan, not once per file.
UA_FP_CompileMasks(masks) {
    expressions := []
    for mask in masks {
        pattern := ""
        Loop Parse, mask {
            ch := A_LoopField
            if ch = "*"
                pattern .= ".*"
            else if ch = "?"
                pattern .= "."
            else {
                if InStr("\.^$|+()[]{}", ch)
                    pattern .= "\"
                pattern .= ch
            }
        }
        expressions.Push("i)^" pattern "$")
    }
    return expressions
}

UA_FP_ExcludeMatchPrepared(filename, expressions) {
    for expression in expressions
        if RegExMatch(filename, expression)
            return true
    return false
}

UA_FP_ExcludeMatch(filename, masks) => UA_FP_ExcludeMatchPrepared(filename, UA_FP_CompileMasks(masks))

;--- Shelf -------------------------------------------------------------

; A Shelf change surfaces as one bubble listing the latest entries. It
; reveals expanded only when the contents actually changed (a real add
; or edit); the Shelf save path defers the reveal until after the drop
; toast, so the confirmation and the expanded preview never compete.
UA_FP_ShelfSpec() {
    global UA_Shelf_Items
    static lastSig := ""
    items := []
    index := UA_Shelf_Items.Length
    start := Max(1, UA_Shelf_Items.Length - 11)
    while index >= start {
        item := UA_Shelf_Items[index]
        items.Push(Map("label", item.type = "text" ? item.value : UA_Shelf_ItemName(item),
            "path", item.type != "text" ? item.value : "",
            "text", item.type = "text" ? item.value : ""))
        index--
    }
    if !items.Length
        return 0
    ; Visible labels are not unique: two files with the same name in
    ; different directories still represent a real new Shelf addition.
    ; Include all persisted item identities so a change consistently
    ; reopens the one existing Shelf bubble.
    sig := UA_Shelf_Items.Length "|"
    for shelfItem in UA_Shelf_Items {
        drawer := HasProp(shelfItem, "drawer") ? shelfItem.drawer : ""
        sig .= shelfItem.type "|" shelfItem.value "|" drawer ";"
    }
    spec := Map("title", "Shelf - Recent items", "items", items, "kind", "files",
        "groupKey", "shelf", "priority", "normal",
        ; The interaction rhythm for a drop: toast first, then this
        ; bubble appears expanded directly, holds for four seconds and
        ; folds into the compact title badge.
        "collapseAfterMs", UA_FB_DropPreviewMs(), "collapsedState", "bubble",
        "actions", [Map("type", "ua_action", "label", "Open full Shelf", "action", "shelf_show")])
    changed := sig != lastSig
    lastSig := sig
    if changed
        spec["initialState"] := "expanded"
    return spec
}

; Explicit recall uses the same live source as automatic drop previews.
; A dismissed, unchanged collection may be reopened; frozen/pinned
; snapshots are not merged into the live provider.
UA_FP_ShowShelfBubble(*) {
    global UA_Floater_Gui, UA_Floater_Expanded
    if !UA_ModuleEnabled("Shelf")
        return false
    ; Respect disabled Floater/Shelf bubble preferences. With no recent
    ; content, the full Shelf is the useful place to add/manage items.
    if !UA_ModuleEnabled("Floater") || !UA_FB_ProviderEnabled("shelf")
        return UA_Shelf_Show()
    spec := UA_FP_ShelfSpec()
    if !(spec is Map)
        return UA_Shelf_Show()
    if !IsObject(UA_Floater_Gui)
        UA_Floater_Show()
    if !IsObject(UA_Floater_Gui)
        return UA_Shelf_Show()
    UA_FH_Cancel()
    UA_FS_CloseAll()
    if UA_Floater_Expanded
        UA_Floater_Render(false)
    Critical
    UA_FB_ClearDismissedProvider("shelf")
    spec["initialState"] := "expanded"
    bubble := UA_FB_MergeOrCreate("shelf", spec)
    if !IsObject(bubble)
        return false
    bubble["scroll"] := 0
    UA_BC_Expand(bubble["id"], false)
    return true
}

UA_FP_IsShelfBubbleAction(item) {
    return item is Map && item.Get("type", "") = "ua_action"
        && item.Get("action", "") = "shelf_bubble"
}

; Use the shared native menu helper so selection works from a
; non-activating icon/row, with outside-dismiss timers suspended.
UA_FP_ShelfIconMenu(*) {
    if UA_Floater_MenuState.Open || !UA_ModuleEnabled("Shelf")
        return
    UA_Floater_MenuState.Open := true
    choice := 0
    try choice := UA_Popup_Choose(["Open full Shelf"])
    catch as err
        UA_Diag_Record("Floater Shelf", "Open Shelf icon menu", err)
    finally {
        UA_Floater_MenuState.Open := false
        UA_FH_RequestClose()
    }
    if choice = 1 {
        UA_FH_Cancel()
        UA_FS_CloseAll()
        UA_Shelf_Show()
    }
}

;--- Clipboard File Queue ----------------------------------------------

UA_FP_QueueSpec() {
    global UA_ClipQueue
    items := []
    for queued in UA_ClipQueue {
        SplitPath(queued.path, &name)
        items.Push(Map("label", (name != "" ? name : queued.path) "  [" queued.mode "]",
            "path", queued.path))
    }
    if !items.Length
        return 0
    return Map("title", "File Queue", "items", items, "kind", "files",
        "groupKey", "queue", "priority", "normal",
        "actions", [
            Map("type", "ua_action", "label", "Paste queue here", "action", "queue_paste"),
            Map("type", "ua_action", "label", "Clear queue", "action", "queue_clear")
        ])
}

;--- Quick Capture Inbox ------------------------------------------------

UA_FP_InboxSpec() {
    today := FormatTime(, "yyyy-MM-dd"), compact := FormatTime(, "yyyyMMdd")
    count := 0
    ; Old daily files include legacy Quick Captures and Sticky Notes.
    legacy := UA_GetInboxDir() "\Inbox-" today ".md"
    if FileExist(legacy) {
        try {
            content := FileRead(legacy, "UTF-8")
            Loop Parse, content, "`n"
                if SubStr(Trim(A_LoopField), 1, 3) = "## "
                    count++
        } catch as err
            UA_Diag_Record("Floater", "Count Inbox entries", err)
    }
    ; New per-capture notes are counted by filename; no payload is read.
    for folder in UA_QC_StorageDirs() {
        if !DirExist(folder)
            continue
        Loop Files, folder "\Capture-" compact "-*.md", "F"
            count++
        inboxPath := folder "\Inbox.md"
        if FileExist(inboxPath) {
            try {
                activeDate := ""
                Loop Parse, UA_QC_NormalizeText(FileRead(inboxPath, "UTF-8")), "`n" {
                    line := Trim(A_LoopField, "`r")
                    if RegExMatch(line, "^## (\d{4}-\d{2}-\d{2})$", &dateMatch) {
                        activeDate := dateMatch[1]
                        continue
                    }
                    if activeDate = today && (RegExMatch(line, "^- \[ \] ")
                        || RegExMatch(line, "^### Note - \d{2}:\d{2}:\d{2}$"))
                        count++
                }
            } catch as err
                UA_Diag_Record("Floater", "Count shared Inbox", err)
        }
    }
    if !count
        return 0
    return Map("title", "Today's Inbox", "kind", "info",
        "text", count " capture" (count = 1 ? "" : "s") " today",
        "groupKey", "inbox", "priority", "normal",
        "actions", [Map("type", "ua_action", "label", "Open Inbox", "action", "open_inbox")])
}

;--- Status bridge -------------------------------------------------------

UA_FP_StatusBubble(source, state, message, progress := -1) {
    providers := UA_Floater_Config.Get("providers", 0)
    if providers is Map && !providers.Get("bridgeStatus", true)
        return
    if !InStr("|blocked|needs_input|complete|", "|" state "|")
        return
    text := message != "" ? message : state
    if progress >= 0
        text .= " (" Round(progress) "%)"
    UA_FB_Publish("status:" source, Map("title", source, "text", text,
        "kind", "info", "groupKey", state,
        "priority", state = "complete" ? "normal" : "attention"))
}

;--- Recent exports ------------------------------------------------------
; Scan watched folders every second, optionally including subfolders. Parent
; directory timestamps do not reliably reflect edits in redirected folders.

UA_FP_ExportFolders() {
    global UA_Floater_Config
    providers := UA_Floater_Config.Get("providers", 0)
    if !(providers is Map)
        return []
    folders := providers.Get("exportFolders", [])
    result := []
    if folders is Array
        for folder in folders
            if folder is String && Trim(folder) != ""
                result.Push(Trim(folder))
    return result
}

UA_FP_StartExportWatch() {
    global UA_FP_ExportTimer, UA_FP_ExportWatch
    if !UA_ModuleEnabled("Floater") {
        UA_FP_StopExportWatch()
        return
    }
    folders := UA_FP_ExportFolders()
    active := Map()
    for folder in folders {
        if !DirExist(folder)
            continue
        key := StrLower(RTrim(folder, "\"))
        active[key] := true
        includeSubfolders := UA_FP_IncludeSubfolders(folder)
        excludes := UA_FP_ExcludeMasks(folder)
        exclusionKey := Json.stringify(excludes, 0)
        if !UA_FP_ExportWatch.Has(key)
            || UA_FP_ExportWatch[key].Get("includeSubfolders", false) != includeSubfolders
            || UA_FP_ExportWatch[key].Get("exclusionKey", "") != exclusionKey {
            ; Baseline immediately, not on the first delayed tick: changes
            ; just after saving a watch folder must not be swallowed.
            try {
                started := UA_Diag_NowMs()
                snapshot := UA_FP_ExportSnapshot(folder, includeSubfolders, excludes)
                UA_Diag_PerfRecord("Watched folder baseline (ms)", UA_Diag_NowMs() - started)
                UA_Diag_PerfRecord("Watched baseline entries (count)", snapshot.Count)
                UA_FP_ExportWatch[key] := Map(
                    "known", snapshot,
                    "includeSubfolders", includeSubfolders,
                    "excludes", excludes, "exclusionKey", exclusionKey,
                    "pending", Map(), "ready", Map(), "readySince", 0, "readyLast", 0, "readyCount", 0,
                    "lastScan", A_TickCount,
                    "batchSeq", UA_FP_ExportWatch.Has(key) ? UA_FP_ExportWatch[key].Get("batchSeq", 0) : 0,
                    "lastPublished", 0, "lastError", "")
            } catch as err
                UA_Diag_Record("Floater exports", "Baseline watched folder", err)
        }
    }
    for key in UA_FP_ExportWatch.Clone()
        if !active.Has(key)
            UA_FP_ExportWatch.Delete(key)
    if active.Count {
        UA_FP_SetWatchInterval(1000)
    } else
        UA_FP_StopExportWatch()
}

UA_FP_SetWatchInterval(intervalMs) {
    global UA_FP_ExportTimer, UA_FP_ExportTimerInterval
    if UA_FP_ExportTimer && UA_FP_ExportTimerInterval = intervalMs
        return
    UA_FP_ExportTimer := true
    UA_FP_ExportTimerInterval := intervalMs
    SetTimer(UA_FP_WatchTick, intervalMs)
}

UA_FP_StopExportWatch() {
    global UA_FP_ExportTimer, UA_FP_ExportTimerInterval, UA_FP_ExportWatch
    if UA_FP_ExportTimer {
        UA_FP_ExportTimer := false
        UA_FP_ExportTimerInterval := 0
        SetTimer(UA_FP_WatchTick, 0)
    }
    ; An explicit disable/re-enable should establish a fresh baseline.
    UA_FP_ExportWatch := Map()
}

UA_FP_ShowSettings(*) {
    global UA_Floater_Config, UA_Floater_ConfigFile
    global UA_FP_SettingsGui, UA_FP_SettingsList
    if IsObject(UA_FP_SettingsGui) {
        UA_FP_SettingsGui.Show()
        return
    }
    stored := UA_FP_SettingAll()
    baseline := UA_Floater_SettingsSnapshot(["providers"])
    draft := UA_Item_Clone(stored["exportFolders"])
    recursiveDraft := Map(), exclusionDraft := Map(), activeExportFolder := ""
    for folder in stored["exportSubfolders"]
        recursiveDraft[StrLower(RTrim(folder, "\"))] := true
    for folder, masks in stored["exportExcludes"] {
        patternText := ""
        for mask in masks
            patternText .= (patternText = "" ? "" : "; ") mask
        exclusionDraft[folder] := patternText
    }
    g := Gui(UA_Floater_SettingsDialogOptions(), "Floater providers")
    Theme.ApplyWindow(g)
    g.SetFont("s9", "Segoe UI")
    g.MarginX := 12, g.MarginY := 12
    g.AddText("w470", "Watch a parent folder directly, or enable child folders for recursive monitoring.")
    list := g.AddListView("w470 h150 -Multi", ["Watched folder", "Children", "Excluded masks"])
    list.ModifyCol(1, 269), list.ModifyCol(2, 69), list.ModifyCol(3, 125)
    list.OnEvent("ItemSelect", SelectedFolder)
    ; ItemSelect is suppressed by ListView.Modify(). A click on the
    ; already-selected first row must also activate its detail controls.
    list.OnEvent("Click", (control, row, *) => row ? SelectFolder(row) : 0)
    childCheck := g.AddCheckBox("xm y+8 w470 Disabled", "Watch in child folders (off = parent folder only)")
    childCheck.OnEvent("Click", ChildFoldersChanged)
    g.AddText("xm y+9 w470", "Exclude files in selected folder (comma or semicolon separated)")
    excludeEdit := g.AddEdit("xm y+4 w470 Disabled", "")
    excludeEdit.OnEvent("Change", ExclusionsChanged)
    g.AddText("xm y+3 w470 c" Theme.Get("TextSecondary"),
        "Examples: *.psd; *.log; backup-*; Thumbs.db. Matches filenames, not paths.")
    g.AddText("xm y+10 w280", "Notification grouping (seconds, 0 = off)")
    cooldown := g.AddEdit("x+8 w64 Number", stored["watchCooldownSeconds"])
    g.AddText("xm y+3 w470 c" Theme.Get("TextSecondary"),
        "First stable change notifies immediately; later changes update the same batch.")
    bridge := g.AddCheckBox("xm y+10 w470", "Surface blocked / completion statuses as bubbles")
    bridge.Value := stored["bridgeStatus"]
    status := g.AddText("xm y+10 w470 h45 c" Theme.Get("TextSecondary"), "")
    g.AddButton("xm y+4 w120", "Add folder...").OnEvent("Click", (*) => Add())
    g.AddButton("x+8 w120", "Remove selected").OnEvent("Click", (*) => Remove())
    g.AddButton("xm y+8 w110", "Check watches").OnEvent("Click", (*) => CheckWatches())
    g.AddButton("x+8 w122", "Test notification").OnEvent("Click", (*) => TestNotification())
    g.AddButton("xm y+8 w100 Default", "Save").OnEvent("Click", (*) => Save())
    g.AddButton("x+8 w90", "Cancel").OnEvent("Click", (*) => Close())
    g.OnEvent("Close", (*) => Close())
    UA_FP_SettingsGui := g, UA_FP_SettingsList := list
    Refresh()
    if draft.Length {
        list.Modify(1, "Select Focus Vis")
        SelectFolder(1)
    }
    status.Text := UA_FP_WatchDiagnostics()
    g.Show("w520")
    Theme.ApplyControls(g)

    Refresh() {
        activeExportFolder := ""
        list.Delete()
        for folder in draft {
            key := StrLower(RTrim(folder, "\"))
            masks := exclusionDraft.Get(key, "")
            list.Add("", folder, recursiveDraft.Get(key, false) ? "Yes" : "No",
                masks = "" ? "None" : masks)
        }
        childCheck.Value := false
        childCheck.Enabled := false
        excludeEdit.Value := ""
        excludeEdit.Enabled := false
    }
    SelectFolder(row) {
        if row < 1 || row > list.GetCount() {
            activeExportFolder := ""
            childCheck.Enabled := false
            childCheck.Value := false
            excludeEdit.Enabled := false
            excludeEdit.Value := ""
            return
        }
        activeExportFolder := StrLower(RTrim(list.GetText(row, 1), "\"))
        childCheck.Enabled := activeExportFolder != ""
        childCheck.Value := !!recursiveDraft.Get(activeExportFolder, false)
        excludeEdit.Enabled := activeExportFolder != ""
        excludeEdit.Value := exclusionDraft.Get(activeExportFolder, "")
    }
    SelectedFolder(control, row, selected) {
        if selected
            SelectFolder(row)
    }
    ExclusionsChanged(*) {
        if activeExportFolder = ""
            return
        exclusionDraft[activeExportFolder] := excludeEdit.Value
        row := list.GetNext()
        if row && StrLower(RTrim(list.GetText(row, 1), "\")) = activeExportFolder
            list.Modify(row, "Col3", excludeEdit.Value = "" ? "None" : excludeEdit.Value)
    }
    ChildFoldersChanged(*) {
        if activeExportFolder = ""
            return
        recursiveDraft[activeExportFolder] := !!childCheck.Value
        row := list.GetNext()
        if row && StrLower(RTrim(list.GetText(row, 1), "\")) = activeExportFolder
            list.Modify(row, "Col2", childCheck.Value ? "Yes" : "No")
    }
    Add() {
        folder := FileSelect("D",, "Choose a folder to watch for new exports")
        if folder = ""
            return
        key := StrLower(RTrim(folder, "\"))
        for existing in draft
            if StrLower(RTrim(existing, "\")) = key {
                status.Text := "This folder is already watched."
                return
            }
        draft.Push(folder)
        Refresh()
        list.Modify(draft.Length, "Select Focus Vis")
        SelectFolder(draft.Length)
    }
    Remove() {
        row := list.GetNext()
        if row {
            key := StrLower(RTrim(draft[row], "\"))
            draft.RemoveAt(row)
            if recursiveDraft.Has(key)
                recursiveDraft.Delete(key)
            if exclusionDraft.Has(key)
                exclusionDraft.Delete(key)
            Refresh()
            if draft.Length {
                nextRow := Min(row, draft.Length)
                list.Modify(nextRow, "Select Focus Vis")
                SelectFolder(nextRow)
            }
        }
    }
    CheckWatches() {
        try {
            UA_FP_WatchTick(true)
            status.Text := UA_FP_WatchDiagnostics()
        } catch as err
            status.Text := "Watch check failed: " err.Message
    }
    TestNotification() {
        try {
            UA_FB_Publish("watch-test", Map("title", "Floater notification test",
                "text", "If this bubble appears, bubble display is working.",
                "kind", "info", "priority", "attention",
                "initialState", "expanded", "groupKey", "test|" A_TickCount))
            status.Text := "Test submitted. " UA_FP_WatchDiagnostics()
        } catch as err {
            UA_Diag_Record("Floater exports", "Test notification", err)
            status.Text := "Notification test failed: " err.Message
        }
    }
    Save() {
        global UA_Floater_Config
        try {
            UA_Floater_RequireUnchanged(["providers"], baseline)
            candidate := UA_Item_Clone(UA_Floater_Config)
            providers := candidate.Has("providers") && candidate["providers"] is Map
                ? candidate["providers"] : UA_FP_DefaultProviders()
            providers["exportFolders"] := draft
            providers["exportSubfolders"] := []
            providers["exportExcludes"] := Map()
            for folder in draft {
                key := StrLower(RTrim(folder, "\"))
                if recursiveDraft.Get(key, false)
                    providers["exportSubfolders"].Push(folder)
                masks := UA_FP_ParseMasks(exclusionDraft.Get(key, ""))
                if masks.Length
                    providers["exportExcludes"][key] := masks
            }
            providers["watchCooldownSeconds"] := Integer(cooldown.Value)
            providers["bridgeStatus"] := !!bridge.Value
            candidate["providers"] := providers
            UA_Floater_Validate(candidate)
            UA_Config_Write(UA_Floater_ConfigFile, candidate)
            UA_Floater_Config := candidate
            UA_FP_StartExportWatch()
            Close()
        } catch as err
            status.Text := err.Message
    }
    Close() {
        global UA_FP_SettingsGui
        g.Destroy()
        UA_FP_SettingsGui := 0
    }
}

UA_FP_WatchDiagnostics() {
    global UA_FP_ExportWatch, UA_FP_ExportTimer
    monitored := UA_FP_ExportWatch.Count, pendingCount := 0, publishedCount := 0
    lastError := ""
    for key, state in UA_FP_ExportWatch {
        pendingCount += state["pending"].Count + state.Get("ready", Map()).Count
        publishedCount += state.Get("batchSeq", 0)
        if state.Get("lastError", "") != ""
            lastError := state["lastError"]
    }
    summary := "Active folders: " monitored
        . " | Pending writes: " pendingCount
        . " | Batches published: " publishedCount
        . (UA_FP_ExportTimer ? " | Checking every " Round(UA_FP_ExportTimerInterval / 1000) "s (adaptive)" : " | Watcher stopped")
    if lastError != ""
        summary .= "`nLast scan error: " lastError
    return summary
}

UA_FP_SettingAll() {
    global UA_Floater_Config
    defaults := UA_FP_DefaultProviders()
    stored := UA_Floater_Config.Get("providers", 0)
    result := Map()
    for key, value in defaults
        result[key] := (stored is Map) ? stored.Get(key, value) : value
    return result
}

; A state owns its handle. Replacing or removing that state releases it.
class UA_FP_ChangeSignal {
    handle := 0

    __New(folder, recursive) {
        ; Preserve ordinary polling for network and removable storage.
        if !RegExMatch(folder, "i)^[a-z]:\\") || DriveGetType(SubStr(folder, 1, 3)) != "Fixed"
            return
        ; Names, directory names, attributes, size, last write and creation.
        h := DllCall("kernel32\FindFirstChangeNotificationW", "Str", folder,
            "Int", recursive, "UInt", 0x5F, "Ptr")
        if h && h != -1
            this.handle := h
    }

    __Delete() {
        if this.handle
            DllCall("kernel32\FindCloseChangeNotification", "Ptr", this.handle)
    }

    Changed() {
        if !this.handle
            return true
        result := DllCall("kernel32\WaitForSingleObject", "Ptr", this.handle, "UInt", 0, "UInt")
        if result = 258 ; WAIT_TIMEOUT
            return false
        ; Rearm before scanning so changes during the scan remain visible.
        if result != 0 || !DllCall("kernel32\FindNextChangeNotification", "Ptr", this.handle) {
            DllCall("kernel32\FindCloseChangeNotification", "Ptr", this.handle)
            this.handle := 0
        }
        return true
    }
}

UA_FP_ScanDue(folder, state, force := false) {
    ; First tick always scans to cover the gap since the synchronous baseline.
    if !state.Has("signal") {
        state["signal"] := 0
        try state["signal"] := UA_FP_ChangeSignal(folder, state.Get("includeSubfolders", false))
        return true
    }
    signal := state["signal"]
    elapsed := A_TickCount - state["lastScan"]
    return !signal || signal.Changed() || force || state["pending"].Count
        || state["ready"].Count || state["lastError"] != "" || elapsed < 0 || elapsed >= 30000
}

UA_FP_WatchTick(force := false) {
    global UA_FP_ExportWatch, UA_FP_ExportScanBusy
    if UA_FP_ExportScanBusy || !UA_ModuleEnabled("Floater")
        return
    UA_FP_ExportScanBusy := true
    hasActiveWrites := false
    try {
        for folder in UA_FP_ExportFolders() {
            key := StrLower(RTrim(folder, "\"))
            if !DirExist(folder) {
                if UA_FP_ExportWatch.Has(key) && UA_FP_ExportWatch[key].Has("signal")
                    UA_FP_ExportWatch[key].Delete("signal")
                continue
            }
            if !UA_FP_ExportWatch.Has(key) {
                ; Folder became available after the watcher was configured.
                try {
                    started := UA_Diag_NowMs()
                    recursive := UA_FP_IncludeSubfolders(folder)
                    excludes := UA_FP_ExcludeMasks(folder)
                    snapshot := UA_FP_ExportSnapshot(folder, recursive, excludes)
                    UA_Diag_PerfRecord("Watched folder baseline (ms)", UA_Diag_NowMs() - started)
                    UA_Diag_PerfRecord("Watched baseline entries (count)", snapshot.Count)
                    UA_FP_ExportWatch[key] := Map(
                        "known", snapshot, "includeSubfolders", recursive,
                        "excludes", excludes, "exclusionKey", Json.stringify(excludes, 0),
                        "pending", Map(), "ready", Map(), "readySince", 0, "readyLast", 0, "readyCount", 0,
                        "lastScan", A_TickCount, "batchSeq", 0,
                        "lastPublished", 0, "lastError", "")
                } catch as err {
                    UA_Diag_Record("Floater exports", "Baseline newly available folder", err)
                }
                hasActiveWrites := true
                continue
            }
            state := UA_FP_ExportWatch[key]
            if !UA_FP_ScanDue(folder, state, force) {
                UA_Diag_PerfRecord("Watched folder skipped (count)", 1)
                continue
            }
            state["lastScan"] := A_TickCount
            started := UA_Diag_NowMs()
            try {
                UA_FP_ScanExportFolder(folder, state)
                state["lastError"] := ""
                if state["pending"].Count || state.Get("ready", Map()).Count
                    hasActiveWrites := true
            } catch as err {
                state["lastError"] := err.Message
                UA_Diag_Record("Floater exports", "Scan watched folder", err)
            } finally {
                UA_Diag_PerfRecord("Watched folder scan (ms)", UA_Diag_NowMs() - started)
                UA_Diag_PerfRecord("Watched folder entries (count)", state["known"].Count)
            }
        }
        if UA_FP_ExportTimer && UA_ModuleEnabled("Floater")
            UA_FP_SetWatchInterval(hasActiveWrites ? 1000 : 3000)
    } finally UA_FP_ExportScanBusy := false
}

UA_FP_WatchCooldownMs() {
    global UA_Floater_Config
    providers := UA_Floater_Config.Get("providers", 0)
    return (providers is Map ? providers.Get("watchCooldownSeconds", 15) : 15) * 1000
}

UA_FP_IncludeSubfolders(folder) {
    global UA_Floater_Config
    providers := UA_Floater_Config.Get("providers", 0)
    if !(providers is Map)
        return false
    key := StrLower(RTrim(folder, "\"))
    for recursiveFolder in providers.Get("exportSubfolders", [])
        if StrLower(RTrim(recursiveFolder, "\")) = key
            return true
    return false
}

UA_FP_IsTempFile(name) {
    if SubStr(name, 1, 2) = "~$" || SubStr(name, 1, 1) = "."
        return true
    ext := ""
    SplitPath(name, , , &ext)
    return InStr("|tmp|temp|crdownload|part|partial|download|jpcmd|",
        "|" StrLower(ext) "|") > 0
}

; Map path -> {path, signature}. Entry identity, not modified-time order,
; detects a copied old file while avoiding replay of existing files.
UA_FP_ExportSnapshot(folder, includeSubfolders := false, excludes := 0, known := 0) {
    if !(excludes is Array)
        excludes := UA_FP_ExcludeMasks(folder)
    excludeExpressions := UA_FP_CompileMasks(excludes)
    useKnown := known is Map
    recentCutoff := DateAdd(A_Now, -5, "Seconds")
    items := Map()
    attributes := Buffer(36, 0)  ; reuse for files requiring sub-second metadata
    directories := [folder]
    while directories.Length {
        directory := directories.Pop()
        Loop Files, directory "\*", "FD" {
            if InStr(A_LoopFileAttrib, "H") || InStr(A_LoopFileAttrib, "S")
                continue
            if UA_FP_IsTempFile(A_LoopFileName) || UA_FP_ExcludeMatchPrepared(A_LoopFileName, excludeExpressions)
                continue
            ; Do not follow junctions/symlinks outside the watch root or
            ; back into an ancestor. Still expose the link as an item.
            if includeSubfolders && InStr(A_LoopFileAttrib, "D") && !InStr(A_LoopFileAttrib, "L")
                directories.Push(A_LoopFileFullPath)
            try {
                entryKey := StrLower(A_LoopFileFullPath)
                if InStr(A_LoopFileAttrib, "D") {
                    ; Child-file writes change directory timestamps. Tracking
                    ; directory identity only avoids false shallow-watch alerts.
                    signature := A_LoopFileAttrib "|directory"
                    coarse := signature
                } else {
                    size := A_LoopFileSize
                    mtime := A_LoopFileTimeModified
                    ctime := A_LoopFileTimeCreated
                    coarse := A_LoopFileAttrib "|" size "|" mtime "|" ctime
                    ; Reuse the cached sub-second signature when the file has
                    ; not changed and is outside the 5s sub-second write window.
                    if useKnown && known.Has(entryKey)
                        && known[entryKey].Get("coarse", "") = coarse
                        && mtime < recentCutoff {
                        signature := known[entryKey]["signature"]
                    } else {
                        ; Native FILETIME retains sub-second changes in same-sized
                        ; files. Avoid the native metadata call for directories.
                        if DllCall("GetFileAttributesExW", "WStr", A_LoopFileFullPath,
                            "Int", 0, "Ptr", attributes.Ptr, "Int") {
                            mtime := NumGet(attributes, 20, "Int64")
                            ctime := NumGet(attributes, 4, "Int64")
                        }
                        signature := A_LoopFileAttrib "|" size "|" mtime "|" ctime
                    }
                }
                items[entryKey] := Map("path", A_LoopFileFullPath,
                    "signature", signature, "coarse", coarse)
                ; Yield between large batches so wheel and keyboard hotkeys
                ; can interrupt slow local/network folder enumeration.
                if Mod(items.Count, 128) = 0
                    Sleep(0)
            }
        }
    }
    return items
}

UA_FP_NotificationTarget(folder, path) {
    ; Show one parent-level item for a recursive subtree, not every child.
    root := RTrim(folder, "\")
    relative := SubStr(path, StrLen(root) + 2)
    split := InStr(relative, "\")
    return split ? root "\" SubStr(relative, 1, split - 1) : path
}

UA_FP_FlushWatch(folder, state, now := 0) {
    if !now
        now := A_TickCount
    ready := state.Get("ready", Map())
    if !ready.Count
        return
    cooldown := UA_FP_WatchCooldownMs()
    ; Leading-edge notification: group subsequent stable changes within a
    ; fixed window, never delay the first notification waiting for silence.
    merge := cooldown > 0 && state.Get("batchSeq", 0) > 0
        && state.Has("groupStarted") && now - state["groupStarted"] < cooldown
    grouped := merge ? state.Get("groupPaths", Map()).Clone() : Map()
    for key, path in ready
        grouped[key] := path
    count := (merge ? state.Get("groupCount", 0) : 0) + state.Get("readyCount", ready.Count)
    paths := []
    for _, path in grouped
        if FileExist(path)
            paths.Push(path)
    ; Preserve every still-existing changed path. The bubble virtualizes
    ; its visible rows and scrolls, so larger batches remain interactive.
    ; Fall back to the watched folder only when all changed paths disappeared
    ; before publication (for example, a file was moved during the cooldown).
    if !paths.Length
        paths := [folder]
    SplitPath(folder, &folderName)
    name := folderName != "" ? folderName : folder
    title := count " new or changed item" (count = 1 ? "" : "s") " in " name
    seq := state.Get("batchSeq", 0) + (merge ? 0 : 1)
    ; Publish only once per group; later updates never re-open a hidden
    ; bubble or restart its display clock. Keep ready data on failure.
    UA_FB_PublishFiles("exports", title, paths, "exports|" StrLower(folder) "|" seq, merge, true, count)
    state["batchSeq"] := seq
    if !merge
        state["groupStarted"] := now
    state["groupPaths"] := grouped
    state["groupCount"] := count
    state["lastPublished"] := now
    state["ready"] := Map()
    state["readySince"] := 0
    state["readyLast"] := 0
    state["readyCount"] := 0
}

UA_FP_ScanExportFolder(folder, state) {
    known := state["known"]
    current := UA_FP_ExportSnapshot(folder, state.Get("includeSubfolders", false),
        state.Get("excludes", UA_FP_ExcludeMasks(folder)), known)
    pending := state["pending"], ready := []
    for key, entry in current {
        signature := entry["signature"]
        if known.Has(key) && known[key]["signature"] = signature {
            if pending.Has(key)
                pending.Delete(key)
            continue
        }
        if !pending.Has(key) || pending[key]["signature"] != signature {
            pending[key] := Map("signature", signature, "observations", 1)
            continue
        }
        pending[key]["observations"] += 1
        if pending[key]["observations"] < 2
            continue
        ; A stable write is acknowledged and queued for one combined notice.
        ready.Push(entry["path"])
    }
    for key in known.Clone()
        if !current.Has(key)
            known.Delete(key)
    for key in pending.Clone()
        if !current.Has(key)
            pending.Delete(key)
    now := A_TickCount
    if ready.Length {
        if !state.Has("ready")
            state["ready"] := Map()
        if !state.Get("readySince", 0)
            state["readySince"] := now
        state["readyLast"] := now
        for path in ready {
            target := UA_FP_NotificationTarget(folder, path)
            state["ready"][StrLower(target)] := target
            state["readyCount"] := state.Get("readyCount", 0) + 1
            key := StrLower(path)
            known[key] := current[key]
            pending.Delete(key)
        }
    }
    UA_FP_FlushWatch(folder, state, now)
}

; Grouping helper (pure): files whose timestamps fall within the window
; of the first entry form one export batch.
UA_FP_ChooseGroups(files, windowSeconds := 3) {
    groups := []
    for entryFile in files {
        placed := false
        for group in groups
            if Abs(entryFile["time"] - group["time"]) <= windowSeconds {
                group["paths"].Push(entryFile["path"])
                placed := true
                break
            }
        if !placed
            groups.Push(Map("time", entryFile["time"], "paths", [entryFile["path"]]))
    }
    return groups
}
