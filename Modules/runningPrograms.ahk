;=======================================================================
; RUNNING PROGRAMS
; Lists all normal, visible application windows and lets you switch to
; one with a click or Enter. Hidden/background processes, tool windows,
; cloaked UWP windows, and the desktop/tray are excluded.
;=======================================================================

Global RunningProgGui := 0
Global ogcRP_EditSearch := 0
Global ogcRP_List := 0
Global ogcButtonRP_Switch := 0
Global ogcButtonRP_Refresh := 0
Global ogcButtonRP_Close := 0
Global ogcButtonRP_EndTask := 0
Global ogcButtonRP_Resume := 0
Global ogcButtonRP_Suspend := 0
Global ogcButtonRP_Efficiency := 0
Global ogcButtonRP_ResumeAll := 0
Global RP_Windows := []          ; every collected window
Global RP_Displayed := []        ; windows currently shown in the list (aligned with rows)
Global RP_LastRow := 0           ; last row selected/clicked (used for multi-select switching)

UA_ShowRunningPrograms() {
    Global RunningProgGui, ogcRP_EditSearch, ogcRP_List
    Global ogcButtonRP_Switch, ogcButtonRP_Refresh, ogcButtonRP_Close, ogcButtonRP_EndTask, ogcButtonRP_Resume, ogcButtonRP_Suspend, ogcButtonRP_Efficiency, ogcButtonRP_ResumeAll

    ; Reopening should not destroy a live window and leave event callbacks
    ; holding references to its disposed controls.
    if UA_RP_IsLive() {
        RunningProgGui.Show()
        UA_RP_RefreshList("Full")
        try WinActivate("ahk_id " RunningProgGui.Hwnd)
        return
    }
    UA_RP_GuiClose()
    RunningProgGui := Gui("+AlwaysOnTop +Resize +MinSize760x420", "Running Programs")
    RunningProgGui.OnEvent("Close", UA_RP_GuiClose)
    RunningProgGui.OnEvent("Size", UA_RP_GuiSize)
    Theme.ApplyWindow(RunningProgGui)

    ogcRP_EditSearch := RunningProgGui.Add("Edit", "x10 y10 w620 h24 vRP_Search -E0x200 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
    ogcRP_EditSearch.OnEvent("Change", UA_RP_RefreshList.Bind("Search"))

    ogcRP_List := RunningProgGui.Add("ListView", "x10 y44 w620 h430 vRP_List AltSubmit +Multi",
        ["Program", "App", "Status", "Row ID"])
    ogcRP_List.OnEvent("DoubleClick", UA_RP_SwitchToSelected)
    ogcRP_List.OnEvent("ItemSelect", UA_RP_ItemSelect)

    ogcButtonRP_Switch := RunningProgGui.Add("Button", "x10 y484 w120 h30 Default", "Switch To")
    ogcButtonRP_Switch.OnEvent("Click", UA_RP_SwitchToSelected)
    ogcButtonRP_Refresh := RunningProgGui.Add("Button", "x140 y484 w120 h30", "Refresh")
    ogcButtonRP_Refresh.OnEvent("Click", UA_RP_RefreshList.Bind("Full"))
    ogcButtonRP_Close := RunningProgGui.Add("Button", "x270 y484 w120 h30", "Close")
    ogcButtonRP_Close.OnEvent("Click", UA_RP_CloseSelected)
    ogcButtonRP_EndTask := RunningProgGui.Add("Button", "x400 y484 w120 h30", "End Task")
    ogcButtonRP_EndTask.OnEvent("Click", UA_RP_EndTask)
    ogcButtonRP_Resume := RunningProgGui.Add("Button", "x530 y484 w100 h30", "Resume")
    ogcButtonRP_Resume.OnEvent("Click", UA_RP_ResumeSelected)
    ogcButtonRP_Suspend := RunningProgGui.Add("Button", "x10 y520 w110 h30", "Suspend")
    ogcButtonRP_Suspend.OnEvent("Click", UA_RP_PauseSelected.Bind("suspend"))
    ogcButtonRP_Efficiency := RunningProgGui.Add("Button", "x130 y520 w140 h30", "Efficiency mode")
    ogcButtonRP_Efficiency.OnEvent("Click", UA_RP_PauseSelected.Bind("efficiency"))
    ogcButtonRP_ResumeAll := RunningProgGui.Add("Button", "x280 y520 w130 h30", "Resume All")
    ogcButtonRP_ResumeAll.OnEvent("Click", UA_Pause_ResumeAll)
    RunningProgGui.Add("Button", "x420 y520 w120 h30 vRP_Allowlist", "Allowlist...").OnEvent("Click", UA_RP_OpenSuspendAllowlist)
    RunningProgGui.Add("Button", "x550 y520 w160 h30 vRP_Cleanup", "Process Cleanup...").OnEvent("Click", UA_Cleanup_Show)

    UA_RP_RefreshList("Full")
    UA_Cleanup_Panel.SetRunningProgramsOwner(RunningProgGui)
    RunningProgGui.Show("w760 h580")
    Theme.ApplyControls(RunningProgGui)
    ogcRP_List.Focus()
}

UA_RP_CollectWindows(SortByTitle := true) {
    started := A_TickCount
    windows := []

    for hwnd in WinGetList() {
        try {
            if !DllCall("IsWindowVisible", "Ptr", hwnd)
                continue

            winTitle := WinGetTitle("ahk_id " hwnd)
            if (winTitle = "")
                continue

            cls := WinGetClass("ahk_id " hwnd)
            if (cls = "Progman" || cls = "WorkerW" || cls = "Shell_TrayWnd"
                || cls = "Shell_SecondaryTrayWnd" || cls = "NotifyIconOverflowWindow")
                continue

            ; Skip tool windows (floating toolbars, popups, etc.)
            if (WinGetExStyle("ahk_id " hwnd) & 0x80)
                continue

            ; Skip cloaked windows - hidden UWP/suspended app shells still report visible.
            cloakBuf := Buffer(4)
            DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "Ptr", cloakBuf, "UInt", 4)
            if (NumGet(cloakBuf, 0, "UInt"))
                continue

            exe := WinGetProcessName("ahk_id " hwnd)
            windows.Push(Map("Hwnd", hwnd, "Title", winTitle, "Class", cls, "Exe", exe, "Pid", WinGetPID("ahk_id " hwnd)))
        } Catch {
            continue
        }
    }

    ; The Running Programs UI keeps alphabetical sorting. Instant switching
    ; preserves the native Z-order snapshot for a predictable wheel session.
    if SortByTitle {
        for i, win in windows {
            Loop windows.Length - i {
                j := i + A_Index
                if StrCompare(windows[i]["Title"], windows[j]["Title"]) > 0 {
                    tmp := windows[i]
                    windows[i] := windows[j]
                    windows[j] := tmp
                }
            }
        }
    }

    UA_Diag_PerfRecord("Window enumeration (ms)", A_TickCount - started)
    return windows
}

UA_RP_IsLive(expectedGui := 0) {
    global RunningProgGui, ogcRP_EditSearch, ogcRP_List
    if !IsObject(RunningProgGui) || !IsObject(ogcRP_EditSearch)
        || !IsObject(ogcRP_List)
        return false
    if IsObject(expectedGui) && ObjPtr(expectedGui) != ObjPtr(RunningProgGui)
        return false
    try return DllCall("IsWindow", "Ptr", RunningProgGui.Hwnd)
        && DllCall("IsWindow", "Ptr", ogcRP_EditSearch.Hwnd)
        && DllCall("IsWindow", "Ptr", ogcRP_List.Hwnd)
    return false
}

UA_RP_RefreshList(Trigger := "Full", *) {
    global RunningProgGui, ogcRP_List, ogcRP_EditSearch
    global RP_Windows, RP_Displayed, RP_LastRow
    if !UA_RP_IsLive()
        return false

    activeRpGui := RunningProgGui
    if Trigger = "Full" {
        RP_Windows := UA_RP_CollectWindows()
        ; Keep recovery visible even if the paused window is no longer enumerated.
        for pausePid, pauseEntry in UA_Pause.Entries {
            if !UA_Pause_Alive(pauseEntry["target"]["handle"])
                continue
            foundPause := false
            for listedWin in RP_Windows
                if listedWin["Pid"] = pausePid {
                    foundPause := true
                    break
                }
            if !foundPause
                RP_Windows.Push(pauseEntry["window"])
        }
    }
    if !UA_RP_IsLive(activeRpGui)
        return false

    query := StrLower(ogcRP_EditSearch.Value)
    list := ogcRP_List
    displayed := []
    try {
        list.Opt("-Redraw")
        list.Delete()
        for win in RP_Windows {
            if query != "" && !InStr(StrLower(win["Title"]), query)
                && !InStr(StrLower(win["Exe"]), query)
                continue
            if !UA_RP_IsLive(activeRpGui)
                return false
            displayed.Push(win)
            list.Add(, win["Title"], win["Exe"], UA_Pause_Status(win["Pid"]), displayed.Length)
        }
        RP_Displayed := displayed
        RP_LastRow := 0
        list.ModifyCol()
        list.ModifyCol(4, 0) ; Stable identity even when a visible column is sorted.
        UA_RP_UpdatePauseButtons()
        return true
    } catch as err {
        ; Closing the dialog or ending one of its windows can invalidate
        ; controls while an event callback is still queued.
        if UA_RP_IsLive(activeRpGui)
            UA_Diag_Record("Running Programs", "Refresh list", err)
        return false
    } finally {
        if UA_RP_IsLive(activeRpGui)
            list.Opt("+Redraw")
    }
}

UA_RP_ItemSelect(ListCtrl, Row, Selected) {
    global RP_LastRow, ogcRP_List
    if Row >= 1 && UA_RP_IsLive() && ObjPtr(ListCtrl) = ObjPtr(ogcRP_List) {
        RP_LastRow := Row
        UA_RP_UpdatePauseButtons()
    }
}

UA_RP_UpdatePauseButtons() {
    global ogcRP_List, ogcButtonRP_Suspend, ogcButtonRP_Efficiency, ogcButtonRP_Resume, ogcButtonRP_ResumeAll
    if !UA_RP_IsLive()
        return
    canPause := false, canEfficiency := false, canResume := false
    selfPid := DllCall("GetCurrentProcessId", "UInt")
    row := ogcRP_List.GetNext(0)
    while row {
        win := UA_RP_RowWindow(row)
        if IsObject(win) {
            if UA_Pause.Entries.Has(win["Pid"])
                canResume := true
            else if !UA_App_IsProtectedProcess(win["Exe"], win["Pid"], selfPid) {
                canResume := true ; Legacy externally suspended process recovery.
                if !A_IsCompiled && UA_ModuleEnabled("Running Programs") {
                    try {
                        appPath := WinGetProcessPath("ahk_id " win["Hwnd"])
                        if UA_Pause_PathEligible(appPath, win["Exe"]) {
                            canEfficiency := true
                            if UA_Pause_SuspendEligible(appPath)
                                canPause := true
                        }
                    }
                }
            }
        }
        row := ogcRP_List.GetNext(row)
    }
    ogcButtonRP_Suspend.Enabled := canPause
    ogcButtonRP_Efficiency.Enabled := canEfficiency
    ogcButtonRP_Resume.Enabled := canResume
    ogcButtonRP_ResumeAll.Enabled := UA_Pause.Entries.Count > 0
}

UA_RP_OpenSuspendAllowlist(*) {
    try {
        listPath := UA_Pause_AllowlistPath()
        SplitPath(listPath, , &listDir)
        if !DirExist(listDir)
            DirCreate(listDir)
        if !FileExist(listPath)
            FileAppend("; One exact executable path per line. Add only simple applications after compatibility testing." Chr(10)
                "; Do not add GPU applications, driver/security utilities or Windows services." Chr(10), listPath, "UTF-8")
        Run('"' A_WinDir '\System32\notepad.exe" "' listPath '"')
    } catch as allowlistError
        UA_App_RecoveryNotice(allowlistError.Message)
}

UA_RP_SwitchToSelected(*) {
    Global ogcRP_List, RP_Displayed, RP_LastRow
    if !UA_RP_IsLive()
        return

    row := RP_LastRow
    if (row < 1 || row > RP_Displayed.Length)
        row := ogcRP_List.GetNext(0, "F")
    if (!row)
        row := ogcRP_List.GetNext(0)
    if (row = 0 || row > RP_Displayed.Length)
        return

    win := UA_RP_RowWindow(row)
    if !IsObject(win)
        return
    hwnd := win["Hwnd"]
    if UA_Pause.Entries.Has(win["Pid"]) {
        UA_App_RecoveryNotice("Resume this application before switching to it.")
        return
    }
    if UA_App_WindowPid(hwnd) != win["Pid"]
        return

    if (WinGetMinMax("ahk_id " hwnd) = -1)
        WinRestore("ahk_id " hwnd)
    WinActivate("ahk_id " hwnd)
    UA_RP_GuiClose()
}

UA_RP_RowWindow(row) {
    global ogcRP_List, RP_Displayed
    if !UA_RP_IsLive() || row < 1
        return 0
    id := ogcRP_List.GetText(row, 4)
    return IsInteger(id) && id >= 1 && id <= RP_Displayed.Length ? RP_Displayed[Integer(id)] : 0
}

UA_RP_EndTask(*) => UA_RP_ProcessSelected(true)

UA_RP_ResumeSelected(*) => UA_RP_ProcessSelected(false)

UA_RP_PauseSelected(mode, *) {
    global ogcRP_List
    if !UA_RP_IsLive()
        return false
    token := UA_Diag_ExclusiveAcquire("process-recovery")
    if !IsObject(token)
        return false
    ; Snapshot before confirmation dialogs or list refreshes change selection.
    selected := [], seen := Map()
    row := ogcRP_List.GetNext(0)
    while row {
        win := UA_RP_RowWindow(row)
        if IsObject(win) && !seen.Has(win["Pid"]) {
            seen[win["Pid"]] := true
            selected.Push(win)
        }
        row := ogcRP_List.GetNext(row)
    }
    try {
        failures := ""
        for win in selected {
            try UA_Pause_Start(win, mode)
            catch as pauseError
                failures .= (failures = "" ? "" : Chr(10) Chr(10)) win["Exe"] ": " pauseError.Message
        }
        if UA_RP_IsLive()
            UA_RP_RefreshList("Full")
        if failures != ""
            MsgBox(failures, "Program Manager — action unavailable", "Icon!")
    } finally
        UA_Diag_ExclusiveRelease("process-recovery", token)
}

UA_RP_ProcessSelected(kill) {
    global ogcRP_List
    if !UA_RP_IsLive()
        return false
    token := UA_Diag_ExclusiveAcquire("process-recovery")
    if !IsObject(token) {
        UA_App_RecoveryNotice("Another recovery action is running.")
        return false
    }
    targets := [], seen := Map(), skipped := 0, completed := 0
    try {
        managed := []
        row := ogcRP_List.GetNext(0)
        while row {
            win := UA_RP_RowWindow(row)
            if IsObject(win) && !seen.Has(win["Pid"]) {
                seen[win["Pid"]] := true
                if UA_Pause.Entries.Has(win["Pid"]) {
                    if !kill
                        managed.Push(win["Pid"])
                    else
                        skipped++
                    row := ogcRP_List.GetNext(row)
                    continue
                }
                try {
                    target := UA_App_OpenWindowProcess(win["Hwnd"], win["Pid"], win["Exe"], kill)
                    if UA_Pause_HasWatchdog(target) {
                        UA_App_CloseProcessTarget(target)
                        throw Error("A watchdog from another session still owns this app. Restore it first.")
                    }
                    targets.Push(target)
                    seen[win["Pid"]] := true
                } catch as err {
                    skipped++
                    UA_Diag_Record("Running Programs", kill ? "End task" : "Resume process", err)
                }
            }
            row := ogcRP_List.GetNext(row)
        }
        for pausePid in managed {
            try {
                if UA_Pause_Request(pausePid)
                    completed++
            } catch as pauseError {
                skipped++
                UA_App_RecoveryNotice(pauseError.Message)
            }
        }
        if !targets.Length {
            if UA_RP_IsLive()
                UA_RP_RefreshList("Full")
            UA_App_RecoveryNotice(completed ? "Restore requested." : "No eligible selected processes. Restore managed apps before ending them.")
            return completed > 0
        }
        if !kill {
            UA_App_PsSuspendPath()
            if MsgBox("Resume selected processes not paused by Unified Assist? Only do this if you know they are externally suspended.",
                "Resume external processes", "YesNo Icon! Default2") != "Yes"
                return completed > 0
        }
        if kill {
            names := ""
            for target in targets
                names .= Chr(10) target["exe"] " (PID " target["pid"] ")"
            if MsgBox("End task for these processes?" names Chr(10) Chr(10)
                "Unsaved changes will be lost.", "End Task", "YesNo Icon! Default2") != "Yes"
                return false
        }
        for target in targets {
            try {
                if kill
                    UA_App_TerminateProcess(target)
                else
                    UA_App_ResumeProcess(target)
                completed++
            } catch as err {
                skipped++
                UA_Diag_Record("Running Programs", kill ? "End task" : "Resume process", err)
            }
        }
        if UA_RP_IsLive()
            UA_RP_RefreshList("Full")
        UA_App_RecoveryNotice((kill ? "Termination requested: " : "Resume requested: ")
            completed " process(es); skipped or failed: " skipped)
        return completed > 0
    } catch as err {
        UA_Diag_Record("Running Programs", kill ? "End task" : "Resume process", err)
        UA_App_RecoveryNotice(err.Message)
        return false
    } finally {
        for target in targets
            UA_App_CloseProcessTarget(target)
        UA_Diag_ExclusiveRelease("process-recovery", token)
    }
}

UA_RP_CloseSelected(*) {
    Global ogcRP_List, RP_Displayed
    if !UA_RP_IsLive()
        return

    ; Snapshot HWNDs first: WinClose may itself destroy this dialog.
    windows := []
    row := ogcRP_List.GetNext(0)
    while row {
        win := UA_RP_RowWindow(row)
        if IsObject(win) && !UA_Pause.Entries.Has(win["Pid"]) && UA_App_WindowPid(win["Hwnd"]) = win["Pid"]
            windows.Push(win["Hwnd"])
        row := ogcRP_List.GetNext(row)
    }
    for hwnd in windows
        if WinExist("ahk_id " hwnd)
            try WinClose("ahk_id " hwnd)

    if UA_RP_IsLive() {
        Sleep(250)
        if UA_RP_IsLive()
            UA_RP_RefreshList("Full")
    }
}

UA_RP_GuiClose(*) {
    global RunningProgGui, ogcRP_EditSearch, ogcRP_List
    global ogcButtonRP_Switch, ogcButtonRP_Refresh, ogcButtonRP_Close, ogcButtonRP_EndTask, ogcButtonRP_Resume, ogcButtonRP_Suspend, ogcButtonRP_Efficiency, ogcButtonRP_ResumeAll
    global RP_Windows, RP_Displayed, RP_LastRow
    old := RunningProgGui
    if IsObject(old)
        UA_Cleanup_Panel.SetRunningProgramsOwner()
    ; Clear references BEFORE Destroy sends Size/Change/ItemSelect events.
    RunningProgGui := 0
    ogcRP_EditSearch := 0, ogcRP_List := 0
    ogcButtonRP_Switch := 0, ogcButtonRP_Refresh := 0
    ogcButtonRP_Close := 0, ogcButtonRP_EndTask := 0, ogcButtonRP_Resume := 0
    ogcButtonRP_Suspend := 0, ogcButtonRP_Efficiency := 0, ogcButtonRP_ResumeAll := 0
    RP_Windows := [], RP_Displayed := [], RP_LastRow := 0
    if IsObject(old)
        try old.Destroy()
}

UA_RP_GuiSize(thisGui, MinMax, Width, Height) {
    Global ogcRP_EditSearch, ogcRP_List
    Global ogcButtonRP_Switch, ogcButtonRP_Refresh, ogcButtonRP_Close, ogcButtonRP_EndTask, ogcButtonRP_Resume, ogcButtonRP_Suspend, ogcButtonRP_Efficiency, ogcButtonRP_ResumeAll

    if MinMax = -1 || !UA_RP_IsLive(thisGui)
        return

    ogcRP_EditSearch.Move(10, 10, Width - 20, 24)
    ogcRP_List.Move(10, 44, Width - 20, Height - 136)
    ogcButtonRP_Switch.Move(10, Height - 82)
    ogcButtonRP_Refresh.Move(140, Height - 82)
    ogcButtonRP_Close.Move(270, Height - 82)
    ogcButtonRP_EndTask.Move(400, Height - 82)
    ogcButtonRP_Resume.Move(530, Height - 82)
    ogcButtonRP_Suspend.Move(10, Height - 44)
    ogcButtonRP_Efficiency.Move(130, Height - 44)
    ogcButtonRP_ResumeAll.Move(280, Height - 44)
    thisGui["RP_Allowlist"].Move(420, Height - 44)
    thisGui["RP_Cleanup"].Move(550, Height - 44)
}
