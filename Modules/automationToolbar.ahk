; Compact, non-activating control surface shared by record and replay.
global UA_AT_Gui := 0, UA_AT_Controls := Map(), UA_AT_Pinned := false, UA_AT_Visible := false
global UA_AT_Timing := "original"
global UA_AT_Layout := "compact", UA_AT_AutoShow := false
global UA_AT_Speed := 1, UA_AT_Repeat := 1, UA_AT_Excluded := "", UA_AT_Allowed := UA_AR_AllowedAll(), UA_AT_PrefsLoaded := false, UA_AT_OptionsGui := 0

UA_Auto_ToolbarEnsure() {
    global UA_AT_Gui, UA_AT_Controls
    if IsObject(UA_AT_Gui)
        return UA_AT_Gui
    g := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000", "Unified Assist Recorder toolbar")
    Theme.ApplyWindow(g)
    g.MarginX := 7, g.MarginY := 6
    g.SetFont("s9")
    UA_AT_Controls["record"] := g.Add("Button", "xm ym w58 h25", "Record")
    UA_AT_Controls["play"] := g.Add("Button", "x+4 yp w48 h25", "Play")
    UA_AT_Controls["loop"] := g.Add("Button", "x+4 yp w48 h25", "Loop")
    UA_AT_Controls["pause"] := g.Add("Button", "x+4 yp w65 h25", "Pause")
    UA_AT_Controls["stop"] := g.Add("Button", "x+4 yp w48 h25", "Stop")
    UA_AT_Controls["layout"] := g.Add("Button", "x+4 yp w48 h25", "Full")
    UA_AT_Controls["close"] := g.Add("Button", "x+4 yp w23 h25", "×")
    UA_AT_Controls["save"] := g.Add("Button", "xm y+4 w58 h25", "Save")
    UA_AT_Controls["load"] := g.Add("Button", "x+4 yp w48 h25", "Load")
    UA_AT_Controls["edit"] := g.Add("Button", "x+4 yp w65 h25", "Cleanup")
    UA_AT_Controls["options"] := g.Add("Button", "x+4 yp w71 h25", "Options")
    UA_AT_Controls["manage"] := g.Add("Button", "x+4 yp w64 h25", "Manage")
    UA_AT_Controls["timing"] := g.Add("Button", "xm y+4 w104 h25", "Timing: Original")
    UA_AT_Controls["pin"] := g.Add("Button", "x+4 yp w118 h25", "Pin toolbar")
    UA_AT_Controls["state"] := g.Add("Text", "xm y+4 w362 h34", "Ready")
    UA_AT_Controls["record"].OnEvent("Click", UA_Auto_ToolbarRecord)
    UA_AT_Controls["play"].OnEvent("Click", UA_Auto_ToolbarPlay)
    UA_AT_Controls["timing"].OnEvent("Click", UA_Auto_TimingCycle)
    UA_AT_Controls["loop"].OnEvent("Click", UA_Auto_ToolbarLoop)
    UA_AT_Controls["save"].OnEvent("Click", UA_Auto_Save)
    UA_AT_Controls["load"].OnEvent("Click", UA_Auto_OpenSaved)
    UA_AT_Controls["edit"].OnEvent("Click", UA_Auto_EditRecording)
    UA_AT_Controls["options"].OnEvent("Click", UA_Auto_ToolbarOptions)
    UA_AT_Controls["manage"].OnEvent("Click", (*) => UA_Auto_Show(WinExist("A")))
    UA_AT_Controls["pause"].OnEvent("Click", UA_Auto_PauseToggle)
    UA_AT_Controls["stop"].OnEvent("Click", UA_Auto_Stop)
    UA_AT_Controls["layout"].OnEvent("Click", UA_Auto_ToolbarToggleLayout)
    UA_AT_Controls["pin"].OnEvent("Click", UA_Auto_ToolbarTogglePin)
    UA_AT_Controls["close"].OnEvent("Click", UA_Auto_ToolbarClose)
    g.OnEvent("Close", UA_Auto_ToolbarClose)
    UA_Auto_LoadToolbarPrefs()
    Theme.ApplyControls(g)
    UA_AT_Gui := g
    return g
}

UA_Auto_ToolbarRecord(*) {
    return UA_Auto_Start("record", WinExist("A"))
}
UA_Auto_ToolbarPlay(*) {
    global UA_AT_Speed, UA_AT_Repeat, UA_AT_Timing
    return UA_Auto_Start("play", WinExist("A"), UA_AT_Speed, UA_AT_Repeat, false, UA_AT_Timing)
}
UA_Auto_ToolbarLoop(*) {
    global UA_AT_Speed, UA_AT_Timing
    ; Zero is the explicit continuous-loop sentinel, not a repeat count.
    return UA_Auto_Start("play", WinExist("A"), UA_AT_Speed, 0, false, UA_AT_Timing)
}
UA_Auto_TimingCycle(*) {
    global UA_AT_Timing, UA_Auto_Status
    if UA_Auto_Active()
        return
    UA_AT_Timing := UA_AT_Timing = "original" ? "smart" : UA_AT_Timing = "smart" ? "fast" : "original"
    try IniWrite(UA_AT_Timing, UA_Auto_Dir() "\Recorder.ini", "Playback", "Timing")
    UA_Auto_Status := UA_AT_Timing = "original" ? "Original timing" : UA_AT_Timing = "smart" ? "Smart: trim pointer travel" : "Fast: trim more idle gaps"
    UA_Auto_ToolbarRefresh()
}

UA_Auto_OpenToolbar(*) {
    global UA_AT_Pinned, UA_Auto_Gui, UA_AT_Visible
    if !UA_ModuleEnabled("Automation")
        return false
    if UA_Auto_Active()
        return UA_AT_Visible
    UA_AT_Pinned := true
    if IsObject(UA_Auto_Gui)
        UA_Auto_Gui.Hide()
    UA_Auto_ToolbarPlace(0, 0, 0)
    UA_Auto_ToolbarRefresh()
    return true
}
UA_Auto_ToolbarToggleLayout(*) {
    global UA_AT_Layout, UA_Auto_Status
    if UA_Auto_Active()
        return
    nextLayout := UA_AT_Layout = "compact" ? "full" : "compact"
    try {
        IniWrite(nextLayout, UA_Auto_Dir() "\Recorder.ini", "Toolbar", "Layout")
        UA_AT_Layout := nextLayout
        UA_Auto_ToolbarPlace(0, 0, 0)
    } catch as err {
        UA_Auto_Status := "Could not change toolbar layout: " err.Message
    }
    UA_Auto_ToolbarRefresh()
}

UA_Auto_ToolbarTogglePin(*) {
    global UA_AT_AutoShow, UA_AT_Pinned, UA_Auto_Status
    if UA_Auto_Active()
        return
    try {
        IniWrite(UA_AT_AutoShow ? "0" : "1", UA_Auto_Dir() "\Recorder.ini", "Toolbar", "AutoShow")
        UA_AT_AutoShow := !UA_AT_AutoShow
        UA_AT_Pinned := true
        UA_Auto_Status := UA_AT_AutoShow ? "Pinned · opens with Unified Assist" : "Unpinned · open manually next time"
    } catch as err {
        UA_Auto_Status := "Could not save pin preference: " err.Message
    }
    UA_Auto_ToolbarRefresh()
}

UA_Auto_ToolbarRestore(*) {
    global UA_AT_AutoShow
    UA_Auto_LoadToolbarPrefs()
    if UA_AT_AutoShow && UA_ModuleEnabled("Automation") && !UA_Auto_Active()
        UA_Auto_OpenToolbar()
}

; Module disable hides the window without changing the user's startup preference.
UA_Auto_ToolbarHide(*) {
    global UA_AT_Gui, UA_AT_Pinned, UA_AT_Visible
    UA_AT_Pinned := false
    if IsObject(UA_AT_Gui)
        UA_AT_Gui.Hide()
    UA_AT_Visible := false
}

UA_Auto_ToolbarClose(*) {
    global UA_AT_AutoShow, UA_Auto_Status
    if UA_Auto_Active()
        UA_Auto_Stop()
    if UA_AT_AutoShow {
        try {
            IniWrite("0", UA_Auto_Dir() "\Recorder.ini", "Toolbar", "AutoShow")
            UA_AT_AutoShow := false
        } catch as err {
            UA_Auto_Status := "Could not clear pin preference: " err.Message
            UA_Auto_ToolbarRefresh()
            return
        }
    }
    UA_Auto_ToolbarHide()
}
UA_Auto_ToolbarFinish() {
    global UA_AT_Gui, UA_AT_Pinned, UA_AT_Visible, UA_AT_AutoShow
    if !IsObject(UA_AT_Gui)
        return
    if (UA_AT_Pinned || UA_AT_AutoShow) && UA_ModuleEnabled("Automation")
        UA_Auto_ToolbarPlace(0, 0, 0)
    else {
        UA_AT_Gui.Hide()
        UA_AT_Visible := false
    }
    UA_Auto_ToolbarRefresh()
}

UA_AT_Overlap(a,b) => a[1] < b[3] && a[3] > b[1] && a[2] < b[4] && a[4] > b[2]

UA_Auto_ToolbarPrepare(mode, target, hwnd, recording) {
    g := UA_Auto_ToolbarEnsure()
    UA_Auto_ToolbarPlace(mode, target, recording, hwnd)
    return g.Hwnd
}

; Keep the same HWND and controls in both layouts. Explicit client dimensions
; keep hidden controls from contributing to the compact window's size.
UA_Auto_ToolbarApplyLayout(g, compactOnly := false) {
    global UA_AT_Controls, UA_AT_Layout
    isFull := UA_AT_Layout = "full" && !compactOnly
    for controlKey in ["save","load","edit","options","manage","timing","pin"]
        UA_AT_Controls[controlKey].Visible := isFull
    UA_AT_Controls["layout"].Text := isFull ? "Less" : "Full"
    UA_AT_Controls["state"].Move(7, isFull ? 93 : 35, 362, isFull ? 34 : 20)
    g.Show("NA w376 h" (isFull ? 133 : 61))
}

; Avoid recorded pointer positions (including drag samples) during playback.
; In single-window mode keep the toolbar outside the target client area.
; If no candidate is clear, hide the toolbar and preserve emergency stop.
UA_Auto_ToolbarPlace(mode, target, recording, hwnd := 0, compactOnly := false) {
    global UA_AT_Visible, UA_AT_Layout
    g := UA_Auto_ToolbarEnsure()
    UA_Auto_ToolbarApplyLayout(g, compactOnly)
    rect := UA_ANT_Rect(g.Hwnd), w := rect[3]-rect[1], h := rect[4]-rect[2]
    points := [], blocked := 0
    if IsObject(target) && target.Get("scope", "window") = "window" && hwnd {
        try {
            WinGetClientPos(&x,&y,&cw,&ch,"ahk_id " hwnd)
            blocked := [x,y,x+cw,y+ch]
        }
    }
    if mode = "play" && IsObject(recording) && recording["target"].Get("scope","window") = "desktop" {
        for p in UA_AR_Parse(recording["events"],target["width"],target["height"])
            if p[2] != "k"
                points.Push([target["x"]+p[3],target["y"]+p[4]])
    }
    loop MonitorGetCount() {
        MonitorGetWorkArea(A_Index,&left,&top,&right,&bottom)
        for candidate in [[right-w-10,top+10],[left+10,top+10],[right-w-10,bottom-h-10],[left+10,bottom-h-10]] {
            x := candidate[1], y := candidate[2]
            area := [x,y,x+w,y+h]
            if x < left || y < top || x+w > right || y+h > bottom
                continue
            if mode = "play" && IsObject(blocked) && UA_AT_Overlap(area,blocked)
                continue
            clear := true
            for point in points {
                if point[1] >= x-8 && point[1] <= x+w+8 && point[2] >= y-8 && point[2] <= y+h+8 {
                    clear := false
                    break
                }
            }
            if !clear
                continue
            if !DllCall("SetWindowPos","Ptr",g.Hwnd,"Ptr",-1,"Int",x,"Int",y,"Int",0,"Int",0,"UInt",0x0011)
                continue
            UA_AT_Visible := true
            return
        }
    }
    ; Try a smaller non-obstructing footprint before hiding for playback.
    if mode = "play" && UA_AT_Layout = "full" && !compactOnly
        return UA_Auto_ToolbarPlace(mode, target, recording, hwnd, true)
    g.Hide()
    UA_AT_Visible := false
}

UA_Auto_ToolbarRefresh(*) {
    global UA_AT_Gui, UA_AT_Controls, UA_Auto_Job, UA_Auto_Last, UA_Auto_Status, UA_AT_Speed, UA_AT_Repeat, UA_AT_Timing, UA_AT_AutoShow
    if !IsObject(UA_AT_Gui)
        return
    job := UA_Auto_Job
    active := IsObject(job), paused := false, requested := false
    if active {
        paused := !!FileExist(job["dir"] "\paused")
        requested := !!FileExist(job["dir"] "\pause")
    }
    UA_AT_Controls["layout"].Enabled := !active
    UA_AT_Controls["pin"].Enabled := !active
    UA_AT_Controls["pin"].Text := UA_AT_AutoShow ? "Unpin toolbar" : "Pin toolbar"
    UA_AT_Controls["record"].Enabled := !active
    UA_AT_Controls["play"].Enabled := !active && IsObject(UA_Auto_Last)
    UA_AT_Controls["loop"].Enabled := !active && IsObject(UA_Auto_Last)
    UA_AT_Controls["timing"].Enabled := !active
    UA_AT_Controls["timing"].Text := "Timing: " (UA_AT_Timing = "original" ? "Original" : UA_AT_Timing = "smart" ? "Smart" : "Fast")
    UA_AT_Controls["save"].Enabled := !active && IsObject(UA_Auto_Last)
    UA_AT_Controls["edit"].Enabled := !active && IsObject(UA_Auto_Last)
    UA_AT_Controls["load"].Enabled := !active
    UA_AT_Controls["options"].Enabled := !active
    UA_AT_Controls["manage"].Enabled := !active
    UA_AT_Controls["pause"].Enabled := active && job["ready"] && !job["stop"]
    UA_AT_Controls["pause"].Text := requested ? "Resume" : "Pause"
    UA_AT_Controls["stop"].Enabled := active && !job["stop"]
    if !active
        status := UA_Auto_Status " · " UA_AT_Speed "x / " UA_AT_Repeat " repeat(s)"
    else if job["stop"]
        status := "Stopping..."
    else if paused
        status := "Paused · " job["count"] " events"
    else if requested
        status := "Pausing after current gesture..."
    else
        status := (job.Get("loop", false) ? "Loop · " : "") UA_Auto_Status
    if active && job.Get("timingInfo", "") != "" && !paused && !requested && !job["stop"]
        status .= "`n" job["timingInfo"]
    UA_AT_Controls["state"].Text := status
}


UA_Auto_LoadToolbarPrefs() {
    global UA_AT_PrefsLoaded, UA_AT_Speed, UA_AT_Repeat, UA_AT_Excluded, UA_AT_Allowed, UA_Auto_Scope, UA_Auto_Adaptive, UA_AT_Timing, UA_AT_Layout, UA_AT_AutoShow
    if UA_AT_PrefsLoaded
        return
    UA_AT_PrefsLoaded := true
    path := UA_Auto_Dir() "\Recorder.ini"
    try {
        UA_AT_Layout := IniRead(path, "Toolbar", "Layout", "compact") = "full" ? "full" : "compact"
        UA_AT_AutoShow := IniRead(path, "Toolbar", "AutoShow", "0") = "1"
        timing := IniRead(path, "Playback", "Timing", "original")
        if timing = "original" || timing = "smart" || timing = "fast"
            UA_AT_Timing := timing
        speed := IniRead(path, "Playback", "Speed", "1")
        repeats := IniRead(path, "Playback", "Repeat", "1")
        if RegExMatch(speed, "^(0\.5|1|2|5)$")
            UA_AT_Speed := Number(speed)
        if RegExMatch(repeats, "^\d{1,3}$") && repeats >= 1 && repeats <= 100
            UA_AT_Repeat := Integer(repeats)
        raw := IniRead(path, "Capture", "Exclude", "")
        UA_AR_ExcludeMap(raw)
        UA_AT_Excluded := raw
        for kind in UA_AT_Allowed
            UA_AT_Allowed[kind] := IniRead(path, "Capture", kind, "1") = "1"
        UA_Auto_Scope := IniRead(path, "Capture", "Scope", "desktop") = "window" ? "window" : "desktop"
        UA_Auto_Adaptive := IniRead(path, "Capture", "Adaptive", "0") = "1"
    }
}

UA_Auto_WriteFilters(dir) {
    global UA_AT_Excluded, UA_AT_Allowed
    UA_Auto_LoadToolbarPrefs()
    if UA_AT_Excluded != ""
        FileAppend(UA_AT_Excluded, dir "\exclude.txt", "UTF-8")
    types := ""
    for kind, enabled in UA_AT_Allowed
        if enabled
            types .= (types = "" ? "" : "|") kind
    FileAppend(types, dir "\types.txt", "UTF-8")
}

UA_Auto_ToolbarOptions(*) {
    global UA_AT_OptionsGui, UA_AT_Speed, UA_AT_Repeat, UA_AT_Excluded, UA_AT_Allowed, UA_Auto_Scope, UA_Auto_Adaptive
    if UA_Auto_Active()
        return
    if IsObject(UA_AT_OptionsGui) {
        UA_AT_OptionsGui.Show()
        return
    }
    g := Gui("+AlwaysOnTop", "Recorder options")
    Theme.ApplyWindow(g)
    g.MarginX := 12, g.MarginY := 10
    g.Add("Text", "w435", "Playback")
    g.Add("Text", "w100 +0x200", "Speed")
    speed := g.Add("DropDownList", "x+6 yp w85 Choose" (UA_AT_Speed = 0.5 ? 1 : UA_AT_Speed = 1 ? 2 : UA_AT_Speed = 2 ? 3 : 4), ["0.5", "1", "2", "5"])
    g.Add("Text", "x+18 yp w65 +0x200", "Repeats")
    repeats := g.Add("Edit", "x+6 yp w75 Number", UA_AT_Repeat)
    g.Add("Text", "xm w435", "Loop repeats until Stop or the ten-minute limit. Use the toolbar Timing button to choose Original, Smart (pointer travel), or Fast (more idle gaps). Timing modes do not detect loading; preview first.")
    g.Add("Text", "xm w435", "Record scope")
    scope := g.Add("DropDownList", "w200 Choose" (UA_Auto_Scope = "window" ? 2 : 1), ["Desktop", "Single window"])
    adaptive := g.Add("CheckBox", "w435 Checked" (UA_Auto_Adaptive ? 1 : 0), "Adaptive native clicks (desktop only)")
    g.Add("Text", "w435", "Include interactions")
    boxes := Map()
    for kind, labelText in Map("keyboard","Keyboard / chords","click","Mouse clicks","drag","Mouse drags","scroll","Scrolling")
        boxes[kind] := g.Add("CheckBox", "w435 Checked" (UA_AT_Allowed[kind] ? 1 : 0), labelText)
    g.Add("Text", "w435", "Exclude applications (executable names, comma-separated)")
    exclude := g.Add("Edit", "w435", UA_AT_Excluded)
    g.Add("Button", "w160", "Choose running app...").OnEvent("Click", (*) => UA_Auto_ChooseExcluded(exclude, g))
    g.Add("Text", "w435", "Filters apply before the recording is saved. Mixed gestures are removed together. Do not record passwords or other sensitive input.")
    g.Add("Button", "w100 Default", "Apply").OnEvent("Click", (*) => UA_Auto_ToolbarOptionsSave(speed,repeats,scope,adaptive,boxes,exclude))
    g.Add("Button", "x+6 w100", "Cancel").OnEvent("Click", UA_Auto_ToolbarOptionsClose)
    g.OnEvent("Close", UA_Auto_ToolbarOptionsClose)
    Theme.ApplyControls(g)
    UA_AT_OptionsGui := g
    g.Show()
}

UA_Auto_ChooseExcluded(exclude, owner) {
    seen := Map(), names := []
    for hwnd in WinGetList() {
        try {
            name := StrLower(WinGetProcessName("ahk_id " hwnd))
            if UA_AR_ValidApp(name) && !seen.Has(name) {
                seen[name] := true
                names.Push(name)
            }
        }
    }
    if !names.Length
        return
    g := Gui("+Owner" owner.Hwnd " +AlwaysOnTop", "Exclude application")
    Theme.ApplyWindow(g)
    choices := g.Add("ListBox", "w330 r10 Multi", names)
    g.Add("Button", "w100 Default", "Add").OnEvent("Click", (*) => UA_Auto_ChooseExcludedApply(g, choices, exclude, names))
    g.Add("Button", "x+6 w100", "Cancel").OnEvent("Click", (*) => g.Destroy())
    Theme.ApplyControls(g)
    g.Show()
}

UA_Auto_ChooseExcludedApply(g, choices, exclude, names) {
    selected := choices.Value
    if selected is Array {
        try existing := UA_AR_ExcludeMap(exclude.Value)
        catch as err {
            MsgBox(err.Message, "Exclude applications", 48)
            return
        }
        for idx in selected
            existing[names[idx]] := true
        raw := ""
        for name in existing
            raw .= (raw = "" ? "" : ", ") name
        exclude.Value := raw
    }
    g.Destroy()
}

UA_Auto_ToolbarOptionsClose(*) {
    global UA_AT_OptionsGui
    if IsObject(UA_AT_OptionsGui)
        UA_AT_OptionsGui.Destroy()
    UA_AT_OptionsGui := 0
}

UA_Auto_ToolbarOptionsSave(speed,repeats,scope,adaptive,boxes,exclude) {
    global UA_AT_Speed, UA_AT_Repeat, UA_AT_Excluded, UA_AT_Allowed, UA_Auto_Scope, UA_Auto_Adaptive, UA_Auto_Controls
    if UA_Auto_Active()
        return
    try {
        if !RegExMatch(repeats.Value, "^\d{1,3}$") || repeats.Value < 1 || repeats.Value > 100
            throw Error("Repeats must be 1–100.")
        excluded := UA_AR_ExcludeMap(exclude.Value), raw := "", enabled := 0, next := Map()
        for name in excluded
            raw .= (raw = "" ? "" : ", ") name
        for kind, box in boxes {
            next[kind] := !!box.Value
            enabled += box.Value
        }
        if !enabled
            throw Error("Keep at least one interaction type.")
        path := UA_Auto_Dir() "\Recorder.ini"
        IniWrite(speed.Text, path, "Playback", "Speed")
        IniWrite(repeats.Value, path, "Playback", "Repeat")
        IniWrite(raw, path, "Capture", "Exclude")
        IniWrite(scope.Value = 2 ? "window" : "desktop", path, "Capture", "Scope")
        IniWrite(adaptive.Value ? "1" : "0", path, "Capture", "Adaptive")
        for kind, value in next
            IniWrite(value ? "1" : "0", path, "Capture", kind)
        UA_AT_Speed := Number(speed.Text), UA_AT_Repeat := Integer(repeats.Value)
        UA_AT_Excluded := raw, UA_AT_Allowed := next
        UA_Auto_Scope := scope.Value = 2 ? "window" : "desktop"
        UA_Auto_Adaptive := !!adaptive.Value
        if UA_Auto_Controls.Has("scope") {
            UA_Auto_Controls["scope"].Choose(scope.Value)
            UA_Auto_Controls["adaptive"].Value := adaptive.Value
            UA_Auto_Controls["speed"].Choose(speed.Value)
            UA_Auto_Controls["repeat"].Value := repeats.Value
        }
        UA_Auto_ToolbarOptionsClose()
        UA_Auto_Refresh()
    } catch as err {
        MsgBox(err.Message, "Recorder options", 48)
    }
}
