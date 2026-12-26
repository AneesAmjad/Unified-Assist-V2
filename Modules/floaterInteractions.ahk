; Floater gestures and module status. All mouse hooks are scoped to the duck.
; Executable gesture bindings delegate to the existing UA_Item_Invoke engine.
global UA_Floater_GestureEditor := 0

UA_Floater_GestureKeys() {
    return ["left_click", "left_double", "right_click", "right_double",
        "middle_click", "left_while_right", "right_while_left",
        "wheel_up", "wheel_down", "left_wheel_up", "left_wheel_down",
        "right_wheel_up", "right_wheel_down"]
}

UA_Floater_GestureLabels() {
    return Map("left_click", "Left click", "left_double", "Left double-click",
        "right_click", "Right click", "right_double", "Right double-click",
        "middle_click", "Middle click", "left_while_right", "Right held + left click",
        "right_while_left", "Left held + right click", "wheel_up", "Wheel up",
        "wheel_down", "Wheel down", "left_wheel_up", "Left held + wheel up",
        "left_wheel_down", "Left held + wheel down",
        "right_wheel_up", "Right held + wheel up",
        "right_wheel_down", "Right held + wheel down")
}

UA_Floater_DefaultGestures() {
    return Map("left_click", "panel", "left_double", "none",
        "right_click", "menu", "right_double", "none",
        "middle_click", "none", "left_while_right", "none",
        "right_while_left", "none", "wheel_up", "none", "wheel_down", "none",
        "left_wheel_up", "none", "left_wheel_down", "none",
        "right_wheel_up", "none", "right_wheel_down", "none")
}

UA_Floater_ValidateBindings(cfg) {
    gestures := cfg.Get("gestures", UA_Floater_DefaultGestures())
    if !(gestures is Map) || gestures.Count != UA_Floater_GestureKeys().Length
        throw ValueError("Floater has invalid mouse bindings.")
    for key in UA_Floater_GestureKeys() {
        if !gestures.Has(key)
            throw ValueError("Floater binding is missing: " key)
        binding := gestures[key]
        if binding is String {
            if !InStr("|none|panel|menu|", "|" binding "|")
                throw ValueError("Unsupported Floater binding: " binding)
        } else if binding is Map && binding.Get("type", "") = "surface" {
            ; A gesture may open or toggle any user-created surface.
            surfaceId := binding.Get("surface", "")
            found := false
            for surface in cfg.Get("surfaces", [])
                if surface is Map && surface.Get("id", "") = surfaceId
                    found := true
            if !found
                throw ValueError("Gesture references a missing surface: " surfaceId)
        } else {
            if !(binding is Map)
                throw ValueError("Invalid Floater action binding: " key)
            UA_Items_Validate([binding])
            if !InStr("|ua_action|app_launch|app_switch|app_open|shortcut|send|run|command|",
                "|" binding["type"] "|")
                throw ValueError("Gesture must execute a supported action.")
        }
    }
}

UA_Floater_GestureLabel(binding) {
    if binding is String
        return binding = "panel" ? "Toggle panel" : binding = "menu" ? "Floater menu" : "Unassigned"
    if binding is Map && binding.Get("type", "") = "surface"
        return "Surface: " binding.Get("label", binding.Get("surface", "?"))
    return binding.Get("label", UA_QI_Describe(binding))
}

UA_Floater_GestureBinding(key) {
    global UA_Floater_Config
    return UA_Floater_Config.Get("gestures", UA_Floater_DefaultGestures()).Get(key, "none")
}

UA_Floater_HasBinding(key) {
    binding := UA_Floater_GestureBinding(key)
    return binding is Map || binding != "none"
}

UA_Floater_InvokeGesture(key) {
    global UA_Floater_SourceContext
    if !UA_ModuleEnabled("Floater")
        return false
    binding := UA_Floater_GestureBinding(key)
    if binding is String {
        switch binding {
            case "panel": UA_Floater_Toggle()
            case "menu": UA_Floater_ContextMenu()
            default: return false
        }
        return true
    }
    if binding is Map && binding.Get("type", "") = "surface"
        return UA_FS_Toggle(binding["surface"])
    context := IsObject(UA_Floater_SourceContext)
        ? UA_Item_Clone(UA_Floater_SourceContext) : UA_Floater_Context()
    UA_Floater_Render(false)
    return UA_Item_Invoke(UA_Item_Clone(binding), context, "Floater gesture")
}

; When a double-click is configured, defer the single-click so it cannot fire
; first. If double-click is unassigned, the single-click remains immediate.
UA_Floater_RecognizeClick(button) {
    global UA_Floater_PendingClicks
    dbl := button "_double"
    if !UA_Floater_HasBinding(dbl) {
        UA_Floater_InvokeGesture(button "_click")
        return
    }
    delay := DllCall("GetDoubleClickTime", "UInt")
    now := A_TickCount
    if UA_Floater_PendingClicks.Has(button)
        && now - UA_Floater_PendingClicks[button] <= delay {
        UA_Floater_PendingClicks.Delete(button)
        UA_Floater_InvokeGesture(dbl)
        return
    }
    UA_Floater_PendingClicks[button] := now
    SetTimer(UA_Floater_FlushClicks, -delay)
}

UA_Floater_FlushClicks() {
    global UA_Floater_PendingClicks
    if !UA_ModuleEnabled("Floater") {
        UA_Floater_PendingClicks := Map()
        return
    }
    delay := DllCall("GetDoubleClickTime", "UInt")
    expired := [], remaining := delay
    for button, started in UA_Floater_PendingClicks {
        elapsed := A_TickCount - started
        if elapsed >= delay
            expired.Push(button)
        else
            remaining := Min(remaining, delay - elapsed)
    }
    for button in expired {
        UA_Floater_PendingClicks.Delete(button)
        UA_Floater_InvokeGesture(button "_click")
    }
    if UA_Floater_PendingClicks.Count
        SetTimer(UA_Floater_FlushClicks, -Max(1, remaining))
}

UA_Floater_RightDown(wParam, lParam, msg, hwnd) {
    global UA_Floater_SuppressedClicks, UA_Floater_Drag, UA_Floater_Gui
    global UA_Floater_SourceContext
    if !UA_ModuleEnabled("Floater") || !UA_Floater_IsDuckWindow(hwnd)
        return
    UA_Floater_SourceContext := UA_Floater_Context()
    if GetKeyState("LButton", "P") {
        UA_Floater_SuppressedClicks["left"] := true
        UA_Floater_SuppressedClicks["right"] := true
        if IsObject(UA_Floater_Drag) {
            UA_Floater_Drag := 0
            DllCall("ReleaseCapture")
        }
        UA_Floater_InvokeGesture("right_while_left")
    }
    return 0
}

UA_Floater_RightUp(wParam, lParam, msg, hwnd) {
    global UA_Floater_SuppressedClicks
    if !UA_ModuleEnabled("Floater") || !UA_Floater_IsDuckWindow(hwnd)
        return
    if UA_Floater_SuppressedClicks.Get("right", false) {
        UA_Floater_SuppressedClicks.Delete("right")
        return 0
    }
    UA_Floater_RecognizeClick("right")
    return 0
}

UA_Floater_MiddleDown(wParam, lParam, msg, hwnd) {
    if !UA_ModuleEnabled("Floater")
        return
    ; Middle-click on a bubble pins that bubble, never the duck gesture.
    if UA_FB_IsBubbleWindow(hwnd)
        return UA_FB_MouseDown(wParam, lParam, msg, hwnd)
    if UA_Floater_IsDuckWindow(hwnd)
        return 0
}

UA_Floater_MiddleUp(wParam, lParam, msg, hwnd) {
    global UA_Floater_SourceContext
    if !UA_ModuleEnabled("Floater") || !UA_Floater_IsDuckWindow(hwnd)
        return
    UA_Floater_SourceContext := UA_Floater_Context()
    UA_Floater_InvokeGesture("middle_click")
    return 0
}

UA_Floater_IsMouseOverDuck() {
    MouseGetPos(, , &underMouse)
    return UA_Floater_IsDuckWindow(underMouse)
}

UA_Floater_WheelKey(direction) {
    if GetKeyState("RButton", "P")
        return "right_wheel_" direction
    if GetKeyState("LButton", "P")
        return "left_wheel_" direction
    return "wheel_" direction
}

UA_Floater_HasWheelBinding(direction) {
    return UA_Floater_IsMouseOverDuck()
        && UA_Floater_HasBinding(UA_Floater_WheelKey(direction))
}

UA_Floater_Wheel(direction) {
    global UA_Floater_SuppressedClicks, UA_Floater_SourceContext
    if !UA_ModuleEnabled("Floater") || !UA_Floater_IsMouseOverDuck()
        return
    key := UA_Floater_WheelKey(direction)
    if !UA_Floater_HasBinding(key)
        return
    if GetKeyState("LButton", "P")
        UA_Floater_SuppressedClicks["left"] := true
    if GetKeyState("RButton", "P")
        UA_Floater_SuppressedClicks["right"] := true
    UA_Floater_SourceContext := UA_Floater_Context()
    UA_Floater_InvokeGesture(key)
}

; Wheel hook is conditional: other windows never have their scroll consumed.
#HotIf UA_ModuleEnabled("Floater") && UA_Floater_HasWheelBinding("up")
*WheelUp::UA_Floater_Wheel("up")
#HotIf UA_ModuleEnabled("Floater") && UA_Floater_HasWheelBinding("down")
*WheelDown::UA_Floater_Wheel("down")
#HotIf

; Read-only activity state API; producers decide when to publish and clear.
UA_Floater_PublishStatus(source, state, message := "", progress := -1) {
    global UA_Floater_StatusProviders, UA_Floater_StatusOrder, UA_Floater_Expanded
    if Trim(source) = "" || !InStr("|running|needs_input|ready|complete|blocked|",
        "|" state "|")
        throw ValueError("Invalid Floater status.")
    if !IsNumber(progress) || (progress != -1 && (progress < 0 || progress > 100))
        throw ValueError("Progress must be -1 (unknown) or between 0 and 100.")
    if !UA_Floater_StatusProviders.Has(source)
        UA_Floater_StatusOrder.Push(source)
    UA_Floater_StatusProviders[source] := Map(
        "state", state, "message", SubStr(String(message), 1, 120), "progress", progress)
    ; Blocked/needs-input/completion statuses also surface as bubbles;
    ; routine "running" chatter stays in the panel status line.
    try UA_FP_StatusBubble(source, state, String(message), progress)
    if state = "complete"
        UA_FA_React("success")
    else if state = "needs_input" || state = "blocked"
        UA_FA_React("attention")
    if UA_Floater_Expanded
        UA_Floater_RefreshInsights()
}

UA_Floater_ClearStatus(source) {
    global UA_Floater_StatusProviders, UA_Floater_StatusOrder, UA_Floater_Expanded
    if UA_Floater_StatusProviders.Has(source)
        UA_Floater_StatusProviders.Delete(source)
    for i, name in UA_Floater_StatusOrder
        if name = source {
            UA_Floater_StatusOrder.RemoveAt(i)
            break
        }
    if UA_Floater_Expanded
        UA_Floater_RefreshInsights()
}

UA_Floater_CurrentStatus() {
    global UA_Floater_StatusProviders, UA_Floater_StatusOrder
    for state in ["blocked", "needs_input", "running", "complete", "ready"] {
        for source in UA_Floater_StatusOrder {
            item := UA_Floater_StatusProviders[source]
            if item["state"] = state {
                entry := item.Clone()
                entry["source"] := source
                return entry
            }
        }
    }
    return Map("source", "", "state", "idle", "message", "Ready", "progress", -1)
}

UA_Floater_ShowGesturesEditor(*) {
    global UA_Floater_Config, UA_Floater_GestureEditor
    if IsObject(UA_Floater_GestureEditor) {
        UA_Floater_GestureEditor["gui"].Show()
        return
    }
    draft := UA_Item_Clone(UA_Floater_Config["gestures"])
    baseline := UA_Floater_SettingsSnapshot(["gestures"])
    keys := UA_Floater_GestureKeys(), labels := UA_Floater_GestureLabels()
    g := Gui(UA_Floater_SettingsDialogOptions(), "Floater mouse gestures")
    Theme.ApplyWindow(g)
    g.SetFont("s9", "Segoe UI")
    g.MarginX := 12, g.MarginY := 12
    g.AddText("w680", "Set an action for each mouse gesture. Unassigned gestures are ignored.")
    list := g.AddListView("w680 h320", ["Gesture", "Assigned behavior"])
    list.ModifyCol(1, 250), list.ModifyCol(2, 400)
    g.AddButton("w145", "Configure action...").OnEvent("Click", (*) => ConfigureAction())
    g.AddButton("x+8 w112", "Open surface...").OnEvent("Click", (*) => ConfigureSurface())
    g.AddButton("x+8 w112", "Toggle panel").OnEvent("Click", (*) => Assign("panel"))
    g.AddButton("x+8 w112", "Floater menu").OnEvent("Click", (*) => Assign("menu"))
    g.AddButton("x+8 w112", "Unassign").OnEvent("Click", (*) => Assign("none"))
    status := g.AddText("xm y+12 w680 h34 c" Theme.Get("TextSecondary"),
        "Double-click bindings delay their corresponding single-click by the Windows double-click interval.")
    g.AddButton("xm y+6 w105 Default", "Save").OnEvent("Click", (*) => Save())
    g.AddButton("x+8 w100", "Cancel").OnEvent("Click", (*) => Close())
    g.OnEvent("Close", (*) => Close())
    list.OnEvent("DoubleClick", (*) => ConfigureAction())
    UA_Floater_GestureEditor := Map("gui", g)
    Refresh()
    g.Show("w710")
    Theme.ApplyControls(g)

    Refresh() {
        list.Delete()
        for key in keys
            list.Add("", labels[key], UA_Floater_GestureLabel(draft[key]))
    }
    Assign(value) {
        row := list.GetNext()
        if row {
            draft[keys[row]] := value
            Refresh()
            list.Modify(row, "Select Focus Vis")
        }
    }
    ConfigureAction() {
        row := list.GetNext()
        if !row
            return
        key := keys[row]
        seed := draft[key] is Map && draft[key].Get("type", "") != "surface" ? draft[key]
            : Map("type", "ua_action", "label", "Show Shelf", "action", "shelf_show")
        UA_QI_Edit(seed, (item) => ApplyAction(key, item), g.Hwnd)
    }
    ConfigureSurface() {
        row := list.GetNext()
        if !row
            return
        key := keys[row]
        names := [], ids := []
        for surface in UA_FS_List() {
            names.Push(surface["name"])
            ids.Push(surface["id"])
        }
        if !names.Length {
            status.Text := "No surfaces configured yet. Create one under Floater settings > Surfaces..."
            return
        }
        g2 := Gui("+Owner" g.Hwnd . " +ToolWindow", "Open surface")
        Theme.ApplyWindow(g2)
        g2.SetFont("s9", "Segoe UI")
        g2.MarginX := 12, g2.MarginY := 12
        g2.AddText("w280", "Surface to open with this gesture:")
        ddl := g2.AddDropDownList("w280", names)
        previous := draft[key]
        if previous is Map && previous.Get("type", "") = "surface"
            for i, id in ids
                if id = previous.Get("surface", "")
                    ddl.Choose(i)
        g2.AddButton("xm y+10 w90 Default", "Assign").OnEvent("Click", (*) => Assign2())
        g2.AddButton("x+8 w80", "Cancel").OnEvent("Click", (*) => g2.Destroy())
        g2.OnEvent("Close", (*) => g2.Destroy())
        g2.Show()
        Theme.ApplyControls(g2)
        Assign2() {
            if ddl.Value >= 1 && ddl.Value <= ids.Length {
                draft[key] := Map("type", "surface", "surface", ids[ddl.Value],
                    "label", names[ddl.Value])
                Refresh()
            }
            g2.Destroy()
        }
    }
    ApplyAction(key, item) {
        draft[key] := item
        Refresh()
    }
    Save() {
        global UA_Floater_Config
        try {
            UA_Floater_RequireUnchanged(["gestures"], baseline)
            candidate := UA_Item_Clone(UA_Floater_Config)
            candidate["gestures"] := UA_Item_Clone(draft)
            UA_Floater_Validate(candidate)
            UA_Config_Write(UA_Floater_ConfigFile, candidate)
            UA_Floater_Config := candidate
            Close()
        } catch as err
            status.Text := err.Message
    }
    Close() {
        global UA_Floater_GestureEditor
        g.Destroy()
        UA_Floater_GestureEditor := 0
    }
}
