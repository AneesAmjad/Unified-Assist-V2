; Bounded error journal with explicit, context-preserving retries. Error records
; persist; executable retry callbacks exist only in the current script session.
global UA_Diag_Entries := []
global UA_Diag_Retries := Map()
global UA_Diag_Gui := 0
global UA_Diag_List := 0
global UA_Diag_Search := 0
global UA_Diag_Detail := 0
global UA_Diag_RetryButton := 0
global UA_Diag_Rows := []
global UA_Diag_LogPath := ""
global UA_Diag_Generation := 0
global UA_Diag_LastSave := 0
global UA_Diag_LastNotice := 0
global UA_Diag_Building := false
global UA_Diag_Performance := Map()
global UA_Diag_PerfResetTick := A_TickCount
global UA_Diag_ExclusiveBusy := Map()

; High-resolution monotonic clock in milliseconds (sub-millisecond precision)
; for diagnostics snapshots without A_TickCount's ~15.6 ms step size.
UA_Diag_NowMs() {
    static freq := 0
    if !freq {
        f := 0
        DllCall("kernel32\QueryPerformanceFrequency", "Int64*", &f)
        freq := f ? f / 1000.0 : 1
    }
    count := 0
    DllCall("kernel32\QueryPerformanceCounter", "Int64*", &count)
    return count / freq
}

; In-memory, bounded aggregate measurements. No filenames, paths or input
; contents are recorded, and measurement never writes to disk on hot paths.
UA_Diag_PerfRecord(name, elapsedMs) {
    global UA_Diag_Performance
    if !IsNumber(elapsedMs)
        return
    if !UA_Diag_Performance.Has(name)
        UA_Diag_Performance[name] := Map("count", 0, "total", 0.0, "max", 0.0, "last", 0.0)
    entry := UA_Diag_Performance[name]
    entry["count"]++
    entry["total"] += elapsedMs
    entry["max"] := Max(entry["max"], elapsedMs)
    entry["last"] := elapsedMs
}

UA_Diag_StartupStep(name) {
    global UA_StartupStep
    now := UA_Diag_NowMs()
    UA_Diag_PerfRecord("Startup " name " (ms)", now - UA_StartupStep)
    UA_StartupStep := now
}

UA_Diag_FormatDuration(ms) {
    totalSec := Max(0, Floor(ms / 1000))
    hours := Floor(totalSec / 3600)
    minutes := Floor(Mod(totalSec, 3600) / 60)
    seconds := Mod(totalSec, 60)
    if hours > 0
        return hours "h " minutes "m " seconds "s"
    if minutes > 0
        return minutes "m " seconds "s"
    return seconds "s"
}

UA_Diag_ProcessResources() {
    ; Collected on demand, never from animation or hotkey threads.
    process := DllCall("GetCurrentProcess", "Ptr")
    output := ""
    try {
        size := A_PtrSize = 8 ? 80 : 44
        counters := Buffer(size, 0)
        NumPut("UInt", size, counters)
        if DllCall("psapi\GetProcessMemoryInfo", "Ptr", process,
            "Ptr", counters, "UInt", size, "Int") {
            peakWS := NumGet(counters, 8, "UPtr")
            workingSet := NumGet(counters, A_PtrSize = 8 ? 16 : 12, "UPtr")
            privateBytes := NumGet(counters, A_PtrSize = 8 ? 72 : 40, "UPtr")
            output .= "Working set: " Round(workingSet / 1048576, 1) " MiB"
                . " (peak " Round(peakWS / 1048576, 1) " MiB)"
                . " | Private: " Round(privateBytes / 1048576, 1) " MiB`n"
        }
        gdi := DllCall("user32\GetGuiResources", "Ptr", process, "UInt", 0, "UInt")
        userObjects := DllCall("user32\GetGuiResources", "Ptr", process, "UInt", 1, "UInt")
        output .= "GDI handles: " gdi " | USER handles: " userObjects "`n"
    } catch {
        output .= "Process resource counters unavailable.`n"
    }
    return output
}

UA_Diag_PerfReport() {
    global UA_Diag_Performance, UA_Diag_PerfResetTick, UA_StartupTick
    baseTick := IsSet(UA_StartupTick) ? UA_StartupTick : UA_Diag_PerfResetTick
    uptimeMs := Max(0, A_TickCount - baseTick)
    windowMs := Max(1, A_TickCount - UA_Diag_PerfResetTick)
    windowMin := windowMs / 60000.0
    report := "Unified Assist runtime performance (current session)`n"
        . "Uptime: " UA_Diag_FormatDuration(uptimeMs)
    if UA_Diag_PerfResetTick > baseTick
        report .= " (counters reset " UA_Diag_FormatDuration(windowMs) " ago)"
    report .= "`n" . UA_Diag_ProcessResources()
    try {
        floaterRecovery := UA_Floater_TopmostDiagnostic()
        if floaterRecovery != ""
            report .= "Last Floater recovery: " floaterRecovery "`n"
    }
    report .= "Operation | Calls | Calls/min | Avg | Max | Last`n"
    if !UA_Diag_Performance.Count
        return report . "(No measurements yet)"
    for name, entry in UA_Diag_Performance {
        rate := Round(entry["count"] / windowMin, 1)
        avg := Round(entry["total"] / entry["count"], 2)
        report .= name " | " entry["count"] " | " rate " | "
            . avg " | " Round(entry["max"], 2) " | " Round(entry["last"], 2) "`n"
    }
    return report
}

UA_Diag_CopyPerformance(*) {
    A_Clipboard := UA_Diag_PerfReport()
    ToolTip("Performance snapshot copied (this session).")
    SetTimer(() => ToolTip(), -1800)
}

UA_Diag_ResetPerformance(*) {
    global UA_Diag_Performance, UA_Diag_PerfResetTick
    UA_Diag_Performance := Map()
    UA_Diag_PerfResetTick := A_TickCount
    ToolTip("Performance counters reset.")
    SetTimer(() => ToolTip(), -1800)
}


UA_Diag_Init() {
    static initialized := false
    if initialized
        return
    initialized := true
    UA_Diag_Load()
    OnError(UA_Diag_OnError)
    OnExit(UA_Diag_Flush)
}

UA_Diag_ModuleFromFile(file) {
    SplitPath(file, , , , &stem)
    names := Map("moduleManager", "Module Manager", "sharedUtils", "Shared Utilities", "theme", "Theme",
        "settings", "Settings", "diagnostics", "Diagnostics", "PieLauncher", "Pie Launcher",
        "HotCorners", "Hot Corners", "scrollAnywhere", "Scroll Anywhere", "archivefiles", "Archive Files",
        "pictureInPicture", "Picture in Picture",
        "actionPalette", "Action Palette", "quickAccessPopup", "Quick Access Popup", "minimizeToTray", "Minimize To Tray",
        "clipboardQueue", "Clipboard Queue", "fileTriageMode", "File Triage Mode", "triageSorting", "File Triage Mode", "quickCaptureInbox", "Quick Capture Inbox",
        "idleMouse", "Idle Mouse", "inputLock", "Input Lock", "inputLockWorker", "Input Lock", "localAI", "Local AI",
        "treeView", "Tree View", "shelf", "Shelf", "textSnippets", "Text Snippets", "advMultiLineCalc", "Advanced Calculator", "stickyNotes", "Sticky Notes",
        "folderManagement", "Folder Management", "windowManagement", "Window Management",
        "appWindowActions", "Window Management", "explorerContextMenu", "Explorer Context Menu",
        "wheelVolume", "Wheel Volume", "runningPrograms", "Running Programs", "instantSwitcher", "Instant Switching",
        "actionEngine", "Action Engine", "actionChains", "Action Chains", "actionChainsEditor", "Action Chains", "providerEngine", "Providers",
        "quickItemEditor", "Launcher Editor", "launcherEditor", "Launcher Editor",
        "Floater", "Floater", "floaterArtwork", "Floater", "floaterBubbles", "Floater",
        "floaterCharacters", "Floater", "floaterContainers", "Floater", "floaterDock", "Floater",
        "floaterDropTargets", "Floater", "floaterFileActions", "Floater", "floaterHover", "Floater",
        "floaterHoverDock", "Floater", "floaterInteractions", "Floater", "floaterLayout", "Floater",
        "floaterProviders", "Floater", "floaterSurfaces", "Floater", "ShelfDragDrop", "Shelf")
    return names.Get(stem, "Unified Assist")
}

UA_Diag_OnError(err, mode) {
    static recording := false
    if recording
        return 0
    recording := true
    try {
        UA_Diag_Record(UA_Diag_ModuleFromFile(err.File), "Unhandled " mode " error", err)
        UA_Diag_Flush()
    } catch {
        ; Diagnostics must not replace the original error if recording fails.
    } finally recording := false
    ; Preserve AHK's normal error handling, especially for startup failures.
    return 0
}

UA_Diag_Context(hwnd := 0, restoreMouse := false) {
    if !hwnd
        hwnd := WinExist("A")
    context := Map("Hwnd", hwnd, "Pid", 0, "RestoreMouse", restoreMouse, "X", 0, "Y", 0)
    try context["Pid"] := hwnd ? WinGetPID("ahk_id " hwnd) : 0
    if restoreMouse {
        oldMode := A_CoordModeMouse
        CoordMode("Mouse", "Screen")
        try MouseGetPos(&x, &y)
        finally CoordMode("Mouse", oldMode)
        context["X"] := x, context["Y"] := y
    }
    return context
}

UA_Diag_Run(module, action, callback, allowRetry := false, context := 0) {
    try {
        callback.Call()
        return true
    } catch as err {
        UA_Diag_Record(module, action, err, allowRetry ? callback : 0, context)
        return false
    }
}

; Shared tokenized lock for destructive file operations. Synchronous hotkeys
; acquire/release around their callback; background owners hold a token until
; their completion handler releases it.
UA_Diag_HotkeyExclusiveGroup(id) {
    static ids := Map("unpack_folder", true, "create_folder", true, "move_folder", true,
        "queue_paste", true)
    return ids.Has(id) ? "file-operations" : ""
}

UA_Diag_ExclusiveAcquire(group) {
    global UA_Diag_ExclusiveBusy
    previousCritical := Critical("On")
    try {
        if group = "" || UA_Diag_ExclusiveBusy.Has(group)
            return 0
        token := Map("Group", group)
        UA_Diag_ExclusiveBusy[group] := token
        return token
    } finally {
        Critical(previousCritical)
    }
}

; A stale completion callback must never release a newer operation's lease.
UA_Diag_ExclusiveRelease(group, token) {
    global UA_Diag_ExclusiveBusy
    previousCritical := Critical("On")
    try {
        if !IsObject(token) || !UA_Diag_ExclusiveBusy.Has(group)
            return false
        if ObjPtr(UA_Diag_ExclusiveBusy[group]) != ObjPtr(token)
            return false
        UA_Diag_ExclusiveBusy.Delete(group)
        return true
    } finally {
        Critical(previousCritical)
    }
}

UA_Diag_Hotkey(binding, hotkey) {
    module := binding["Module"] = "" ? "Unified Assist" : binding["Module"]
    group := UA_Diag_HotkeyExclusiveGroup(binding["Id"])
    token := 0
    if group != "" {
        token := UA_Diag_ExclusiveAcquire(group)
        if !IsObject(token) {
            ToolTip("Another file operation is still running.")
            SetTimer(() => ToolTip(), -1800)
            return false
        }
    }
    started := UA_Diag_NowMs()
    try {
        ; Never automatically retry operations that might have changed files.
        static safe := Map("calculator", 1, "advanced_calc", 1, "running_apps", 1, "palette", 1, "inbox", 1,
            "qap_mouse", 1, "qap_keyboard", 1, "qap_taskbar", 1, "explorer_go", 1, "pie_wheel", 1)
        context := UA_Diag_Context(0, binding["Id"] = "explorer_go" || binding["Id"] = "qap_taskbar")
        UA_Diag_PerfRecord("Shortcut preparation (ms)", UA_Diag_NowMs() - started)
        return UA_Diag_Run(module, binding["Label"], (*) => binding["Callback"].Call(hotkey), safe.Has(binding["Id"]), context)
    } finally {
        if IsObject(token)
            UA_Diag_ExclusiveRelease(group, token)
        UA_Diag_PerfRecord("Shortcut including handler (ms)", UA_Diag_NowMs() - started)
        ; Clear any modifier left logically down (without physical press) after
        ; Win/Ctrl/Alt/Shift hotkeys trigger focus changes like Win+A Quick Note.
        if RegExMatch(hotkey, "[#^!+]") && IsSet(UA_WM_ClearStaleModifiers)
            SetTimer(UA_WM_ClearStaleModifiers, -60)
    }
}

UA_Diag_Action(key, sourceHwnd := 0) {
    global UA_MM_ActionModules
    if !UA_MM_ActionEnabled(key)
        return UA_ExecuteActionImpl(key, sourceHwnd)
    module := UA_MM_ActionModules.Get(key, "Actions")
    started := UA_Diag_NowMs()
    label := UA_Action_Label(key)
    static safe := Map("calc", 1, "advanced_calc", 1, "open_inbox", 1, "open_explorer", 1,
        "action_palette", 1, "quick_access_popup", 1, "pie_launcher", 1, "running_programs", 1)
    context := UA_Diag_Context(sourceHwnd)
    UA_Diag_PerfRecord("Action preparation (ms)", UA_Diag_NowMs() - started)
    try return UA_Diag_Run(module, label, (*) => UA_ExecuteActionImpl(key, sourceHwnd), safe.Has(key), context)
    finally UA_Diag_PerfRecord("Action including handler (ms)", UA_Diag_NowMs() - started)
}

UA_Diag_Record(module, action, errorInfo, retry := 0, context := 0) {
    global UA_Diag_Entries, UA_Diag_Retries, UA_Diag_Generation, UA_Diag_LastSave, UA_Diag_LastNotice
    UA_Diag_Generation++
    message := IsObject(errorInfo) ? errorInfo.Message : String(errorInfo)
    details := message
    if IsObject(errorInfo) {
        try details .= "`r`n`r`nSource: " errorInfo.File ":" errorInfo.Line
        try details .= errorInfo.What != "" ? "`r`nOperation: " errorInfo.What : ""
        try details .= errorInfo.Extra != "" ? "`r`nDetails: " errorInfo.Extra : ""
        try details .= errorInfo.Stack != "" ? "`r`n`r`n" errorInfo.Stack : ""
    }
    entry := 0
    for index, previous in UA_Diag_Entries
        if previous["Module"] = module && previous["Action"] = action && previous["Message"] = message && previous["Status"] != "Retry succeeded" {
            entry := previous
            UA_Diag_Entries.RemoveAt(index)
            UA_Diag_Entries.Push(entry)
            break
        }
    if !IsObject(entry) {
        entry := Map("Id", A_Now "-" A_TickCount "-" Random(1000, 9999), "Module", module, "Action", action,
            "Message", message, "Details", details, "Time", "", "Count", 0, "Status", "Failed")
        UA_Diag_Entries.Push(entry)
    }
    entry["Time"] := FormatTime(, "yyyy-MM-dd HH:mm:ss"), entry["Count"]++
    entry["Details"] := details, entry["Status"] := "Failed"
    if IsObject(retry)
        UA_Diag_Retries[entry["Id"]] := Map("Callback", retry, "Context", context)
    else if UA_Diag_Retries.Has(entry["Id"])
        UA_Diag_Retries.Delete(entry["Id"])
    while UA_Diag_Entries.Length > 100 {
        removed := UA_Diag_Entries.RemoveAt(1)
        if UA_Diag_Retries.Has(removed["Id"])
            UA_Diag_Retries.Delete(removed["Id"])
    }
    if !UA_Diag_LastSave || A_TickCount - UA_Diag_LastSave >= 1000
        UA_Diag_Flush()
    else
        SetTimer(UA_Diag_Flush, -1000)
    SetTimer(UA_Diag_Refresh, -100)
    if !UA_Diag_LastNotice || A_TickCount - UA_Diag_LastNotice >= 2500 {
        UA_Diag_LastNotice := A_TickCount
        ToolTip(module ": " action " failed.`nTray > Modules > Diagnostics has details.")
        SetTimer(() => ToolTip(), -3500)
    }
    return entry
}

UA_Diag_MatchesFilter(entry, filter) {
    filter := StrLower(Trim(filter))
    if filter = ""
        return true
    haystack := StrLower(entry["Module"] " " entry["Action"] " "
        entry["Message"] " " entry["Details"] " " entry["Status"])
    return InStr(haystack, filter) > 0
}

UA_Diag_Load() {
    global UA_Diag_Entries, UA_Diag_LogPath
    try {
        UA_Diag_LogPath := UA_GetConfigPath("Diagnostics.json")
        if !FileExist(UA_Diag_LogPath)
            return
        parsed := Json.parse(FileRead(UA_Diag_LogPath, "UTF-8"), false, true)
        if !(parsed is Array)
            return
        for entry in parsed {
            if !(entry is Map)
                continue
            valid := true
            for field in ["Id", "Module", "Action", "Message", "Details", "Time", "Count", "Status"]
                if !entry.Has(field) || IsObject(entry[field])
                    valid := false
            if valid && IsNumber(entry["Count"]) && entry["Count"] > 0
                UA_Diag_Entries.Push(entry)
        }
        while UA_Diag_Entries.Length > 100
            UA_Diag_Entries.RemoveAt(1)
    }
}

UA_Diag_Flush(*) {
    global UA_Diag_Entries, UA_Diag_LogPath, UA_Diag_LastSave
    ; Logging must never create a second error or prevent shutdown.
    try {
        if UA_Diag_LogPath = ""
            UA_Diag_LogPath := UA_GetConfigPath("Diagnostics.json")
        temp := UA_Diag_LogPath ".tmp"
        if FileExist(temp)
            FileDelete(temp)
        FileAppend(Json.stringify(UA_Diag_Entries), temp, "UTF-8")
        FileMove(temp, UA_Diag_LogPath, true)
        UA_Diag_LastSave := A_TickCount
    }
    return 0
}

UA_Diag_Show(*) {
    global UA_Diag_Gui, UA_Diag_List, UA_Diag_Search, UA_Diag_Detail, UA_Diag_RetryButton, UA_Diag_Building
    if IsObject(UA_Diag_Gui) {
        UA_Diag_Refresh()
        UA_Diag_Gui.Show()
        return
    }
    UA_Diag_Building := true
    g := UA_Diag_Gui := Gui(, "Unified Assist Diagnostics")
    Theme.ApplyWindow(g)
    g.MarginX := 14, g.MarginY := 12
    g.OnEvent("Close", UA_Diag_Close)
    g.OnEvent("Escape", UA_Diag_Close)
    g.Add("Text", "xm w830", "Recent failures are grouped by module, action and message. Search the log or select an entry for details.")
    g.Add("Text", "xm y+8 w48 h23", "Filter")
    UA_Diag_Search := g.Add("Edit", "x+8 yp w770 h23")
    UA_Diag_Search.OnEvent("Change", UA_Diag_Refresh)
    UA_Diag_List := g.Add("ListView", "xm y+8 w830 h200 -Multi NoSortHdr", ["Last seen", "Module", "Action", "Status", "Count"])
    UA_Diag_List.OnEvent("ItemSelect", UA_Diag_Select)
    UA_Diag_Detail := g.Add("Edit", "xm y+12 w830 h190 ReadOnly c" Theme.Get("TextSecondary") " Background" Theme.Get("Input"))
    g.Add("Text", "xm y+10 w830", "Retry is available for safe actions from this run. File changes are never replayed automatically.")
    UA_Diag_RetryButton := g.Add("Button", "xm y+12 w145 h30 Disabled", "Retry selected")
    UA_Diag_RetryButton.OnEvent("Click", UA_Diag_RetrySelected)
    g.Add("Button", "x+10 w145 h30", "Copy details").OnEvent("Click", UA_Diag_CopyDetails)
    g.Add("Button", "x+10 w145 h30", "Open saved log").OnEvent("Click", UA_Diag_OpenLog)
    g.Add("Button", "x+10 w145 h30", "Clear history").OnEvent("Click", UA_Diag_Clear)
    g.Add("Button", "x+10 w145 h30", "Close").OnEvent("Click", UA_Diag_Close)
    g.Add("Button", "xm y+9 w145 h28", "Copy performance").OnEvent("Click", UA_Diag_CopyPerformance)
    g.Add("Button", "x+10 w145 h28", "Reset performance").OnEvent("Click", UA_Diag_ResetPerformance)
    UA_Diag_Building := false
    UA_Diag_Refresh()
    Theme.ApplyControls(g)
    g.Show("w860 h610")
}

UA_Diag_Selected() {
    global UA_Diag_List, UA_Diag_Rows
    row := 0
    try row := IsObject(UA_Diag_List) ? UA_Diag_List.GetNext() : 0
    return row && row <= UA_Diag_Rows.Length ? UA_Diag_Rows[row] : 0
}

UA_Diag_Refresh(*) {
    global UA_Diag_Gui, UA_Diag_List, UA_Diag_Search, UA_Diag_Entries, UA_Diag_Rows, UA_Diag_Detail, UA_Diag_RetryButton, UA_Diag_Building
    if !IsObject(UA_Diag_Gui) || UA_Diag_Building
        return
    old := UA_Diag_Selected(), selectedRow := 0
    filter := IsObject(UA_Diag_Search) ? StrLower(Trim(UA_Diag_Search.Value)) : ""
    UA_Diag_List.Delete(), UA_Diag_Rows := []
    loop UA_Diag_Entries.Length {
        entry := UA_Diag_Entries[UA_Diag_Entries.Length - A_Index + 1]
        if !UA_Diag_MatchesFilter(entry, filter)
            continue
        UA_Diag_Rows.Push(entry)
        row := UA_Diag_List.Add("", entry["Time"], entry["Module"], entry["Action"], entry["Status"], entry["Count"])
        if IsObject(old) && old["Id"] = entry["Id"]
            selectedRow := row
    }
    for column, width in [150, 160, 275, 150, 55]
        UA_Diag_List.ModifyCol(column, width)
    if UA_Diag_Rows.Length {
        selectedRow := selectedRow ? selectedRow : 1
        UA_Diag_List.Modify(selectedRow, "Select Focus Vis")
        UA_Diag_Select(UA_Diag_List, selectedRow, true)
    } else {
        UA_Diag_Detail.Value := filter = "" ? "No failures recorded." : "No failures match this filter."
        UA_Diag_RetryButton.Enabled := false
    }
}

UA_Diag_Select(ctrl, row, selected) {
    global UA_Diag_Rows, UA_Diag_Detail, UA_Diag_RetryButton, UA_Diag_Retries, UA_Diag_List
    if ctrl != UA_Diag_List || !IsObject(UA_Diag_Detail) || !selected || row < 1 || row > UA_Diag_Rows.Length
        return
    entry := UA_Diag_Rows[row]
    UA_Diag_Detail.Value := entry["Module"] " — " entry["Action"] "`r`n" entry["Time"] " | " entry["Status"] " | Occurrences: " entry["Count"] "`r`n`r`n" entry["Details"]
    UA_Diag_RetryButton.Enabled := UA_Diag_Retries.Has(entry["Id"]) && entry["Status"] != "Retry succeeded"
}

UA_Diag_RetryEntry(entry) {
    global UA_Diag_Retries, UA_Diag_Generation
    if !IsObject(entry) || !UA_Diag_Retries.Has(entry["Id"])
        return false
    retry := UA_Diag_Retries[entry["Id"]]
    if !UA_ModuleEnabled(entry["Module"])
        return UA_Diag_RetryUnavailable(entry, "The module is disabled. Enable it before retrying.")
    context := retry["Context"]
    if IsObject(context) && context["Hwnd"] {
        hwnd := context["Hwnd"]
        try {
            if !WinExist("ahk_id " hwnd) || WinGetPID("ahk_id " hwnd) != context["Pid"]
                return UA_Diag_RetryUnavailable(entry, "The original window has closed. Run the action again in its new window.")
            UA_Diag_Close()
            WinActivate("ahk_id " hwnd)
            if !WinWaitActive("ahk_id " hwnd, , 1)
                return UA_Diag_RetryUnavailable(entry, "The original window could not be activated.")
            if context["RestoreMouse"] {
                oldMode := A_CoordModeMouse
                CoordMode("Mouse", "Screen")
                try MouseMove(context["X"], context["Y"], 0)
                finally CoordMode("Mouse", oldMode)
            }
        } catch as err {
            return UA_Diag_RetryUnavailable(entry, "Could not restore the original window: " err.Message)
        }
    }
    before := UA_Diag_Generation
    success := UA_Diag_Run(entry["Module"], entry["Action"], retry["Callback"], true, context)
    success := success && UA_Diag_Generation = before
    entry["Status"] := success ? "Retry succeeded" : "Retry failed"
    UA_Diag_Flush()
    UA_Diag_Show()
    return success
}

UA_Diag_RetryUnavailable(entry, message) {
    entry["Status"] := "Retry unavailable"
    entry["Details"] .= "`r`n`r`n" message
    UA_Diag_Flush()
    UA_Diag_Show()
    return false
}

UA_Diag_RetrySelected(*) => UA_Diag_RetryEntry(UA_Diag_Selected())
UA_Diag_CopyDetails(*) {
    global UA_Diag_Detail
    if IsObject(UA_Diag_Selected())
        A_Clipboard := UA_Diag_Detail.Value
}
UA_Diag_OpenLog(*) {
    global UA_Diag_LogPath
    UA_Diag_Flush()
    Run('notepad.exe "' UA_Diag_LogPath '"')
}
UA_Diag_Clear(*) {
    global UA_Diag_Entries, UA_Diag_Retries
    UA_Diag_Entries := [], UA_Diag_Retries := Map()
    UA_Diag_Flush(), UA_Diag_Refresh()
}
UA_Diag_Close(*) {
    global UA_Diag_Gui, UA_Diag_List, UA_Diag_Search, UA_Diag_Detail, UA_Diag_RetryButton, UA_Diag_Building
    g := UA_Diag_Gui
    SetTimer(UA_Diag_Refresh, 0)
    UA_Diag_Gui := 0, UA_Diag_List := 0, UA_Diag_Search := 0, UA_Diag_Detail := 0, UA_Diag_RetryButton := 0, UA_Diag_Building := false
    if IsObject(g)
        g.Destroy()
}
