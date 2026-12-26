; Icon-only duck hover actions. Action definitions and invocation are owned by
; the existing Surface Manager and shared action engine.
; Horizontal: small captionless strip. Radial: individually transparent
; icon windows positioned around the duck, with no background panel.
global UA_HD_Gui := 0
global UA_HD_IconGuis := []
global UA_HD_IconHwnds := []
global UA_HD_Rows := []
global UA_HD_Controls := []
global UA_HD_Context := 0
global UA_HD_SelectedSurface := ""
global UA_HD_ActiveLayout := ""
global UA_HD_Size := Map()
global UA_HD_ActiveIndex := 0

UA_HD_IconKey(item) {
    if item.Has("icon") {
        chosen := StrLower(item["icon"])
        if InStr("|layer|capture|paste|command|inbox|generic|folder|file|",
            "|" chosen "|")
            return chosen
    }
    action := item.Get("action", "")
    switch action {
        case "shelf_show", "open_shelf", "shelf_bubble", "shelf_add": return "layer"
        case "quick_capture", "open_inbox": return "capture"
        case "queue_paste", "queue_copy", "queue_cut", "queue_clear": return "paste"
        case "action_palette", "quick_access_popup", "pie_launcher": return "command"
        case "open_explorer": return "folder"
    }
    return action = "open_inbox" ? "inbox" : "generic"
}

UA_HD_Geometry(count, layout, iconSize := 36) {
    icons := [], edge := iconSize + 8
    if layout = "radial" {
        radius := Max(65, iconSize + 44)
        return Map("w", radius * 2 + iconSize,
            "h", radius * 2 + iconSize, "icons", icons)
    }
    Loop count
        icons.Push(Map("x", 7 + (A_Index - 1) * edge, "y", 6))
    return Map("w", 14 + count * edge, "h", iconSize + 12,
        "icons", icons)
}

UA_HD_IconRect(x, y, iconSize) {
    return Map("left", x, "top", y,
        "right", x + iconSize, "bottom", y + iconSize)
}

UA_HD_RadialPositions(duck, work, count, iconSize) {
    if count < 1 || count > 8
        return 0
    cx := (duck["left"] + duck["right"]) / 2
    cy := (duck["top"] + duck["bottom"]) / 2
    halfW := (duck["right"] - duck["left"]) / 2
    halfH := (duck["bottom"] - duck["top"]) / 2
    minRadius := Sqrt(halfW * halfW + halfH * halfH)
        + iconSize / 2 + 12
    margin := 5, best := 0, bestScore := -1
    ; First try a full circular "pie" with the duck in its center.
    ; Near an edge, fan the same icons into a safe inward arc.
    ; Narrower quarter-ring fans remain usable near corners even with
    ; eight large icons; compensate with a wider radius for separation.
    for spread in [6.2831853072, 2.8, 2.3, 1.7, 1.35, 1.1, 0.9] {
        step := count = 1 ? 0 : (spread >= 6 ? spread / count : spread / (count - 1))
        ; Axis-aligned icon squares need greater separation than circular
        ; centers around diagonal arcs (avoid overlapping hit targets).
        requiredRadius := count > 1
            ? (iconSize + 9) / (1.4142135624 * Sin(Min(step, 3.14159) / 2)) : 0
        radius := Max(minRadius, requiredRadius)
        for heading in [-1.5707963268, 3.1415926536, 0, 1.5707963268,
            -2.3561944902, -0.7853981634, 0.7853981634, 2.3561944902] {
            positions := [], clearance := 1000000, valid := true
            Loop count {
                angle := heading + (spread >= 6
                    ? (A_Index - 1) * step
                    : (A_Index - (count + 1) / 2) * step)
                x := Round(cx + radius * Cos(angle) - iconSize / 2)
                y := Round(cy + radius * Sin(angle) - iconSize / 2)
                rect := UA_HD_IconRect(x, y, iconSize)
                if x < work["left"] + margin || y < work["top"] + margin
                    || x + iconSize > work["right"] - margin
                    || y + iconSize > work["bottom"] - margin
                    || UA_FL_RectOverlap(rect, duck) {
                    valid := false
                    break
                }
                for existing in positions
                    if UA_FL_RectOverlap(rect, existing["rect"]) {
                        valid := false
                        break
                    }
                if !valid
                    break
                clearance := Min(clearance, x - work["left"],
                    y - work["top"], work["right"] - x - iconSize,
                    work["bottom"] - y - iconSize)
                positions.Push(Map("x", x, "y", y, "rect", rect))
            }
            if valid {
                ; Prefer a full circle when available; otherwise a fan
                ; with breathing room from the monitor edge.
                score := (spread >= 6 ? 100000 : 0) + clearance
                if score > bestScore {
                    bestScore := score
                    best := positions
                }
            }
        }
        if IsObject(best)
            return best
    }
    return 0
}

UA_HD_IsOpen() => UA_DockState.Actions.Length > 0

UA_HD_IsWindow(hwnd) => UA_Dock_IsWindow(hwnd)

UA_HD_Eligible(surface) {
    if surface.Get("capture", false)
        return false
    for item in surface.Get("items", [])
        if item.Get("type", "") = "provider"
            return false
    return true
}

UA_HD_Show(surface, surfaceId, wantedLayout) {
    global UA_HD_Rows, UA_HD_Context, UA_HD_SelectedSurface
    context := UA_Floater_Context()
    rows := []
    for row in UA_FS_CollectRows(Map("surface", surface, "context", context))
        if row["kind"] = "action"
            rows.Push(row)
    if !rows.Length
        return false
    UA_HD_Rows := rows, UA_HD_Context := context, UA_HD_SelectedSurface := surfaceId
    UA_DockState.Actions := rows
    UA_DockState.Context := context
    UA_Dock_Refresh(true)
    UA_FB_Reflow(true)
    return UA_DockState.Windows.Length > 0
}

UA_HD_Execute(item, context) {
    UA_FH_Cancel()
    try UA_Item_Invoke(item, context, "Floater hover actions")
    catch as err
        UA_Diag_Record("Floater hover", "Invoke quick action", err)
}

UA_HD_OnMove(hwnd) => UA_Dock_OnMove(hwnd)

UA_HD_OnLeave(hwnd) => UA_Dock_OnLeave(hwnd)

UA_HD_Reposition() => UA_Dock_Reposition()

UA_HD_Hide() {
    global UA_HD_Rows, UA_HD_Context, UA_HD_SelectedSurface
    UA_DockState.Actions := []
    UA_HD_Rows := [], UA_HD_Context := 0, UA_HD_SelectedSurface := ""
    ToolTip()
    UA_Dock_Refresh()
}
