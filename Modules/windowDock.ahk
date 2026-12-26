; Window Dock: session-local exact-window pins, independent of Floater.
; No persistent HWNDs, no automatic launch, no taskbar replacement.
class UA_WD_State {
    static Pins := []
    static Gui := 0
    static Hits := Map()
    static Marks := Map()
    static Config := 0
    static Hooks := []
    static Callback := 0
    static Dead := Map()
    static Sequence := 0
    static Drag := 0
    static Hover := 0
    static Hovered := false
    static MenuOpen := false
    static Busy := false
    static Pending := false
    static Fallback := false
    static LastX := 0
    static LastY := 0
    static Width := 0
    static Height := 0
    static WorkWidth := 0
    static WorkHeight := 0
    static Positioned := false
    static Settings := 0
}

UA_WD_Defaults() => Map("attach", true, "vertical", true, "size", 32,
    "opacity", 95, "titles", true, "indicator", true, "positioned", false, "x", 0, "y", 0)

UA_WD_Config() {
    if !IsObject(UA_WD_State.Config) {
        wdCfg := UA_WD_Defaults()
        wdPath := UA_GetConfigPath("WindowDock.json")
        try {
            if FileExist(wdPath) {
                wdSaved := Json.parse(FileRead(wdPath, "UTF-8"), false, true)
                for wdKey, wdValue in wdCfg
                    if wdSaved.Has(wdKey) && IsNumber(wdSaved[wdKey])
                        wdCfg[wdKey] := wdSaved[wdKey]
            }
        }
        if !(wdCfg["size"] = 24 || wdCfg["size"] = 32 || wdCfg["size"] = 40)
            wdCfg["size"] := 32
        wdCfg["opacity"] := Max(30, Min(100, wdCfg["opacity"]))
        UA_WD_State.Config := wdCfg
    }
    return UA_WD_State.Config
}

UA_WD_Save() {
    try UA_Config_Write(UA_GetConfigPath("WindowDock.json"), UA_WD_Config())
    catch as wdErr
        UA_Diag_Record("Window Dock", "Save settings", wdErr)
}

UA_WD_Enable(*) {
    UA_WD_Config()
    UA_FL_InstallDisplayHooks()
    static wdInstalled := false
    if wdInstalled
        return
    wdInstalled := true
    OnMessage(0x0200, UA_WD_MouseMove)
    OnMessage(0x0201, UA_WD_MouseDown)
    OnMessage(0x0202, UA_WD_MouseUp)
    OnMessage(0x0208, UA_WD_MiddleUp)
    OnMessage(0x0215, UA_WD_CaptureLost)
    OnExit(UA_WD_Disable)
}

UA_WD_Disable(*) {
    UA_WD_StopHooks()
    SetTimer(UA_WD_Sync, 0)
    SetTimer(UA_WD_Follow, 0)
    UA_WD_CancelDrag()
    UA_WD_HideTip()
    UA_WD_State.Pins := []
    UA_WD_State.Dead := Map()
    UA_WD_State.Pending := false
    UA_WD_DestroyGui()
}

UA_WD_Notice(wdMessage) {
    ToolTip(wdMessage, , , 18)
    SetTimer(UA_WD_HideTip, -1800)
}

UA_WD_HideTip(*) {
    ToolTip(,,,18)
    UA_WD_State.Hover := 0
}

UA_WD_Identity(wdHwnd) {
    wdPid := 0
    wdThread := DllCall("user32\GetWindowThreadProcessId", "Ptr", wdHwnd, "UInt*", &wdPid, "UInt")
    return [wdPid, wdThread]
}

UA_WD_Valid(wdPin) {
    wdHwnd := wdPin["hwnd"]
    if UA_WD_State.Dead.Get(wdHwnd, 0) = wdPin["seq"]
        return false
    if !DllCall("user32\IsWindow", "Ptr", wdHwnd, "Int")
        return false
    wdIdentity := UA_WD_Identity(wdHwnd)
    return wdIdentity[1] = wdPin["pid"] && wdIdentity[2] = wdPin["thread"]
}

UA_WD_Index(wdHwnd) {
    for wdIndex, wdPin in UA_WD_State.Pins
        if wdPin["hwnd"] = wdHwnd
            return wdIndex
    return 0
}

UA_WD_Candidate(wdHwnd, wdExpectedPid := 0) {
    if !wdHwnd || !DllCall("user32\IsWindowVisible", "Ptr", wdHwnd, "Int")
        return 0
    if DllCall("user32\GetAncestor", "Ptr", wdHwnd, "UInt", 2, "Ptr") != wdHwnd
        return 0
    wdIdentity := UA_WD_Identity(wdHwnd)
    if !wdIdentity[1] || wdIdentity[1] = DllCall("GetCurrentProcessId", "UInt")
        return 0
    if wdExpectedPid && wdIdentity[1] != wdExpectedPid
        return 0
    try {
        wdClass := WinGetClass("ahk_id " wdHwnd)
        if wdClass = "Progman" || wdClass = "WorkerW" || wdClass = "Shell_TrayWnd"
            || wdClass = "Shell_SecondaryTrayWnd" || wdClass = "NotifyIconOverflowWindow"
            return 0
        wdTitle := WinGetTitle("ahk_id " wdHwnd)
        if wdTitle = ""
            return 0
        wdExe := WinGetProcessName("ahk_id " wdHwnd)
        wdPath := ""
        try wdPath := WinGetProcessPath("ahk_id " wdHwnd)
        wdCloaked := 0
        if DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", wdHwnd, "UInt", 14,
            "UInt*", &wdCloaked, "UInt", 4, "Int") = 0 && wdCloaked
            return 0
        return Map("hwnd", wdHwnd, "pid", wdIdentity[1], "thread", wdIdentity[2],
            "title", wdTitle, "exe", wdExe, "path", wdPath)
    } catch {
        return 0
    }
}

UA_WD_Toggle(wdHwnd := 0, wdExpectedPid := 0) {
    if !UA_ModuleEnabled("Window Dock")
        return false
    UA_WD_Enable()
    if !wdHwnd
        wdHwnd := WinExist("A")
    wdIndex := UA_WD_Index(wdHwnd)
    if wdIndex {
        wdPin := UA_WD_State.Pins[wdIndex]
        if UA_WD_Valid(wdPin) && (!wdExpectedPid || wdPin["pid"] = wdExpectedPid) {
            UA_WD_Remove(wdPin["seq"])
            return true
        }
        UA_WD_State.Pins.RemoveAt(wdIndex)
    }
    wdPin := UA_WD_Candidate(wdHwnd, wdExpectedPid)
    if !IsObject(wdPin) {
        UA_WD_Notice("Select a running application window first.")
        UA_WD_Render()
        return false
    }
    if UA_WD_State.Pins.Length >= 32 {
        UA_WD_Notice("Window Dock is full (32 windows).")
        return false
    }
    wdPin["seq"] := ++UA_WD_State.Sequence
    if UA_WD_State.Dead.Has(wdHwnd)
        UA_WD_State.Dead.Delete(wdHwnd)
    UA_WD_State.Pins.Push(wdPin)
    UA_WD_StartHooks()
    UA_WD_Render()
    return true
}

UA_WD_Find(wdSeq) {
    for wdPin in UA_WD_State.Pins
        if wdPin["seq"] = wdSeq
            return wdPin
    return 0
}

UA_WD_Remove(wdSeq, *) {
    for wdIndex, wdPin in UA_WD_State.Pins {
        if wdPin["seq"] = wdSeq {
            UA_WD_State.Pins.RemoveAt(wdIndex)
            break
        }
    }
    UA_WD_Render()
}

UA_WD_Clear(*) {
    UA_WD_State.Pins := []
    UA_WD_Render()
}

UA_WD_Activate(wdSeq, *) {
    wdPin := UA_WD_Find(wdSeq)
    if !IsObject(wdPin)
        return
    if !UA_WD_Valid(wdPin) {
        UA_WD_Remove(wdSeq)
        return
    }
    wdTarget := "ahk_id " wdPin["hwnd"]
    try {
        if !DllCall("user32\IsWindowVisible", "Ptr", wdPin["hwnd"], "Int") {
            UA_WD_Notice("Window is hidden; restore it from its original control.")
            return
        }
        if DllCall("user32\IsIconic", "Ptr", wdPin["hwnd"], "Int")
            WinRestore(wdTarget)
        if UA_WD_Valid(wdPin)
            WinActivate(wdTarget)
    } catch as wdErr {
        UA_Diag_Record("Window Dock", "Activate window", wdErr)
    }
    UA_WD_UpdateActive()
}

; Only subscribe while at least one live pin exists. Native callbacks defer
; GUI work to a normal AHK thread. A bounded fallback runs only if a hook fails.
UA_WD_StartHooks() {
    if UA_WD_State.Hooks.Length
        return
    if !UA_WD_State.Callback
        UA_WD_State.Callback := CallbackCreate(UA_WD_Event, , 7)
    for wdEvent in [0x0003, 0x8001] {
        wdHook := DllCall("user32\SetWinEventHook", "UInt", wdEvent, "UInt", wdEvent,
            "Ptr", 0, "Ptr", UA_WD_State.Callback, "UInt", 0, "UInt", 0,
            "UInt", wdEvent = 0x0003 ? 0 : 0x0002, "Ptr")
        if wdHook
            UA_WD_State.Hooks.Push(wdHook)
    }
    UA_WD_State.Fallback := UA_WD_State.Hooks.Length != 2
    if UA_WD_State.Fallback
        SetTimer(UA_WD_FallbackTick, 1000)
}

UA_WD_StopHooks() {
    for wdHook in UA_WD_State.Hooks
        DllCall("user32\UnhookWinEvent", "Ptr", wdHook, "Int")
    UA_WD_State.Hooks := []
    UA_WD_State.Fallback := false
    SetTimer(UA_WD_FallbackTick, 0)
    ; Keep callback allocated for process lifetime: queued OS callbacks
    ; must never jump into freed AHK callback memory.
}

UA_WD_Event(wdHook, wdEvent, wdHwnd, wdObject, wdChild, wdThread, wdTime) {
    if !UA_WD_State.Pins.Length
        return
    wdKnown := false
    for wdRegistered in UA_WD_State.Hooks
        if wdRegistered = wdHook
            wdKnown := true
    if !wdKnown
        return
    if wdEvent = 0x8001 {
        if wdObject != 0 || wdChild != 0
            return
        wdIndex := UA_WD_Index(wdHwnd)
        if !wdIndex
            return
        UA_WD_State.Dead[wdHwnd] := UA_WD_State.Pins[wdIndex]["seq"]
    }
    SetTimer(UA_WD_Sync, -10)
}

UA_WD_FallbackTick(*) {
    UA_WD_Sync()
}

UA_WD_Sync(*) {
    if UA_WD_State.Busy || IsObject(UA_WD_State.Drag) {
        UA_WD_State.Pending := true
        return
    }
    wdChanged := false
    wdIndex := UA_WD_State.Pins.Length
    while wdIndex {
        if !UA_WD_Valid(UA_WD_State.Pins[wdIndex]) {
            UA_WD_State.Pins.RemoveAt(wdIndex)
            wdChanged := true
        }
        wdIndex--
    }
    UA_WD_State.Dead := Map()
    if wdChanged
        UA_WD_Render()
    else
        UA_WD_UpdateActive()
}

UA_WD_UpdateActive() {
    wdActive := WinExist("A")
    for wdSeq, wdMark in UA_WD_State.Marks {
        wdPin := UA_WD_Find(wdSeq)
        if IsObject(wdPin)
            try wdMark.Visible := UA_WD_Config()["indicator"] && wdPin["hwnd"] = wdActive
    }
}

UA_WD_AddIcon(wdGui, wdPin, wdOptions) {
    wdHwnd := wdPin["hwnd"]
    wdIcon := 0
    ; Do not let an unresponsive third-party window block the UI indefinitely.
    for wdKind in [2, 0, 1] {
        wdResult := 0
        if !DllCall("user32\SendMessageTimeoutW", "Ptr", wdHwnd, "UInt", 0x007F,
            "Ptr", wdKind, "Ptr", 0, "UInt", 0x0002, "UInt", 50,
            "Ptr*", &wdResult, "Ptr")
            break
        if wdResult {
            wdIcon := wdResult
            break
        }
    }
    if !wdIcon {
        wdGetClass := A_PtrSize = 8 ? "user32\GetClassLongPtrW" : "user32\GetClassLongW"
        wdIcon := DllCall(wdGetClass, "Ptr", wdHwnd, "Int", -34, "Ptr")
        if !wdIcon
            wdIcon := DllCall(wdGetClass, "Ptr", wdHwnd, "Int", -14, "Ptr")
    }
    ; HICON:* instructs AHK to copy a borrowed icon, not destroy its owner's handle.
    if wdIcon {
        try return wdGui.AddPicture(wdOptions " +0x100 AltSubmit BackgroundTrans", "HICON:*" wdIcon)
    }
    if wdPin["path"] != "" {
        try return wdGui.AddPicture(wdOptions " +0x100 AltSubmit BackgroundTrans", wdPin["path"])
    }
    return wdGui.AddText(wdOptions " Center +0x100 +0x200 BackgroundTrans",
        StrUpper(SubStr(wdPin["exe"], 1, 2)))
}

UA_WD_DestroyGui() {
    SetTimer(UA_WD_HoverTick, 0)
    UA_WD_State.Hovered := false
    UA_WD_HideTip()
    UA_WD_State.Hits := Map()
    UA_WD_State.Marks := Map()
    if IsObject(UA_WD_State.Gui) {
        wdGui := UA_WD_State.Gui
        UA_WD_State.Gui := 0
        try wdGui.Destroy()
    }
}

UA_WD_Anchor() {
    global UA_Floater_Gui
    if UA_WD_Config()["attach"] && UA_ModuleEnabled("Floater")
        && IsObject(UA_Floater_Gui) && DllCall("user32\IsWindowVisible", "Ptr", UA_Floater_Gui.Hwnd, "Int")
        return UA_FL_WindowRect(UA_Floater_Gui.Hwnd)
    return 0
}

UA_WD_Work(wdAnchor := 0) {
    wdCfg := UA_WD_Config()
    if IsObject(wdAnchor)
        wdMonitor := UA_FL_MonitorFromPoint(wdAnchor["left"], wdAnchor["top"])
    else if wdCfg["positioned"]
        wdMonitor := UA_FL_MonitorFromPoint(wdCfg["x"], wdCfg["y"])
    else if UA_WD_State.Positioned
        wdMonitor := UA_FL_MonitorFromPoint(UA_WD_State.LastX, UA_WD_State.LastY)
    else
        wdMonitor := DllCall("user32\MonitorFromWindow", "Ptr", 0, "UInt", 1, "Ptr")
    wdWork := UA_FL_MonitorRect(wdMonitor)
    if !IsObject(wdWork)
        wdWork := UA_FL_WorkAreaFor(0)
    return wdWork
}

UA_WD_Render(*) {
    if UA_WD_State.Busy {
        UA_WD_State.Pending := true
        return
    }
    Critical
    UA_WD_State.Busy := true
    try {
        UA_WD_CancelDrag()
        UA_WD_DestroyGui()
        if !UA_ModuleEnabled("Window Dock") || !UA_WD_State.Pins.Length {
            UA_WD_StopHooks()
            return
        }
        wdCfg := UA_WD_Config()
        wdWork := UA_WD_Work(UA_WD_Anchor())
        UA_WD_State.WorkWidth := wdWork["right"] - wdWork["left"]
        UA_WD_State.WorkHeight := wdWork["bottom"] - wdWork["top"]
        wdSize := wdCfg["size"], wdCell := wdSize + 10
        wdCount := UA_WD_State.Pins.Length
        wdMaxRows := Max(1, Floor((wdWork["bottom"] - wdWork["top"] - 32) / wdCell))
        wdMaxCols := Max(1, Floor((wdWork["right"] - wdWork["left"] - 20) / wdCell))
        if wdCfg["vertical"] {
            wdRows := Min(wdCount, wdMaxRows)
            wdCols := Ceil(wdCount / wdRows)
        } else {
            wdCols := Min(wdCount, wdMaxCols)
            wdRows := Ceil(wdCount / wdCols)
        }
        UA_WD_State.Width := wdCols * wdCell + 8
        UA_WD_State.Height := wdRows * wdCell + 20
        wdGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000 -DPIScale", "Window Dock")
        Theme.ApplyWindow(wdGui)
        wdGui.BackColor := Theme.Get("SurfaceElevated")
        wdGui.MarginX := 0, wdGui.MarginY := 0
        UA_WD_State.Gui := wdGui
        wdGrip := wdGui.AddText("x4 y2 w" (UA_WD_State.Width - 8)
            " h12 Center +0x100 c" Theme.Get("TextMuted"), "···")
        UA_WD_State.Hits[wdGrip.Hwnd] := -1
        for wdIndex, wdPin in UA_WD_State.Pins {
            wdCol := wdCfg["vertical"] ? Floor((wdIndex - 1) / wdRows) : Mod(wdIndex - 1, wdCols)
            wdRow := wdCfg["vertical"] ? Mod(wdIndex - 1, wdRows) : Floor((wdIndex - 1) / wdCols)
            wdX := 9 + wdCol * wdCell, wdY := 16 + wdRow * wdCell
            wdOptions := "x" wdX " y" wdY " w" wdSize " h" wdSize
            wdCtrl := UA_WD_AddIcon(wdGui, wdPin, wdOptions)
            UA_WD_State.Hits[wdCtrl.Hwnd] := wdPin["seq"]
            wdMark := wdGui.AddText("x" (wdX - 4) " y" wdY " w3 h" wdSize
                " Background" Theme.Get("Accent") " Hidden", "")
            UA_WD_State.Marks[wdPin["seq"]] := wdMark
        }
        wdGui.OnEvent("ContextMenu", UA_WD_ContextMenu)
        UA_WD_Reposition(true)
        UA_WD_SetHoverOpacity(false, true)
        UA_WD_HoverTick()
        UA_WD_UpdateActive()
    } finally {
        UA_WD_State.Busy := false
        if UA_WD_State.Pending {
            UA_WD_State.Pending := false
            SetTimer(UA_WD_Sync, -10)
        }
    }
}

UA_WD_Reposition(wdShow := false) {
    if !IsObject(UA_WD_State.Gui)
        return
    wdCfg := UA_WD_Config(), wdAnchor := UA_WD_Anchor()
    wdWork := UA_WD_Work(wdAnchor)
    wdW := UA_WD_State.Width, wdH := UA_WD_State.Height
    if IsObject(wdAnchor) {
        ; Existing notification/action dock gets priority; avoid its occupied
        ; rectangle and prefer below the character, then above or either side.
        wdProtected := UA_Dock_ProtectedRect(wdAnchor)
        wdCandidates := [
            [Round((wdAnchor["left"] + wdAnchor["right"] - wdW) / 2), wdProtected["bottom"] + 6],
            [Round((wdAnchor["left"] + wdAnchor["right"] - wdW) / 2), wdProtected["top"] - wdH - 6],
            [wdProtected["left"] - wdW - 6, wdAnchor["top"]],
            [wdProtected["right"] + 6, wdAnchor["top"]]]
        wdPos := 0
        for wdCandidate in wdCandidates {
            wdTry := UA_FL_ClampRect(Map("x", wdCandidate[1], "y", wdCandidate[2]), wdW, wdH, wdWork)
            wdRect := Map("left", wdTry["x"], "top", wdTry["y"],
                "right", wdTry["x"] + wdW, "bottom", wdTry["y"] + wdH)
            if !UA_FL_RectOverlap(wdRect, wdProtected) {
                wdPos := wdTry
                break
            }
        }
        if !IsObject(wdPos)
            wdPos := UA_FL_ClampRect(Map("x", wdWork["right"] - wdW - 12,
                "y", wdWork["top"] + 16), wdW, wdH, wdWork)
    } else {
        wdX := wdCfg["positioned"] ? wdCfg["x"] : UA_WD_State.Positioned ? UA_WD_State.LastX : wdWork["right"] - wdW - 16
        wdY := wdCfg["positioned"] ? wdCfg["y"] : UA_WD_State.Positioned ? UA_WD_State.LastY : wdWork["top"] + 140
        wdPos := UA_FL_ClampRect(Map("x", wdX, "y", wdY), wdW, wdH, wdWork)
    }
    UA_WD_State.LastX := wdPos["x"], UA_WD_State.LastY := wdPos["y"]
    UA_WD_State.Positioned := true
    if wdShow
        UA_WD_State.Gui.Show("NA x" wdPos["x"] " y" wdPos["y"] " w" wdW " h" wdH)
    else
        UA_WD_State.Gui.Move(wdPos["x"], wdPos["y"])
}

UA_WD_Follow(*) {
    if UA_WD_State.Busy || IsObject(UA_WD_State.Drag)
        return
    if !IsObject(UA_WD_State.Gui)
        return
    wdWork := UA_WD_Work(UA_WD_Anchor())
    if wdWork["right"] - wdWork["left"] != UA_WD_State.WorkWidth
        || wdWork["bottom"] - wdWork["top"] != UA_WD_State.WorkHeight
        UA_WD_Render()
    else
        UA_WD_Reposition()
}

UA_WD_RequestFollow(*) {
    if IsObject(UA_WD_State.Gui)
        SetTimer(UA_WD_Follow, -16)
}

UA_WD_Cursor() {
    wdPoint := Buffer(8, 0)
    DllCall("user32\GetCursorPos", "Ptr", wdPoint)
    return [NumGet(wdPoint, 0, "Int"), NumGet(wdPoint, 4, "Int")]
}

UA_WD_SetHoverOpacity(wdHovered, wdForce := false) {
    if !IsObject(UA_WD_State.Gui)
        return
    if !wdForce && UA_WD_State.Hovered = wdHovered
        return
    UA_WD_State.Hovered := wdHovered
    wdAlpha := wdHovered ? 255 : Round(UA_WD_Config()["opacity"] * 255 / 100)
    try WinSetTransparent(wdAlpha, "ahk_id " UA_WD_State.Gui.Hwnd)
}

UA_WD_HoverTick(*) {
    if !IsObject(UA_WD_State.Gui) {
        SetTimer(UA_WD_HoverTick, 0)
        return
    }
    wdRect := UA_FL_WindowRect(UA_WD_State.Gui.Hwnd), wdPoint := UA_WD_Cursor()
    wdInside := IsObject(wdRect) && wdPoint[1] >= wdRect["left"] && wdPoint[1] < wdRect["right"]
        && wdPoint[2] >= wdRect["top"] && wdPoint[2] < wdRect["bottom"]
    UA_WD_SetHoverOpacity(wdInside)
    if wdInside
        SetTimer(UA_WD_HoverTick, 100)
    else {
        SetTimer(UA_WD_HoverTick, 0)
        UA_WD_HideTip()
    }
}

UA_WD_MouseMove(wdWParam, wdLParam, wdMsg, wdHwnd) {
    if !IsObject(UA_WD_State.Gui)
        return
    if wdHwnd = UA_WD_State.Gui.Hwnd || UA_WD_State.Hits.Has(wdHwnd) {
        UA_WD_SetHoverOpacity(true)
        SetTimer(UA_WD_HoverTick, 100)
    }
    wdDrag := UA_WD_State.Drag
    if IsObject(wdDrag) {
        UA_WD_UpdateDrag()
        return 0
    }
    wdSeq := UA_WD_State.Hits.Get(wdHwnd, 0)
    if wdSeq <= 0 || !UA_WD_Config()["titles"]
        return
    if UA_WD_State.Hover = wdSeq
        return
    wdPin := UA_WD_Find(wdSeq)
    if !IsObject(wdPin) || !UA_WD_Valid(wdPin)
        return
    try wdPin["title"] := WinGetTitle("ahk_id " wdPin["hwnd"])
    UA_WD_Notice(wdPin["exe"] Chr(10) wdPin["title"])
    UA_WD_State.Hover := wdSeq
}

UA_WD_MouseDown(wdWParam, wdLParam, wdMsg, wdHwnd) {
    if UA_WD_State.Busy || !IsObject(UA_WD_State.Gui) || !UA_WD_State.Hits.Has(wdHwnd)
        return
    UA_WD_HideTip()
    wdPoint := UA_WD_Cursor()
    UA_WD_State.Drag := Map("seq", UA_WD_State.Hits[wdHwnd], "mx", wdPoint[1],
        "my", wdPoint[2], "x", UA_WD_State.LastX, "y", UA_WD_State.LastY, "moved", false)
    DllCall("user32\SetCapture", "Ptr", UA_WD_State.Gui.Hwnd, "Ptr")
    ; A non-foreground HWND cannot always retain native capture outside its
    ; bounds. The timer exists only while the user is holding the mouse.
    SetTimer(UA_WD_DragTick, 16)
    return 0
}

UA_WD_UpdateDrag() {
    wdDrag := UA_WD_State.Drag
    if !IsObject(wdDrag)
        return
    wdPoint := UA_WD_Cursor()
    wdDX := wdPoint[1] - wdDrag["mx"], wdDY := wdPoint[2] - wdDrag["my"]
    if Abs(wdDX) >= 5 || Abs(wdDY) >= 5
        wdDrag["moved"] := true
    if wdDrag["moved"] && wdDrag["seq"] = -1 {
        wdCfg := UA_WD_Config()
        wdCfg["attach"] := false
        wdCfg["positioned"] := true
        wdCfg["x"] := wdDrag["x"] + wdDX, wdCfg["y"] := wdDrag["y"] + wdDY
        UA_WD_Reposition()
    }
}

UA_WD_DragTick(*) {
    if !IsObject(UA_WD_State.Drag) {
        SetTimer(UA_WD_DragTick, 0)
        return
    }
    UA_WD_UpdateDrag()
    if !GetKeyState("LButton", "P")
        UA_WD_MouseUp(0, 0, 0, 0)
}

UA_WD_CancelDrag() {
    SetTimer(UA_WD_DragTick, 0)
    if !IsObject(UA_WD_State.Drag)
        return
    UA_WD_State.Drag := 0
    if IsObject(UA_WD_State.Gui) && DllCall("user32\GetCapture", "Ptr") = UA_WD_State.Gui.Hwnd
        DllCall("user32\ReleaseCapture")
}

UA_WD_CaptureLost(wdWParam, wdLParam, wdMsg, wdHwnd) {
    ; Non-activating windows can lose capture while dragging. Keep the
    ; drag timer as the fallback until physical button release.
    if IsObject(UA_WD_State.Gui) && wdHwnd = UA_WD_State.Gui.Hwnd
        && IsObject(UA_WD_State.Drag) && !GetKeyState("LButton", "P")
        UA_WD_MouseUp(0, 0, 0, 0)
}

UA_WD_MouseUp(wdWParam, wdLParam, wdMsg, wdHwnd) {
    if !IsObject(UA_WD_State.Drag)
        return
    UA_WD_UpdateDrag()
    wdDrag := UA_WD_State.Drag
    UA_WD_CancelDrag()
    wdSeq := wdDrag["seq"]
    if wdSeq = -1 {
        if wdDrag["moved"] {
            wdCfg := UA_WD_Config()
            wdCfg["x"] := UA_WD_State.LastX, wdCfg["y"] := UA_WD_State.LastY
            UA_WD_Save()
            UA_WD_RequestFollow()
        }
    } else if wdDrag["moved"] {
        wdPoint := UA_WD_Cursor()
        for wdControl, wdTarget in UA_WD_State.Hits {
            if wdTarget <= 0 || wdTarget = wdSeq
                continue
            wdRect := UA_FL_WindowRect(wdControl)
            if IsObject(wdRect) && wdPoint[1] >= wdRect["left"] && wdPoint[1] < wdRect["right"]
                && wdPoint[2] >= wdRect["top"] && wdPoint[2] < wdRect["bottom"] {
                UA_WD_Reorder(wdSeq, wdTarget)
                break
            }
        }
    } else
        UA_WD_Activate(wdSeq)
    if UA_WD_State.Pending {
        UA_WD_State.Pending := false
        SetTimer(UA_WD_Sync, -10)
    }
    return 0
}

UA_WD_Reorder(wdSeq, wdTarget) {
    wdFrom := 0, wdTo := 0
    for wdIndex, wdPin in UA_WD_State.Pins {
        if wdPin["seq"] = wdSeq
            wdFrom := wdIndex
        if wdPin["seq"] = wdTarget
            wdTo := wdIndex
    }
    if wdFrom && wdTo && wdFrom != wdTo {
        wdPin := UA_WD_State.Pins.RemoveAt(wdFrom)
        UA_WD_State.Pins.InsertAt(wdTo, wdPin)
        UA_WD_Render()
    }
}

UA_WD_MiddleUp(wdWParam, wdLParam, wdMsg, wdHwnd) {
    wdSeq := UA_WD_State.Hits.Get(wdHwnd, 0)
    if wdSeq > 0 {
        UA_WD_Remove(wdSeq)
        return 0
    }
}

UA_WD_ContextMenu(wdGui, wdControl, *) {
    if UA_WD_State.MenuOpen
        return
    UA_WD_HideTip()
    wdSeq := IsObject(wdControl) ? UA_WD_State.Hits.Get(wdControl.Hwnd, 0) : 0
    UA_WD_State.MenuOpen := true
    SetTimer(UA_WD_ShowContextMenu.Bind(wdSeq), -1)
}

UA_WD_ShowContextMenu(wdSeq) {
    wdAction := 0
    try {
        if !UA_ModuleEnabled("Window Dock")
            return
        wdLabels := [], wdActions := []
        if wdSeq > 0 {
            wdLabels.Push("Activate window", "Unpin window", "")
            wdActions.Push(UA_WD_Activate.Bind(wdSeq), UA_WD_Remove.Bind(wdSeq), 0)
        }
        wdLabels.Push("Select a window to pin...", "Unpin all windows", "Window Dock settings...")
        wdActions.Push(UA_WD_Choose, UA_WD_Clear, UA_WD_Settings)
        wdChoice := UA_Popup_Choose(wdLabels)
        if wdChoice > 0 && wdChoice <= wdActions.Length
            wdAction := wdActions[wdChoice]
    } catch as wdErr {
        UA_Diag_Record("Window Dock", "Open context menu", wdErr)
        UA_WD_Notice("Could not open Window Dock menu.")
    } finally {
        UA_WD_State.MenuOpen := false
    }
    if IsObject(wdAction)
        wdAction.Call()
}

UA_WD_Choose(*) {
    if !UA_ModuleEnabled("Window Dock")
        return
    wdLabels := [], wdCandidates := []
    for wdHwnd in WinGetList() {
        wdPin := UA_WD_Candidate(wdHwnd)
        if !IsObject(wdPin)
            continue
        wdLabel := (wdLabels.Length + 1) ". " SubStr(StrReplace(wdPin["title"], "&", "&&"), 1, 85)
        if UA_WD_Index(wdHwnd)
            wdLabel .= " (pinned)"
        wdLabels.Push(wdLabel), wdCandidates.Push(wdPin)
        if wdLabels.Length >= 60
            break
    }
    if !wdLabels.Length
        return UA_WD_Notice("No eligible running windows.")
    try {
        wdChoice := UA_Popup_Choose(wdLabels)
        if wdChoice > 0 && wdChoice <= wdCandidates.Length {
            wdPin := wdCandidates[wdChoice]
            UA_WD_Toggle(wdPin["hwnd"], wdPin["pid"])
        }
    } catch as wdErr {
        UA_Diag_Record("Window Dock", "Choose window", wdErr)
        UA_WD_Notice("Could not open the window picker.")
    }
}

UA_WD_Settings(*) {
    if IsObject(UA_WD_State.Settings) {
        try UA_WD_State.Settings.Show()
        return
    }
    wdCfg := UA_WD_Config()
    wdGui := Gui("+AlwaysOnTop", "Window Dock settings")
    Theme.ApplyWindow(wdGui)
    UA_WD_State.Settings := wdGui
    wdAttach := wdGui.AddCheckbox("w300 " (wdCfg["attach"] ? "Checked" : ""), "Attach below Floater when available")
    wdVertical := wdGui.AddCheckbox("w300 " (wdCfg["vertical"] ? "Checked" : ""), "Vertical layout")
    wdGui.AddText("w300", "Icon size (px)")
    wdSize := wdGui.AddDropDownList("w300 Choose" (wdCfg["size"] = 24 ? 1 : wdCfg["size"] = 32 ? 2 : 3), ["24", "32", "40"])
    wdGui.AddText("w300", "Opacity (%)")
    wdOpacity := wdGui.AddSlider("w300 Range30-100 ToolTip", wdCfg["opacity"])
    wdTitles := wdGui.AddCheckbox("w300 " (wdCfg["titles"] ? "Checked" : ""), "Show window title on hover")
    wdIndicator := wdGui.AddCheckbox("w300 " (wdCfg["indicator"] ? "Checked" : ""), "Highlight active window")
    wdGui.AddText("w300", "Always on top. Drag the grip to detach and move; drag icons to reorder. Pins are session-only.")
    wdSave := wdGui.AddButton("w145 Default", "Save")
    wdSave.OnEvent("Click", (*) => UA_WD_ApplySettings(wdAttach, wdVertical, wdSize, wdOpacity, wdTitles, wdIndicator))
    wdGui.AddButton("x+8 w145", "Cancel").OnEvent("Click", UA_WD_CloseSettings)
    wdGui.OnEvent("Close", UA_WD_CloseSettings)
    wdGui.OnEvent("Escape", UA_WD_CloseSettings)
    Theme.ApplyControls(wdGui)
    Theme.SetControlTheme(wdOpacity.Hwnd)
    wdGui.Show()
}

UA_WD_ApplySettings(wdAttach, wdVertical, wdSize, wdOpacity, wdTitles, wdIndicator) {
    wdCfg := UA_WD_Config()
    wdCfg["attach"] := wdAttach.Value, wdCfg["vertical"] := wdVertical.Value
    wdCfg["size"] := Integer(wdSize.Text), wdCfg["opacity"] := wdOpacity.Value
    wdCfg["titles"] := wdTitles.Value, wdCfg["indicator"] := wdIndicator.Value
    UA_WD_Save()
    UA_WD_CloseSettings()
    UA_WD_Render()
}

UA_WD_CloseSettings(*) {
    if IsObject(UA_WD_State.Settings) {
        wdGui := UA_WD_State.Settings
        UA_WD_State.Settings := 0
        wdGui.Destroy()
    }
}
