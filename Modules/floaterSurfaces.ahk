;=======================================================================
; FLOATER SURFACE MANAGER
; A surface is a user-configurable popup containing existing Unified
; Assist actions, provider collections, an inline quick-capture box, or
; a mix. Surfaces reuse the shared item dispatcher (UA_Item_Invoke) and
; the shared provider engine; they introduce no second action engine.
;
; CRUD helpers (UA_FS_Array*) are pure list operations so the editor can
; work on a draft and tests can run without a GUI or persistence.
;=======================================================================
global UA_FS_Open := Map()   ; surface id -> session Map
global UA_FS_Editor := 0

UA_FS_DefaultSurfaces() {
    return [Map("id", "hover-actions", "name", "Quick actions", "capture", false,
        "maxRows", 5, "items", [
            Map("type", "ua_action", "label", "Shelf", "action", "shelf_bubble"),
            Map("type", "ua_action", "label", "Quick Capture", "action", "quick_capture"),
            Map("type", "ua_action", "label", "Paste Queue", "action", "queue_paste"),
            Map("type", "ua_action", "label", "Actions", "action", "action_palette"),
            Map("type", "ua_action", "label", "Inbox", "action", "open_inbox")
        ]),
        Map("id", "power-menu", "name", "Power menu", "capture", false,
        "items", [
            Map("type", "ua_action", "label", "Shelf", "action", "shelf_bubble"),
            Map("type", "ua_action", "label", "Show Desktop", "action", "show_desktop"),
            Map("type", "ua_action", "label", "Task View", "action", "task_view"),
            Map("type", "ua_action", "label", "Terminal Here", "action", "terminal_here"),
            Map("type", "ua_action", "label", "Input Lock", "action", "input_lock")
        ])]
}

;--- Configuration -----------------------------------------------------

UA_FS_List() {
    global UA_Floater_Config
    surfaces := UA_Floater_Config.Get("surfaces", 0)
    return surfaces is Array ? surfaces : []
}

UA_FS_Find(list, id) {
    for surface in list
        if surface is Map && surface.Get("id", "") = id
            return surface
    return 0
}

UA_FS_ValidateSurfaces(surfaces) {
    if !(surfaces is Array)
        throw ValueError("Floater surfaces must be an array.")
    ids := Map()
    for surface in surfaces {
        if !(surface is Map)
            throw ValueError("Each Floater surface must be an object.")
        id := surface.Get("id", ""), name := surface.Get("name", "")
        if Trim(id) = ""
            throw ValueError("Every surface needs an id.")
        if ids.Has(id)
            throw ValueError("Duplicate surface id: " id)
        ids[id] := true
        if Trim(name) = ""
            throw ValueError("Surface " id " needs a name.")
        items := surface.Get("items", [])
        if !(items is Array)
            throw ValueError("Surface " id " items must be an array.")
        UA_Items_Validate(items)
        for key in ["width", "maxRows"]
            if surface.Has(key) && (!IsInteger(surface[key]) || surface[key] < 3 || surface[key] > 40)
                throw ValueError("Surface " id " " key " is out of range.")
    }
}

UA_FS_UniqueId(list, name) {
    base := Trim(RegExReplace(name, "[^A-Za-z0-9_-]+", "-"), "-")
    if base = ""
        base := "surface"
    id := base, n := 2
    while UA_FS_Find(list, id) {
        id := base "-" n
        n++
    }
    return id
}

;--- CRUD (pure list operations; caller persists) ----------------------

UA_FS_ArrayCreate(list, name) {
    surface := Map("id", UA_FS_UniqueId(list, name), "name", name,
        "capture", false, "items", [])
    list.Push(surface)
    return surface
}

UA_FS_ArrayDuplicate(list, id) {
    source := UA_FS_Find(list, id)
    if !source
        return 0
    copy := UA_Item_Clone(source)
    copy["id"] := UA_FS_UniqueId(list, source["id"])
    copy["name"] := source["name"] " (copy)"
    list.Push(copy)
    return copy
}

UA_FS_ArrayDelete(list, id) {
    for index, surface in list
        if surface is Map && surface.Get("id", "") = id {
            list.RemoveAt(index)
            return true
        }
    return false
}

UA_FS_ArrayMove(list, id, step) {
    for index, surface in list
        if surface is Map && surface.Get("id", "") = id {
            dest := index + step
            if dest < 1 || dest > list.Length
                return false
            list.InsertAt(dest, list.RemoveAt(index))
            return true
        }
    return false
}

UA_FS_ArrayRename(list, id, name) {
    surface := UA_FS_Find(list, id)
    if !surface
        return false
    surface["name"] := name
    return true
}

; Deleting a surface must also clear gestures that opened it so the
; configuration stays valid without a second pass.
UA_FS_ClearBindings(id) {
    global UA_Floater_Config
    gestures := UA_Floater_Config.Get("gestures", 0)
    if !(gestures is Map)
        return
    for key, binding in gestures
        if binding is Map && binding.Get("type", "") = "surface" && binding.Get("surface", "") = id
            gestures[key] := "none"
}

; Purify deletion: update only a cloned candidate, never the live config.
; Missing surfaces are replaced with the existing "none" gesture behavior.
UA_FS_ReconcileGestureBindings(candidate) {
    surfaces := candidate.Get("surfaces", [])
    for gestureKey, binding in candidate["gestures"] {
        if binding is Map && binding.Get("type", "") = "surface"
            && !IsObject(UA_FS_Find(surfaces, binding.Get("surface", "")))
            candidate["gestures"][gestureKey] := "none"
    }
    return candidate
}

;--- Runtime window management -----------------------------------------

UA_FS_IsSurfaceWindow(hwnd) {
    if !hwnd
        return false
    for id, session in UA_FS_Open
        if IsObject(session["gui"]) && DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") = session["gui"].Hwnd
            return true
    return false
}

UA_FS_IsSpecificSurfaceWindow(hwnd, id) {
    global UA_FS_Open
    if !hwnd || !UA_FS_Open.Has(id) || !UA_FS_Open[id]["visible"]
        return false
    return DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")
        = UA_FS_Open[id]["gui"].Hwnd
}

UA_FS_AnyVisible() {
    if UA_HD_IsOpen()
        return true
    for id, session in UA_FS_Open
        if session["visible"]
            return true
    return false
}

UA_FS_Toggle(id) {
    global UA_FS_Open
    if !UA_ModuleEnabled("Floater")
        return false
    if UA_FS_Open.Has(id) && UA_FS_Open[id]["visible"]
        UA_FS_Hide(id)
    else
        UA_FS_Show(id)
    return true
}

UA_FS_Show(id) {
    global UA_FS_Open
    if !UA_ModuleEnabled("Floater")
        return false
    surface := UA_FS_Find(UA_FS_List(), id)
    if !surface
        return false
    session := UA_FS_Open.Has(id) ? UA_FS_Open[id] : UA_FS_Build(surface)
    UA_FS_Open[id] := session
    UA_FS_Render(session, true)
    SetTimer(UA_Floater_DismissWatch, 85)  ; shared outside-click watcher
    return true
}

UA_FS_Hide(id) {
    global UA_FS_Open
    if !UA_FS_Open.Has(id)
        return false
    session := UA_FS_Open[id]
    global UA_FH_OpenByHover
    if UA_FH_OpenByHover = id {
        UA_FH_OpenByHover := ""
        SetTimer(UA_FH_Close, 0)
    }
    session["visible"] := false
    session["drag"] := 0
    session["hover"] := 0
    if IsObject(session["gui"])
        session["gui"].Hide()
    if !UA_FS_AnyVisible() {
        global UA_Floater_Expanded
        if !UA_Floater_Expanded
            SetTimer(UA_Floater_DismissWatch, 0)
    }
    return true
}

UA_FS_CloseAll() {
    global UA_FS_Open
    Critical
    for id in UA_FS_Open.Clone()
        UA_FS_Hide(id)
}

UA_FS_InvalidateAll() {
    global UA_FS_Open
    for id, session in UA_FS_Open
        try session["gui"].Destroy()
    UA_FS_Open := Map()
    global UA_FH_OpenByHover
    UA_FH_OpenByHover := ""
    SetTimer(UA_FH_Close, 0)
}

UA_FS_RepositionAll() {
    global UA_FS_Open
    for id, session in UA_FS_Open
        if session["visible"]
            UA_FS_Render(session, false)
}

;--- Construction ------------------------------------------------------

UA_FS_RowCount(surface) => surface.Get("maxRows", 6)

UA_FS_HeightFor(surface, rows, hasFooter) {
    height := 44 + rows * 26 + 14
    if surface.Get("capture", false)
        height += 62
    if hasFooter
        height += 36
    return height
}

UA_FS_Build(surface) {
    capture := surface.Get("capture", false)
    ; Quick-capture surfaces accept keyboard input on purpose, so they
    ; may take focus; menus and collections stay non-activating.
    g := Gui("+AlwaysOnTop -Caption +ToolWindow" (capture ? "" : " +E0x08000000"), "Floater surface")
    Theme.ApplyWindow(g)
    g.BackColor := Theme.Get("SurfaceElevated")
    g.MarginX := 0, g.MarginY := 0
    g.SetFont("s9 bold c" Theme.Get("TextPrimary"), "Segoe UI")
    title := g.AddText("x14 y10 w" surface.Get("width", 300) - 28 " h22 +0x200 BackgroundTrans", "")
    g.SetFont("s9 norm c" Theme.Get("TextSecondary"), "Segoe UI")
    count := g.AddText("x14 y32 w" surface.Get("width", 300) - 28 " h18 BackgroundTrans", "")
    session := Map("surface", surface, "gui", g, "title", title, "count", count,
        "rows", [], "hoverRows", [], "visible", false, "offset", 0,
        "selected", Map(), "drag", 0, "hover", 0, "context", 0, "captureEdit", 0, "footer", [])
    if capture {
        g.SetFont("s9 norm c" Theme.Get("TextPrimary"), "Segoe UI")
        captureBox := g.AddEdit("x14 y54 w" surface.Get("width", 300) - 98 " h48 WantReturn c"
            Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
        captureBox.OnEvent("Escape", (*) => UA_FS_Hide(surface["id"]))
        captureBtn := g.AddButton("x" surface.Get("width", 300) - 78 " y56 w64 h26 Default", "Capture")
        captureBtn.OnEvent("Click", (*) => UA_FS_CaptureSubmit(surface["id"]))
        session["captureEdit"] := captureBox
    }
    g.SetFont("s10 norm c" Theme.Get("TextPrimary"), "Segoe UI")
    Loop UA_FS_RowCount(surface) {
        index := A_Index
        normal := g.AddText("x10 y0 w" surface.Get("width", 300) - 20 " h26 +0x100 +0x200 c"
            Theme.Get("TextPrimary") " Background" Theme.Get("SurfaceElevated"), "")
        highlight := g.AddText("x10 y0 w" surface.Get("width", 300) - 20 " h26 +0x100 +0x200 c"
            Theme.Get("TextPrimary") " Background" Theme.Get("Hover") " Hidden", "")
        normal.OnEvent("Click", UA_FS_RowClick.Bind(session, index))
        normal.OnEvent("DoubleClick", UA_FS_RowDouble.Bind(session, index))
        highlight.OnEvent("Click", UA_FS_RowClick.Bind(session, index))
        highlight.OnEvent("DoubleClick", UA_FS_RowDouble.Bind(session, index))
        session["rows"].Push(normal), session["hoverRows"].Push(highlight)
    }
    footer := ["Open", "Reveal", "Copy path", "Add to Shelf"]
    for i, label in footer {
        btn := g.AddButton("x0 y0 w0 h0 Hidden", label)
        btn.OnEvent("Click", UA_FS_Footer.Bind(session, i))
        session["footer"].Push(btn)
    }
    g.OnEvent("ContextMenu", UA_FS_ContextMenu)
    return session
}

;--- Rendering ---------------------------------------------------------

; Expand one surface definition into concrete rows for the current
; context. Executable items invoke through the shared dispatcher;
; provider items expand through the shared provider engine, and entries
; pointing at existing paths become selectable file rows.
UA_FS_CollectRows(session) {
    surface := session["surface"]
    context := session["context"]
    rows := []
    for item in surface.Get("items", []) {
        kind := item.Get("type", "")
        if kind = "separator" {
            rows.Push(Map("kind", "sep", "label", ""))
            continue
        }
        if kind = "provider" {
            for entry in UA_Provider_Get(item, context) {
                row := UA_FS_FileRow(entry)
                rows.Push(row ? row : Map("kind", "action", "item", entry,
                    "label", entry.Get("label", "provider item")))
            }
            continue
        }
        rows.Push(Map("kind", "action", "item", item,
            "label", item.Get("label", UA_QI_Describe(item))
                (item.Get("action", "") = "queue_paste" ? " (File Explorer only)" : "")))
    }
    return rows
}

UA_FS_FileRow(entry) {
    if !(entry is Map)
        return 0
    target := entry.Get("target", "")
    if target = "" || !(entry.Get("type", "") = "run" || entry.Get("type", "") = "app_launch")
        return 0
    exists := FileExist(target)
    if !exists
        return 0
    return Map("kind", InStr(exists, "D") ? "folder" : "file", "path", target,
        "label", entry.Get("label", ""), "entry", entry)
}

UA_FS_Render(session, fresh := false) {
    global UA_Floater_Gui, UA_Floater_Expanded
    Critical  ; the shared dismiss timer must not interrupt mid-render
    if !IsObject(UA_Floater_Gui)
        return
    surface := session["surface"]
    if fresh {
        session["context"] := UA_Floater_Context()
        session["offset"] := 0
        session["selected"] := Map()
    }
    rows := UA_FS_CollectRows(session)
    session["data"] := rows
    visible := UA_FS_RowCount(surface)
    maxOffset := Max(0, rows.Length - visible)
    if session["offset"] > maxOffset
        session["offset"] := maxOffset
    width := surface.Get("width", 300)
    hasFooter := UA_FS_HasFileRows(rows)
    rowTop := 54 + (surface.Get("capture", false) ? 62 : 0)
    for index, ctrl in session["rows"] {
        dataIndex := session["offset"] + index
        present := dataIndex <= rows.Length
        ctrl.Visible := present
        session["hoverRows"][index].Visible := false
        if !present
            continue
        ctrl.Move(, rowTop + (index - 1) * 26)
        session["hoverRows"][index].Move(, rowTop + (index - 1) * 26)
        ctrl.Text := "   " UA_FS_RowGlyph(rows[dataIndex]) "  " UA_FS_RowText(rows[dataIndex], width)
    }
    if maxOffset > 0 {
        session["count"].Text := rows.Length " items  ·  wheel to scroll" UA_FS_SelectionSuffix(session)
    } else
        session["count"].Text := rows.Length > 0 ? rows.Length " items" UA_FS_SelectionSuffix(session) : "No items available"
    session["title"].Text := surface["name"]
    UA_FS_LayoutFooter(session, hasFooter, rowTop + visible * 26 + 6, width)
    height := UA_FS_HeightFor(surface, visible, hasFooter)
    UA_FS_Position(session, width, height)
    session["visible"] := true
}

UA_FS_RowText(row, width) {
    maxChars := Max(12, Floor((width - 60) / 6))
    label := row["label"] != "" ? row["label"] : (row.Has("path") ? row["path"] : "item")
    return StrLengthClamp(label, maxChars)
}

StrLengthClamp(text, maxChars) {
    return StrLen(text) > maxChars ? SubStr(text, 1, maxChars - 1) "…" : text
}

UA_FS_RowGlyph(row) {
    switch row["kind"] {
        case "file": return "▤"
        case "folder": return "▣"
        case "sep": return "─"
        default:
            item := row.Has("item") ? row["item"] : Map()
            return UA_Floater_ActionGlyph(item)
    }
}

UA_FS_HasFileRows(rows) {
    for row in rows
        if row["kind"] = "file" || row["kind"] = "folder"
            return true
    return false
}

UA_FS_SelectionSuffix(session) {
    n := session["selected"].Count
    return n ? "  ·  " n " selected" : ""
}

; Footer buttons only exist for surfaces containing file rows.
UA_FS_LayoutFooter(session, hasFooter, y, width) {
    if !hasFooter {
        for btn in session["footer"]
            btn.Visible := false
        return
    }
    x := 10
    for btn in session["footer"] {
        btn.Move(x, y, 72, 26)
        btn.Visible := true
        x += 74
    }
}

UA_FS_Position(session, width, height) {
    global UA_Floater_Gui
    duck := UA_FL_WindowRect(UA_Floater_Gui.Hwnd)
    if !IsObject(duck) {
        session["gui"].Hide()
        session["visible"] := false
        return
    }
    work := UA_FL_WorkAreaFor(UA_Floater_Gui.Hwnd)
    place := UA_FL_Place(duck, width, height, work)
    if !IsObject(place) {
        ; Never cover the duck when no safe popup region is available.
        session["gui"].Hide()
        session["visible"] := false
        return
    }
    session["gui"].Move(place["x"], place["y"], place["maxW"], place["maxH"])
    session["gui"].Show("NA x" place["x"] " y" place["y"] " w" place["maxW"] " h" place["maxH"])
    WinSetTransparent(247, "ahk_id " session["gui"].Hwnd)
}

;--- Interaction -------------------------------------------------------

UA_FS_RowAtMouse(session) {
    MouseGetPos(, , , &controlHwnd, 2)
    for index, ctrl in session["rows"]
        if controlHwnd = ctrl.Hwnd || controlHwnd = session["hoverRows"][index].Hwnd
            return index
    return 0
}

UA_FS_RowClick(session, index, *) {
    session["drag"] := 0
    dataIndex := session["offset"] + index
    if !session.Has("data") || dataIndex > session["data"].Length
        return
    row := session["data"][dataIndex]
    if row["kind"] = "file" || row["kind"] = "folder" {
        key := row.Has("path") ? row["path"] : row["label"]
        if session["selected"].Has(key)
            session["selected"].Delete(key)
        else
            session["selected"][key] := row
        session["count"].Text := session["data"].Length " items" UA_FS_SelectionSuffix(session)
        UA_FS_HighlightSelection(session)
        return
    }
    if row["kind"] = "sep"
        return
    ; Defer teardown/invocation until the native SS_NOTIFY Click callback
    ; has returned. Some actions open modal dialogs or activate windows.
    item := UA_Item_Clone(row["item"])
    context := IsObject(session["context"]) ? UA_Item_Clone(session["context"]) : UA_Floater_Context()
    surfaceId := session["surface"]["id"]
    SetTimer(UA_FS_InvokeRow.Bind(surfaceId, item, context), -1)
}

UA_FS_InvokeRow(surfaceId, item, context) {
    UA_FS_Hide(surfaceId)
    UA_Item_Invoke(item, context, "Floater surface")
}

UA_FS_RowDouble(session, index, *) {
    dataIndex := session["offset"] + index
    if !session.Has("data") || dataIndex > session["data"].Length
        return
    row := session["data"][dataIndex]
    if row["kind"] = "file" || row["kind"] = "folder"
        UA_FS_OpenPath(row["path"])
}

UA_FS_OpenPath(path) {
    if DirExist(path)
        Run('explorer.exe "' path '"')
    else if FileExist(path)
        Run('"' path '"')
}

UA_FS_HighlightSelection(session) {
    for index, ctrl in session["rows"] {
        dataIndex := session["offset"] + index
        if !ctrl.Visible || dataIndex > session["data"].Length
            continue
        row := session["data"][dataIndex]
        key := row.Has("path") ? row["path"] : ""
        selected := key != "" && session["selected"].Has(key)
        ctrl.Opt("Background" Theme.Get(selected ? "Selected" : "SurfaceElevated"))
        ctrl.Redraw()
    }
}

; Dragging a file row (or the current selection) hands off to the shared
; OLE drag-out; originals are never moved.
UA_FS_MouseDown(wParam, lParam, msg, hwnd) {
    global UA_FS_Open
    for id, session in UA_FS_Open {
        if !session["visible"] || !IsObject(session["gui"])
            || DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") != session["gui"].Hwnd
            continue
        ; Never capture the pointer on action/separator rows, buttons, or
        ; input fields: Windows needs the native down/up messages to issue
        ; GuiCtrl.OnEvent("Click"). Only file/folder rows can be dragged.
        session["drag"] := 0
        index := UA_FS_RowAtMouse(session)
        if !index || !session.Has("data")
            return ""
        dataIndex := session["offset"] + index
        if dataIndex > session["data"].Length
            return ""
        kind := session["data"][dataIndex]["kind"]
        if kind = "file" || kind = "folder" {
            MouseGetPos(&mx, &my)
            session["drag"] := Map("x", mx, "y", my, "moved", false, "hwnd", hwnd)
            DllCall("SetCapture", "Ptr", hwnd, "Ptr")
        }
        ; Returning 0 here prevents Windows from generating the native
        ; Click event. Let default processing continue for every row.
        return ""
    }
    return ""
}

UA_FS_MouseMove(wParam, lParam, msg, hwnd) {
    global UA_FS_Open
    for id, session in UA_FS_Open {
        if !IsObject(session["gui"]) || DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") != session["gui"].Hwnd
            continue
        UA_FS_TrackLeave(hwnd)
        if IsObject(session["drag"]) {
            MouseGetPos(&mx, &my)
            if !session["drag"]["moved"] && (Abs(mx - session["drag"]["x"]) >= 6 || Abs(my - session["drag"]["y"]) >= 6)
                session["drag"]["moved"] := true
            if session["drag"]["moved"] {
                ; Start the modal OLE loop outside the message handler so
                ; it can pump messages (same pattern as Shelf).
                target := session
                targetHwnd := hwnd
                session["drag"] := 0
                DllCall("ReleaseCapture")
                SetTimer(() => UA_FS_StartDragOut(target, targetHwnd), -1)
            }
            return 0
        }
        row := UA_FS_RowAtMouse(session)
        if row != session["hover"] {
            if session["hover"]
                session["hoverRows"][session["hover"]].Visible := false
            session["hover"] := row
            if row
                session["hoverRows"][row].Visible := true
        }
        return 0
    }
    return ""
}

UA_FS_MouseUp(wParam, lParam, msg, hwnd) {
    global UA_FS_Open
    for id, session in UA_FS_Open {
        if !IsObject(session["drag"]) || session["drag"]["hwnd"] != hwnd
            continue
        session["drag"] := 0
        try DllCall("ReleaseCapture")
        ; Do not swallow WM_LBUTTONUP or the selected file row never
        ; emits a native Click event for selection.
        return ""
    }
    return ""
}

UA_FS_MouseLeave(wParam, lParam, msg, hwnd) {
    global UA_FS_Open
    for id, session in UA_FS_Open {
        if !IsObject(session["gui"]) || DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") != session["gui"].Hwnd
            continue
        if session["hover"] {
            session["hoverRows"][session["hover"]].Visible := false
            session["hover"] := 0
        }
        return 0
    }
    return ""
}

UA_FS_Wheel(wParam, lParam, msg, hwnd) {
    global UA_FS_Open
    for id, session in UA_FS_Open {
        if !IsObject(session["gui"]) || DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") != session["gui"].Hwnd
            continue
        delta := (wParam >> 16) & 0xFFFF
        step := delta >= 0x8000 ? 3 : -3
        session["offset"] := Max(0, session["offset"] + step)
        UA_FS_Render(session, false)
        return 0
    }
    return ""
}

UA_FS_TrackLeave(hwnd) {
    track := Buffer(A_PtrSize = 8 ? 24 : 16, 0)
    NumPut("UInt", track.Size, track)
    NumPut("UInt", 2, track, 4)
    NumPut("Ptr", hwnd, track, 8)
    DllCall("TrackMouseEvent", "Ptr", track.Ptr)
}

UA_FS_SelectedRows(session) {
    picked := []
    for key, row in session["selected"]
        picked.Push(row)
    return picked
}

UA_FS_StartDragOut(session, hwnd) {
    picked := UA_FS_SelectedRows(session)
    paths := []
    if picked.Length {
        for row in picked
            if row["kind"] = "file" || row["kind"] = "folder"
                paths.Push(row["path"])
    } else {
        ; No selection: drag whichever file row the drag started on.
        row := UA_FS_RowNearDrag(session)
        if row && (row["kind"] = "file" || row["kind"] = "folder")
            paths.Push(row["path"])
    }
    if !paths.Length
        return
    session["selected"] := Map()
    UA_FS_HighlightSelection(session)
    UA_Drag_StartFiles(paths, hwnd)
}

UA_FS_RowNearDrag(session) {
    if !session.Has("data")
        return 0
    MouseGetPos(, , , &controlHwnd, 2)
    for index, ctrl in session["rows"]
        if controlHwnd = ctrl.Hwnd || controlHwnd = session["hoverRows"][index].Hwnd {
            dataIndex := session["offset"] + index
            return dataIndex <= session["data"].Length ? session["data"][dataIndex] : 0
        }
    return 0
}

UA_FS_Footer(session, action, *) {
    picked := UA_FS_SelectedRows(session)
    paths := []
    for row in picked
        if row["kind"] = "file" || row["kind"] = "folder"
            paths.Push(row["path"])
    if !paths.Length
        return
    switch action {
        case 1:  ; Open
            for path in paths
                UA_FS_OpenPath(path)
        case 2:  ; Reveal in Explorer
            for path in paths
                Run(DirExist(path) ? 'explorer.exe "' path '"' : 'explorer.exe /select,"' path '"')
        case 3:  ; Copy path
            joined := ""
            for path in paths
                joined .= (joined = "" ? "" : "`r`n") path
            A_Clipboard := joined
        case 4:  ; Add to Shelf
            added := 0
            for path in paths
                added += UA_Shelf_AddPath(path, false) ? 1 : 0
            if added
                UA_Shelf_Save(), UA_Shelf_Populate()
    }
}

UA_FS_ContextMenu(g, control, *) {
    for surfaceId, session in UA_FS_Open {
        if session["gui"].Hwnd != g.Hwnd || !session.Has("data")
            continue
        slot := UA_FS_RowAtMouse(session)
        index := session["offset"] + slot
        if slot && index <= session["data"].Length {
            row := session["data"][index]
            if row["kind"] = "action" && UA_FP_IsShelfBubbleAction(row["item"]) {
                SetTimer(UA_FP_ShelfIconMenu, -1)
                return
            }
        }
        break
    }
    surfaceMenu := Menu()
    surfaceMenu.Add("Edit Floater surfaces...", UA_FS_ShowEditor)
    surfaceMenu.Add("Close", (*) => UA_FS_CloseAll())
    surfaceMenu.Show()
}

;--- Quick capture -----------------------------------------------------

UA_FS_CaptureEntry(text) {
    ; Same markdown shape as the Quick Capture Inbox entries so the
    ; existing Inbox viewer and storage keep working unchanged.
    stamp := FormatTime(, "yyyy-MM-dd HH:mm:ss")
    block := "`n`n---`n## Capture - " stamp "`n"
    block .= "### Typed Note`n" UA_MdIndentedBlock(text) "`n"
    return block
}

UA_FS_CaptureSubmit(id) {
    global UA_FS_Open
    if !UA_FS_Open.Has(id)
        return
    session := UA_FS_Open[id]
    text := Trim(session["captureEdit"].Value)
    if text = ""
        return
    inboxFile := UA_GetInboxDir() "\Inbox-" FormatTime(, "yyyy-MM-dd") ".md"
    try {
        DirCreate(UA_GetInboxDir())
        FileAppend(UA_FS_CaptureEntry(text), inboxFile, "UTF-8")
    } catch as err {
        UA_Diag_Record("Floater surface", "Save capture", err)
        return
    }
    session["captureEdit"].Value := ""
    UA_FB_ProviderChanged("inbox")
}

;--- Editors -----------------------------------------------------------

UA_FS_ShowEditor(*) {
    global UA_FS_Editor, UA_Floater_Config
    if IsObject(UA_FS_Editor) {
        UA_FS_Editor["gui"].Show()
        return
    }
    draft := UA_Item_Clone(UA_FS_List())
    baseline := UA_Floater_SettingsSnapshot(["surfaces"])
    g := Gui(UA_Floater_SettingsDialogOptions(), "Floater surfaces")
    Theme.ApplyWindow(g)
    g.SetFont("s9", "Segoe UI")
    g.MarginX := 12, g.MarginY := 12
    g.AddText("w560", "Surfaces are configurable popups: existing actions, provider collections, an optional quick-capture box, or a mix. Bind them to duck gestures from the gesture editor.")
    list := g.AddListView("w560 h240", ["Name", "Items", "Capture"])
    list.ModifyCol(1, 280), list.ModifyCol(2, 160), list.ModifyCol(3, 100)
    g.AddButton("w86", "New").OnEvent("Click", (*) => Create())
    g.AddButton("x+6 w86", "Edit items...").OnEvent("Click", (*) => EditItems())
    g.AddButton("x+6 w86", "Rename...").OnEvent("Click", (*) => Rename())
    g.AddButton("x+6 w86", "Duplicate").OnEvent("Click", (*) => Duplicate())
    g.AddButton("x+6 w86", "Delete").OnEvent("Click", (*) => Delete())
    g.AddButton("x+6 w78", "Up").OnEvent("Click", (*) => Move(-1))
    g.AddButton("x+6 w78", "Down").OnEvent("Click", (*) => Move(1))
    captureBox := g.AddCheckBox("xm y+10 w300", "Quick-capture box (type notes straight into the Inbox)")
    optionsRow := g.AddText("xm y+10 w560 h40 c" Theme.Get("TextSecondary"), "Gesture bindings that reference a deleted surface are reset to unassigned.")
    g.AddButton("xm y+4 w110 Default", "Save").OnEvent("Click", (*) => Save())
    g.AddButton("x+8 w100", "Cancel").OnEvent("Click", (*) => Close())
    g.OnEvent("Close", (*) => Close())
    list.OnEvent("DoubleClick", (*) => EditItems())
    list.OnEvent("ItemSelect", (*) => SyncCheck())
    UA_FS_Editor := Map("gui", g)
    Refresh()
    g.Show("w590")
    Theme.ApplyControls(g)

    SelectedId() {
        row := list.GetNext()
        return row && row <= draft.Length ? draft[row]["id"] : ""
    }
    Refresh() {
        list.Delete()
        for surface in draft
            list.Add("", surface["name"], surface.Get("items", []).Length,
                surface.Get("capture", false) ? "Yes" : "No")
    }
    SelectId(id) {
        for index, surface in draft
            if surface["id"] = id {
                list.Modify(index, "Select Focus Vis")
                return
            }
    }
    SyncCheck() {
        surface := UA_FS_Find(draft, SelectedId())
        captureBox.Value := IsObject(surface) && surface.Get("capture", false)
    }
    Create() {
        IB := InputBox("Surface name:", "New surface", "w300 h130", "New surface")
        if IB.Result != "OK" || Trim(IB.Value) = ""
            return
        surface := UA_FS_ArrayCreate(draft, Trim(IB.Value))
        Refresh(), SelectId(surface["id"])
    }
    Duplicate() {
        id := SelectedId()
        if id = ""
            return
        copy := UA_FS_ArrayDuplicate(draft, id)
        Refresh(), SelectId(copy["id"])
    }
    Rename() {
        id := SelectedId()
        surface := UA_FS_Find(draft, id)
        if !IsObject(surface)
            return
        IB := InputBox("Surface name:", "Rename surface", "w300 h130", surface["name"])
        if IB.Result = "OK" && Trim(IB.Value) != "" {
            UA_FS_ArrayRename(draft, id, Trim(IB.Value))
            Refresh(), SelectId(id)
        }
    }
    Delete() {
        id := SelectedId()
        if id != "" && UA_FS_ArrayDelete(draft, id)
            Refresh()
        ; Gesture bindings belong to the saved configuration. Cancel must
        ; never modify them; Save reconciles removed surface references.
    }
    Move(step) {
        id := SelectedId()
        if id != "" && UA_FS_ArrayMove(draft, id, step)
            Refresh(), SelectId(id)
    }
    EditItems() {
        id := SelectedId()
        surface := UA_FS_Find(draft, id)
        if IsObject(surface)
            UA_FS_ShowItemEditor(surface)
    }
    Save() {
        global UA_Floater_Config
        try {
            UA_Floater_RequireUnchanged(["surfaces"], baseline)
            candidate := UA_Item_Clone(UA_Floater_Config)
            id := SelectedId()
            if id != "" {
                surface := UA_FS_Find(draft, id)
                if IsObject(surface)
                    surface["capture"] := !!captureBox.Value
            }
            candidate["surfaces"] := draft
            ; Reconcile only the draft on Save; Cancel never alters live bindings.
            UA_FS_ReconcileGestureBindings(candidate)
            UA_Floater_Validate(candidate)
            UA_Config_Write(UA_Floater_ConfigFile, candidate)
            UA_Floater_Config := candidate
            UA_FS_InvalidateAll()
            Close()
        } catch as err
            optionsRow.Text := err.Message
    }
    Close() {
        global UA_FS_Editor
        g.Destroy()
        UA_FS_Editor := 0
    }
}

; Item list editor for one surface. Executable items reuse the shared
; quick-action editor; provider items get a compact dedicated editor.
UA_FS_ShowItemEditor(surface) {
    g := Gui("+Owner" UA_FS_Editor["gui"].Hwnd . " +ToolWindow", "Surface items — " surface["name"])
    Theme.ApplyWindow(g)
    g.SetFont("s9", "Segoe UI")
    g.MarginX := 12, g.MarginY := 12
    g.AddText("w480", "Mix Unified Assist actions and providers. Providers expand into file collections at open time; collections get selection and drag-out.")
    list := g.AddListView("w480 h260", ["#", "Label", "Item"])
    list.ModifyCol(1, 32), list.ModifyCol(2, 170), list.ModifyCol(3, 260)
    g.AddButton("w82", "Add action").OnEvent("Click", (*) => AddAction())
    g.AddButton("x+6 w92", "Add provider").OnEvent("Click", (*) => AddProvider())
    g.AddButton("x+6 w72", "Edit...").OnEvent("Click", (*) => Edit())
    g.AddButton("x+6 w82", "Remove").OnEvent("Click", (*) => Remove())
    g.AddButton("x+6 w60", "Up").OnEvent("Click", (*) => Shift(-1))
    g.AddButton("x+6 w60", "Down").OnEvent("Click", (*) => Shift(1))
    status := g.AddText("xm y+10 w480 h24 c" Theme.Get("TextSecondary"), "")
    g.AddButton("xm y+4 w100 Default", "Done").OnEvent("Click", (*) => g.Destroy())
    g.OnEvent("Close", (*) => g.Destroy())
    Refresh()
    g.Show("w510")
    Theme.ApplyControls(g)

    Refresh() {
        list.Delete()
        for index, item in surface["items"]
            list.Add("", index, item.Get("label", ""),
                item["type"] = "provider" ? "Provider: " item["provider"] " (limit " item.Get("limit", 12) ")" : UA_QI_Describe(item))
    }
    SelectedIndex() => list.GetNext()
    AddAction() {
        seed := Map("type", "ua_action", "label", "Shelf", "action", "shelf_bubble")
        UA_QI_Edit(seed, (item) => (surface["items"].Push(item), Refresh()), g.Hwnd)
    }
    AddProvider() {
        surface["items"].Push(Map("type", "provider", "label", "Recent files",
            "provider", "recent_files", "limit", 8))
        Refresh()
        list.Modify(surface["items"].Length, "Select Focus Vis")
    }
    Edit() {
        row := SelectedIndex()
        if !row
            return
        item := surface["items"][row]
        if item["type"] = "provider" {
            IB := InputBox("Provider name:", "Edit provider item", "w300 h130", item["provider"])
            if IB.Result = "OK" && Trim(IB.Value) != "" {
                item["provider"] := Trim(IB.Value)
                IB2 := InputBox("Item limit (0 = all):", "Edit provider item", "w300 h130", item.Get("limit", 12))
                if IB2.Result = "OK" && IsInteger(IB2.Value)
                    item["limit"] := Integer(IB2.Value)
                Refresh()
            }
        } else
            UA_QI_Edit(item, (updated) => (surface["items"][row] := updated, Refresh()), g.Hwnd)
    }
    Remove() {
        row := SelectedIndex()
        if row {
            surface["items"].RemoveAt(row)
            Refresh()
        }
    }
    Shift(step) {
        row := SelectedIndex(), dest := row + step
        if row < 1 || dest < 1 || dest > surface["items"].Length
            return
        surface["items"].InsertAt(dest, surface["items"].RemoveAt(row))
        Refresh()
        list.Modify(dest, "Select Focus Vis")
    }
}
