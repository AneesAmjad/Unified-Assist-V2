; Unified Assist Automation controller. Workers exist only during a session.
global UA_Auto_Job := 0, UA_Auto_Last := 0, UA_Auto_Gui := 0, UA_Auto_Target := 0
global UA_Auto_Status := "Ready", UA_Auto_Controls := Map(), UA_Auto_Scope := "desktop"
global UA_Auto_ScheduledPending := 0
global UA_Auto_Adaptive := false

UA_Auto_Init() {
    UA_Auto_LoadToolbarPrefs()
    UA_Item_RegisterFunction("UA_Automation_PlaySaved", UA_Auto_PlaySaved)
    UA_Auto_Enable()
    OnExit(UA_Auto_Exit)
}

UA_Auto_Enable(*) {
    UA_Auto_EventsStart()
    UA_Auto_ToolbarRestore()
}

UA_Auto_Dir() {
    dir := EnvGet("LOCALAPPDATA") "\UnifiedAssist\Automation"
    if !DirExist(dir)
        DirCreate(dir)
    return dir
}

UA_Auto_Window(hwnd) {
    if !hwnd || !WinExist("ahk_id " hwnd) || WinGetPID("ahk_id " hwnd) = DllCall("GetCurrentProcessId", "UInt")
        throw Error("Select a normal application window first.")
    WinGetClientPos(,, &w, &h, "ahk_id " hwnd)
    if w < 1 || h < 1
        throw Error("The target has no visible client area.")
    return Map("exe", WinGetProcessPath("ahk_id " hwnd), "class", WinGetClass("ahk_id " hwnd),
        "title", WinGetTitle("ahk_id " hwnd), "width", w, "height", h)
}

UA_Auto_Matches(expected, actual, strictTitle := true) {
    keys := ["exe", "class", "width", "height"]
    if strictTitle
        keys.Push("title")
    for key in keys
        if !expected.Has(key) || expected[key] != actual[key]
            return false
    return true
}

UA_Auto_Desktop() {
    return Map("scope", "desktop", "title", "Desktop · multiple windows", "x", SysGet(76), "y", SysGet(77),
        "width", SysGet(78), "height", SysGet(79))
}

UA_Auto_RecordingScope(recording) => recording["target"].Get("scope", "window")

UA_Auto_DesktopMatches(expected, actual) {
    for field in ["x", "y", "width", "height"]
        if !expected.Has(field) || expected[field] != actual[field]
            return false
    return true
}

UA_Auto_Start(mode, hwnd, speed := 1, repeats := 1, fromGui := false, timing := "original") {
    global UA_Auto_Job, UA_Auto_Last, UA_Auto_Status, UA_Auto_Gui, UA_Auto_Scope, UA_Auto_Adaptive
    if !UA_ModuleEnabled("Automation") || IsObject(UA_Auto_Job)
        return false
    if !(mode = "record" || mode = "play")
        return false
    global UA_Chord_Session
    if UA_IL_IsLocked() || UA_KeyRecorder_IsOpen() || IsObject(UA_Chord_Session) || A_IsSuspended {
        UA_Auto_Status := "Finish the active input session first."
        UA_Auto_Refresh()
        ToolTip(UA_Auto_Status)
        SetTimer(() => ToolTip(), -3000)
        return false
    }
    dir := "", handle := 0
    if mode = "record"
        UA_Auto_Status := "Starting recording..."
    try {
        scope := UA_Auto_Scope
        if mode = "play" {
            if !IsObject(UA_Auto_Last)
                throw Error("No recording loaded.")
            scope := UA_Auto_RecordingScope(UA_Auto_Last)
        }
        if scope = "desktop" {
            target := UA_Auto_Desktop(), targetPid := 0
            if mode = "play" && !UA_Auto_DesktopMatches(UA_Auto_Last["target"], target)
                throw Error("The monitor layout changed. Restore the recorded desktop geometry first.")
            ; Desktop replay intentionally follows the recorded physical sequence.
            ; Restore only the caller's source window, not a saved title or HWND.
            if IsObject(UA_Auto_Gui)
                UA_Auto_Gui.Hide()
            if hwnd && WinExist("ahk_id " hwnd) && WinGetPID("ahk_id " hwnd) != DllCall("GetCurrentProcessId", "UInt") {
                WinActivate("ahk_id " hwnd)
                if !WinWaitActive("ahk_id " hwnd,, 1)
                    throw Error("Could not restore the starting window.")
            }
            hwnd := 0
        } else {
            target := UA_Auto_Window(hwnd), targetPid := WinGetPID("ahk_id " hwnd)
            target["scope"] := "window"
            if mode = "play" {
                if !UA_Auto_Matches(UA_Auto_Last["target"], target, false)
                    throw Error("Target application or client size differs from the recording.")
                if !UA_Auto_Matches(UA_Auto_Last["target"], target) {
                    if MsgBox("The window title changed. Replay into the explicitly selected current window?", "Automation", "YesNo Icon!") != "Yes"
                        return false
                }
            }
            if IsObject(UA_Auto_Gui)
                UA_Auto_Gui.Hide()
            WinActivate("ahk_id " hwnd)
            if !WinWaitActive("ahk_id " hwnd,, 1) || WinGetPID("ahk_id " hwnd) != targetPid
                throw Error("Could not activate target window.")
        }
        dir := A_Temp "\UA-Automation-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" Random(100000,999999)
        DirCreate(dir)
        timingInfo := ""
        if mode = "play" {
            raw := UA_Auto_Last["events"]
            if timing != "original" {
                events := UA_AR_Parse(raw, target["width"], target["height"])
                optimized := UA_AR_Optimize(UA_AR_Groups(events), timing)
                raw := UA_AR_Serialize(UA_AR_Flatten(optimized["groups"]))
                timingInfo := UA_AR_TimingSummary(optimized)
            }
            FileAppend(raw, dir "\events.txt", "UTF-8")
        } else
            UA_Auto_WriteFilters(dir)
        adaptive := mode = "record" ? (scope = "desktop" && UA_Auto_Adaptive) : UA_Auto_Last["target"].Get("adaptive", false)
        if mode = "record"
            target["adaptive"] := adaptive ? 1 : 0
        ; Prepare the toolbar before launching hooks, without activating it.
        toolbarHwnd := UA_Auto_ToolbarPrepare(mode, target, hwnd, mode = "play" ? UA_Auto_Last : 0)
        worker := A_ScriptDir "\Modules\automationWorker.ahk"
        command := '"' A_AhkPath '" "' worker '" ' mode ' ' hwnd ' ' DllCall("GetCurrentProcessId", "UInt")
            . ' "' dir '" ' speed ' ' repeats ' ' targetPid ' ' scope ' ' toolbarHwnd ' ' (adaptive ? 1 : 0)
        Run(command,, "Hide", &pid)
        handle := DllCall("OpenProcess", "UInt", 0x101000, "Int", false, "UInt", pid, "Ptr")
        if !handle
            throw Error("Could not supervise automation worker.")
        UA_Auto_Job := Map("mode", mode, "dir", dir, "handle", handle, "target", target, "started", A_TickCount, "stop", 0, "fromGui", fromGui, "ready", false, "count", 0, "loop", mode = "play" && repeats = 0, "timing", timing, "timingInfo", timingInfo)
        UA_Auto_Status := "Release input to begin."
        ToolTip()
        UA_Auto_ToolbarRefresh()
        SetTimer(UA_Auto_Poll, 100)
        return true
    } catch as err {
        if IsObject(UA_Auto_Job) {
            UA_Auto_Stop()
        } else {
            if handle
                DllCall("CloseHandle", "Ptr", handle)
            if dir != "" && DirExist(dir)
                try DirDelete(dir, true)
        }
        UA_Auto_Status := err.Message
        if !UA_Auto_Active()
            UA_Auto_ToolbarFinish()
        if IsObject(UA_Auto_Gui)
            UA_Auto_Gui.Show()
        UA_Auto_Refresh()
        ToolTip(UA_Auto_Status)
        SetTimer(() => ToolTip(), -2500)
        return false
    }
}

UA_Auto_RecordToggle(*) {
    global UA_Auto_Job
    if IsObject(UA_Auto_Job)
        return UA_Auto_Stop()
    return UA_Auto_Start("record", WinExist("A"))
}

UA_Auto_PlayLast(*) {
    return UA_Auto_Start("play", WinExist("A"))
}

UA_Auto_Stop(*) {
    global UA_Auto_Job
    if !IsObject(UA_Auto_Job)
        return false
    if !UA_Auto_Job["stop"] {
        UA_Auto_Job["stop"] := A_TickCount
        try FileAppend("stop", UA_Auto_Job["dir"] "\stop", "UTF-8")
    }
    return true
}

UA_Auto_PauseToggle(*) {
    global UA_Auto_Job
    if !IsObject(UA_Auto_Job) || UA_Auto_Job["stop"] || !UA_Auto_Job["ready"]
        return false
    path := UA_Auto_Job["dir"] "\pause"
    try {
        if FileExist(path)
            FileDelete(path)
        else
            FileAppend("pause", path, "UTF-8")
        UA_Auto_ToolbarRefresh()
        return true
    } catch {
        return false
    }
}

UA_Auto_Poll(*) {
    global UA_Auto_Job, UA_Auto_Last, UA_Auto_Status, UA_Auto_Gui
    if !IsObject(UA_Auto_Job) {
        SetTimer(UA_Auto_Poll, 0)
        return
    }
    job := UA_Auto_Job, dir := job["dir"]
    if job.Has("scheduled") && !UA_Auto_RequestAlive(job["scheduled"])
        UA_Auto_Stop()
    if DllCall("WaitForSingleObject", "Ptr", job["handle"], "UInt", 0, "UInt") = 0x102 {
        if !job["ready"] && FileExist(dir "\ready") {
            job["ready"] := true
            UA_Auto_Status := job["mode"] = "record" ? "Recording — 0 events" : "Playing — 0 events"
        }
        if job["ready"] && FileExist(dir "\progress.txt") {
            try {
                progressText := Trim(FileRead(dir "\progress.txt", "UTF-8"))
                if RegExMatch(progressText, "^\d+$")
                    job["count"] := Integer(progressText)
            }
            UA_Auto_Status := (job["mode"] = "record" ? "Recording — " : "Playing — ") job["count"] " events"
        }
        UA_Auto_ToolbarRefresh()
        if !job["ready"] && A_TickCount - job["started"] > 7000
            UA_Auto_Stop()
        if !UA_ModuleEnabled("Automation") || UA_IL_IsLocked() || A_IsSuspended || A_TickCount - job["started"] > 610000
            UA_Auto_Stop()
        return
    }
    SetTimer(UA_Auto_Poll, 0)
    exitCode := 0
    DllCall("GetExitCodeProcess", "Ptr", job["handle"], "UInt*", &exitCode)
    DllCall("CloseHandle", "Ptr", job["handle"])
    UA_Auto_Job := 0
    UA_Auto_Status := FileExist(dir "\result.txt") ? FileRead(dir "\result.txt", "UTF-8") : "Automation worker ended without a result (exit " exitCode ")."
    if job.Has("scheduled")
        UA_Auto_RequestFinish(job["scheduled"], exitCode = 0 && InStr(UA_Auto_Status, "Playback completed.") = 1 ? 0 : 1)
    if job["mode"] = "record" {
        events := FileExist(dir "\events.txt") ? FileRead(dir "\events.txt", "UTF-8") : ""
        if Trim(events) != ""
            UA_Auto_Last := Map("version", 1, "target", job["target"], "events", events)
        else
            UA_Auto_Status .= " No new recording saved; previous recording unchanged."
    }
    try DirDelete(dir, true)
    UA_Auto_ToolbarFinish()
    UA_Auto_Refresh()
    if job["fromGui"] && IsObject(UA_Auto_Gui) && UA_ModuleEnabled("Automation")
        UA_Auto_Gui.Show("NA")
    ToolTip(UA_Auto_Status)
    SetTimer(() => ToolTip(), -4000)
}

UA_Auto_Disable(*) {
    UA_Auto_EventsStop()
    UA_Auto_ModuleCancel()
    UA_Auto_Stop()
    global UA_Auto_Gui
    if IsObject(UA_Auto_Gui)
        UA_Auto_Gui.Hide()
    UA_Auto_ToolbarHide()
}

UA_Auto_Exit(*) {
    global UA_Auto_Job, UA_Auto_ScheduledPending
    if IsObject(UA_Auto_ScheduledPending) {
        UA_Auto_RequestFinish(UA_Auto_ScheduledPending, 1)
        UA_Auto_ScheduledPending := 0
    }
    if IsObject(UA_Auto_Job) {
        UA_Auto_Stop()
        job := UA_Auto_Job
        ; Allow graceful release of simulated keys/buttons before the parent exits.
        if DllCall("WaitForSingleObject", "Ptr", job["handle"], "UInt", 1500, "UInt") = 0 {
            DllCall("CloseHandle", "Ptr", job["handle"])
            try DirDelete(job["dir"], true)
        }
        if job.Has("scheduled")
            UA_Auto_RequestFinish(job["scheduled"], 1)
    }
    return 0
}

UA_Auto_NamePath(name) {
    if !RegExMatch(name, "^[\pL\pN _-]{1,80}$") || Trim(name) != name
        throw Error("Use 1–80 letters, numbers, spaces, hyphens or underscores.")
    if RegExMatch(name, "i)^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$")
        throw Error("Reserved Windows file name.")
    return UA_Auto_Dir() "\" name ".json"
}

UA_Auto_Save(*) {
    global UA_Auto_Last, UA_Auto_Status
    if UA_Auto_Active() || !IsObject(UA_Auto_Last)
        return
    result := InputBox("Name this recording. Saved recordings contain the captured input; do not record credentials.", "Save recording")
    if result.Result != "OK"
        return
    try {
        path := UA_Auto_NamePath(result.Value)
        if FileExist(path) && MsgBox("Replace the existing recording?", "Save recording", "YesNo Icon!") != "Yes"
            return
        UA_Config_Write(path, UA_Auto_Last)
        UA_Auto_Status := "Recording saved."
    } catch as err {
        UA_Auto_Status := err.Message
    }
    UA_Auto_Refresh()
}

UA_Auto_Read(path) {
    if !FileExist(path) || FileGetSize(path) > 4000000
        throw Error("Recording is missing or too large.")
    data := Json.parse(FileRead(path, "UTF-8"), false, true)
    if !(data is Map) || data.Get("version", 0) != 1 || !(data.Get("target", 0) is Map)
        || Type(data.Get("events", 0)) != "String" || StrLen(data["events"]) > 2000000
        || !(UA_Auto_RecordingScope(data) = "desktop" || UA_Auto_RecordingScope(data) = "window")
        throw Error("Invalid recording format.")
    return data
}

UA_Auto_OpenSaved(*) {
    global UA_Auto_Last, UA_Auto_Status
    if UA_Auto_Active()
        return
    path := FileSelect(1, UA_Auto_Dir(), "Load recording", "Unified Assist recordings (*.json)")
    if path = ""
        return
    try {
        UA_Auto_Last := UA_Auto_Read(path)
        UA_Auto_Status := UA_Auto_RecordingScope(UA_Auto_Last) = "desktop" ? "Recording loaded. Restore the starting desktop state." : "Recording loaded. Select its original target."
    } catch as err {
        UA_Auto_Status := err.Message
    }
    UA_Auto_Refresh()
}

UA_Auto_PlaySaved(name, context := 0, *) {
    global UA_Auto_Last
    if !UA_ModuleEnabled("Automation")
        return false
    hwnd := WinExist("A")
    if context is Map {
        hwnd := context.Get("hwnd", 0)
        if !hwnd || !WinExist("ahk_id " hwnd) || WinGetPID("ahk_id " hwnd) != context.Get("pid", 0)
            return false
    }
    UA_Auto_Last := UA_Auto_Read(UA_Auto_NamePath(name))
    return UA_Auto_Start("play", hwnd)
}

UA_Auto_Refresh(*) {
    global UA_Auto_Gui, UA_Auto_Status, UA_Auto_Last, UA_Auto_Controls
    UA_Auto_ToolbarRefresh()
    if !IsObject(UA_Auto_Gui)
        return
    UA_Auto_Controls["status"].Text := UA_Auto_Status
    if IsObject(UA_Auto_Last) {
        count := StrSplit(Trim(UA_Auto_Last["events"], "`r`n"), "`n").Length
        UA_Auto_Controls["last"].Text := count " events · " UA_Auto_Last["target"].Get("title", "(window)")
    } else
        UA_Auto_Controls["last"].Text := "No recording loaded"
    UA_Auto_Controls["play"].Enabled := IsObject(UA_Auto_Last) && !UA_Auto_Active()
    UA_Auto_Controls["save"].Enabled := IsObject(UA_Auto_Last) && !UA_Auto_Active()
    UA_Auto_Controls["edit"].Enabled := IsObject(UA_Auto_Last) && !UA_Auto_Active()
    UA_Auto_RefreshTarget()
}

UA_Auto_SetAdaptive(control, *) {
    global UA_Auto_Adaptive
    UA_Auto_Adaptive := !!control.Value
}

UA_Auto_SetScope(control, *) {
    global UA_Auto_Scope
    UA_Auto_Scope := control.Value = 2 ? "window" : "desktop"
    UA_Auto_RefreshTarget()
}

UA_Auto_RefreshTarget() {
    global UA_Auto_Controls, UA_Auto_Target, UA_Auto_Scope
    if !UA_Auto_Controls.Has("target")
        return
    UA_Auto_Controls["capture"].Enabled := UA_Auto_Scope = "window"
    UA_Auto_Controls["adaptive"].Enabled := UA_Auto_Scope = "desktop"
    if UA_Auto_Scope = "desktop"
        UA_Auto_Controls["target"].Text := "Desktop: switch apps, open menus and drag across windows. Replay from the same starting state."
    else {
        try UA_Auto_Controls["target"].Text := "Target: " WinGetTitle("ahk_id " UA_Auto_Target)
        catch
            UA_Auto_Controls["target"].Text := "Target unavailable. Capture the desired window."
    }
}

UA_Auto_GuiRecord(*) {
    global UA_Auto_Target
    return UA_Auto_Start("record", UA_Auto_Target, 1, 1, true)
}

UA_Auto_GuiPlay(*) {
    global UA_Auto_Target, UA_Auto_Controls, UA_AT_Timing
    speed := Number(UA_Auto_Controls["speed"].Text)
    repeatText := UA_Auto_Controls["repeat"].Value
    if !RegExMatch(repeatText, "^\d{1,3}$") || repeatText < 1 || repeatText > 100 {
        MsgBox("Repeat must be between 1 and 100.", "Automation")
        return
    }
    return UA_Auto_Start("play", UA_Auto_Target, speed, Integer(repeatText), true, UA_AT_Timing)
}

UA_Auto_CaptureTarget(*) {
    global UA_Auto_Gui
    if UA_Auto_Active()
        return
    UA_Auto_Gui.Hide()
    ToolTip("Switch to the target application now.")
    SetTimer(UA_Auto_CaptureTargetFinish, -3000)
}

UA_Auto_CaptureTargetFinish(*) {
    ToolTip()
    if UA_ModuleEnabled("Automation")
        UA_Auto_Show(WinExist("A"))
}

UA_Auto_Active() {
    global UA_Auto_Job
    return IsObject(UA_Auto_Job)
}

UA_Auto_Show(hwnd := 0, *) {
    global UA_Auto_Gui, UA_Auto_Target, UA_Auto_Controls, UA_Auto_Scope, UA_Auto_Adaptive, UA_AT_Speed, UA_AT_Repeat
    if !UA_ModuleEnabled("Automation")
        return false
    if !hwnd
        hwnd := WinExist("A")
    if hwnd && (!IsObject(UA_Auto_Gui) || hwnd != UA_Auto_Gui.Hwnd)
        UA_Auto_Target := hwnd
    if !IsObject(UA_Auto_Gui) {
        g := Gui(, "Unified Assist — Automation")
        Theme.ApplyWindow(g)
        g.MarginX := 14, g.MarginY := 12
        tabs := g.Add("Tab3", "w600 h365", ["Recorder", "Scheduled tasks"])
        tabs.UseTab(1)
        ; Explicit tab-page geometry avoids cumulative default control margins.
        g.Add("Text", "x30 y52 w90 h24 +0x200", "Record scope")
        UA_Auto_Controls["scope"] := g.Add("DropDownList", "x126 y52 w180 Choose" (UA_Auto_Scope = "window" ? 2 : 1), ["Desktop (default)", "Single window"])
        UA_Auto_Controls["scope"].OnEvent("Change", UA_Auto_SetScope)
        UA_Auto_Controls["adaptive"] := g.Add("CheckBox", "x320 y52 w275 h24 Checked" (UA_Auto_Adaptive ? 1 : 0), "Adaptive native clicks (optional)")
        UA_Auto_Controls["adaptive"].OnEvent("Click", UA_Auto_SetAdaptive)
        UA_Auto_Controls["target"] := g.Add("Text", "x30 y82 w565 h38", "")
        UA_Auto_Controls["capture"] := g.Add("Button", "x30 y125 w132 h30", "Capture target")
        UA_Auto_Controls["capture"].OnEvent("Click", UA_Auto_CaptureTarget)
        g.Add("Button", "x170 y125 w132 h30", "Record").OnEvent("Click", UA_Auto_GuiRecord)
        UA_Auto_Controls["play"] := g.Add("Button", "x310 y125 w132 h30", "Play last")
        UA_Auto_Controls["play"].OnEvent("Click", UA_Auto_GuiPlay)
        g.Add("Button", "x450 y125 w145 h30", "Quick toolbar").OnEvent("Click", UA_Auto_OpenToolbar)
        g.Add("Text", "x30 y172 w102 h24 +0x200", "Playback speed")
        UA_Auto_Controls["speed"] := g.Add("DropDownList", "x140 y172 w85 Choose" (UA_AT_Speed = 0.5 ? 1 : UA_AT_Speed = 1 ? 2 : UA_AT_Speed = 2 ? 3 : 4), ["0.5", "1", "2", "5"])
        g.Add("Text", "x250 y172 w60 h24 +0x200", "Repeat")
        UA_Auto_Controls["repeat"] := g.Add("Edit", "x310 y172 w80 h25 Number", UA_AT_Repeat)
        g.Add("Button", "x410 y172 w87 h25", "Pause / resume").OnEvent("Click", UA_Auto_PauseToggle)
        g.Add("Button", "x505 y172 w90 h25", "Stop").OnEvent("Click", UA_Auto_Stop)
        g.Add("Text", "x30 y212 w565 h20 c" Theme.Get("TextMuted"), "LAST RECORDING")
        UA_Auto_Controls["last"] := g.Add("Text", "x30 y236 w565 h32", "")
        UA_Auto_Controls["save"] := g.Add("Button", "x30 y270 w132 h30", "Save recording")
        UA_Auto_Controls["save"].OnEvent("Click", UA_Auto_Save)
        g.Add("Button", "x170 y270 w132 h30", "Load recording").OnEvent("Click", UA_Auto_OpenSaved)
        UA_Auto_Controls["edit"] := g.Add("Button", "x310 y270 w132 h30", "Edit steps")
        UA_Auto_Controls["edit"].OnEvent("Click", UA_Auto_EditRecording)
        g.Add("Button", "x450 y270 w145 h30", "Saved files").OnEvent("Click", (*) => Run(UA_Auto_Dir()))
        g.Add("Text", "x30 y315 w565 h20 c" Theme.Get("TextMuted"), "Avoid sensitive text. Emergency stop: Ctrl+Alt+Shift+F12")
        UA_Auto_Controls["status"] := g.Add("Text", "x30 y339 w565 h34", "")
        tabs.UseTab(2)
        UA_Auto_TaskControls(g)
        tabs.UseTab()
        g.OnEvent("Close", (*) => g.Hide())
        Theme.ApplyControls(g)
        Theme.ApplyTabControl(tabs.Hwnd)
        UA_Auto_Gui := g
    }
    UA_Auto_Refresh()
    UA_Auto_TaskRefresh()
    UA_Auto_Gui.Show()
    return true
}

UA_Auto_ScheduledReceive(sender, copyData) {
    global UA_Auto_ScheduledPending
    if !UA_ModuleEnabled("Automation") || UA_Auto_Active() || UA_Auto_ModuleBusy() || IsObject(UA_Auto_ScheduledPending)
        return 0
    size := NumGet(copyData, A_PtrSize, "UInt"), ptr := NumGet(copyData, 2 * A_PtrSize, "Ptr")
    if !ptr || size < 6 || size > 512 || Mod(size, 2)
        return 0
    payload := RTrim(StrGet(ptr, size // 2, "UTF-16"), Chr(0))
    if !RegExMatch(payload, "^(UnifiedAssist\.Automation\.\d{14}\.\d{6})\|(\d{14}-\d{6})(?:\|([1-9]|[12]\d|3[012]))?$", &match)
        return 0
    taskName := match[1], runId := match[2]
    dir := UA_Auto_TaskDir(taskName) "\Requests\" runId
    pid := 0
    if !DllCall("GetWindowThreadProcessId", "Ptr", sender, "UInt*", &pid) || !pid
        return 0
    handle := 0
    try {
        if !FileExist(dir "\pid.txt") || Trim(FileRead(dir "\pid.txt", "UTF-8")) != String(pid)
            return 0
        handle := DllCall("OpenProcess", "UInt", 0x100000, "Int", false, "UInt", pid, "Ptr")
        if !handle
            return 0
        request := Map("task", taskName, "dir", dir, "handle", handle, "step", match[3] = "" ? 0 : Integer(match[3]))
        UA_Auto_ScheduledPending := request
        SetTimer(UA_Auto_ScheduledPrompt, -1)
        return 1
    } catch {
        if handle
            DllCall("CloseHandle", "Ptr", handle)
        UA_Auto_ScheduledPending := 0
        return 0
    }
}

UA_Auto_RequestAlive(request) {
    return DirExist(request["dir"]) && request["handle"]
        && DllCall("WaitForSingleObject", "Ptr", request["handle"], "UInt", 0, "UInt") = 0x102
}

UA_Auto_RequestFinish(request, code) {
    if UA_Auto_RequestAlive(request)
        try {
            FileAppend(String(code), request["dir"] "\result.tmp", "UTF-8")
            FileMove(request["dir"] "\result.tmp", request["dir"] "\result.txt", true)
        }
    if request["handle"] {
        DllCall("CloseHandle", "Ptr", request["handle"])
        request["handle"] := 0
    }
}

UA_Auto_ScheduledReject(code) {
    global UA_Auto_ScheduledPending
    if IsObject(UA_Auto_ScheduledPending)
        UA_Auto_RequestFinish(UA_Auto_ScheduledPending, code)
    UA_Auto_ScheduledPending := 0
}

UA_Auto_ScheduledPrompt(*) {
    global UA_Auto_ScheduledPending
    request := UA_Auto_ScheduledPending
    if !IsObject(request)
        return
    try {
        if !UA_Auto_RequestAlive(request) || !UA_ModuleEnabled("Automation") || UA_Auto_Active() {
            UA_Auto_ScheduledReject(3)
            return
        }
        task := UA_Auto_TaskService().GetTask(request["task"])
        if !UA_Auto_TaskOwn(task) || !task.Enabled
            throw Error("Scheduled task no longer available.")
        path := UA_Auto_TaskDir(request["task"]) "\task.json"
        if FileGetSize(path) > 262144
            throw Error("Invalid schedule definition.")
        definition := Json.parse(FileRead(path, "UTF-8"), false, true)
        if definition.Get("version", 0) != 1
            throw Error("Invalid schedule version.")
        if request["step"] {
            steps := definition.Get("steps", [])
            if !(steps is Array) || request["step"] > steps.Length || steps[request["step"]].Get("type", "") != "module"
                throw Error("Not an approved native action step.")
            UA_Auto_ScheduledPending := 0
            UA_Auto_ModuleDispatch(request, steps[request["step"]])
            return
        }
        if definition.Get("kind", "") != "macro"
            throw Error("Not an attended recording schedule.")
        name := definition["name"]
        request["name"] := name
        UA_Auto_Read(UA_Auto_NamePath(name))
        answer := MsgBox("Scheduled recording: " name Chr(10) Chr(10)
            . "Play now? After approving, switch to the starting window or desktop within three seconds."
            . Chr(10) "Do not approve if the desktop is not ready.", "Unified Assist — scheduled recording", "YesNo Default2 Icon! T60")
        if answer != "Yes" {
            UA_Auto_ScheduledReject(4)
            return
        }
        if !UA_Auto_RequestAlive(request) {
            UA_Auto_ScheduledReject(1)
            return
        }
        ToolTip("Prepare the recording's starting desktop. Playback begins in 3 seconds.")
        SetTimer(UA_Auto_ScheduledStart, -3000)
    } catch {
        UA_Auto_ScheduledReject(1)
    }
}

UA_Auto_ScheduledStart(*) {
    global UA_Auto_ScheduledPending, UA_Auto_Last, UA_Auto_Job
    ToolTip()
    request := UA_Auto_ScheduledPending
    if !IsObject(request)
        return
    if !UA_Auto_RequestAlive(request) || !UA_ModuleEnabled("Automation") || UA_Auto_Active() {
        UA_Auto_ScheduledReject(3)
        return
    }
    previous := UA_Auto_Last
    try {
        UA_Auto_Last := UA_Auto_Read(UA_Auto_NamePath(request["name"]))
        if !UA_Auto_Start("play", WinExist("A"))
            throw Error("Playback could not start.")
        UA_Auto_Job["scheduled"] := request
        UA_Auto_ScheduledPending := 0
        if !UA_Auto_RequestAlive(request)
            UA_Auto_Stop()
    } catch {
        UA_Auto_Last := previous
        UA_Auto_ScheduledReject(1)
    }
}

; The emergency gesture remains available when ordinary shortcuts are suspended.
#SuspendExempt True
#HotIf UA_Auto_Active()
^!+F12::UA_Auto_Stop()
#HotIf
#SuspendExempt False
