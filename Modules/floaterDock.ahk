; One renderer and interaction model for action and notification icons.
class UA_DockState {
    static Gui := 0
    static Windows := []
    static Hwnds := []
    static Controls := []
    static Hits := Map()
    static Entries := []
    static Actions := []
    static Context := 0
    static Signature := ""
    static Layout := ""
    static Active := ""
    static HoverId := 0
    static PreviewTimer := 0
    static Drag := 0
    static Closing := false
    static FollowPending := false
    static AnchorSignature := ""
    static Building := false
    static PendingRefresh := false
    static PendingForce := false
    static PendingDestroy := false
    static PendingReposition := false
    static PendingBubbles := false
    static DrainScheduled := false
    static Finalizing := false
}

UA_Dock_IsWindow(hwnd) {
    if !hwnd
        return false
    root := DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")
    for known in UA_DockState.Hwnds
        if known = root && DllCall("IsWindow", "Ptr", known)
            return true
    return false
}

UA_Dock_EntryAt(hwnd) {
    hits := UA_DockState.Hits
    if hits.Has(hwnd)
        return hits[hwnd]
    root := hwnd ? DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") : 0
    return hits.Get(root, Map())
}

UA_Dock_EntryFromPoint(x, y) {
    hits := UA_DockState.Hits
    for hwnd, entry in hits {
        rect := UA_FL_WindowRect(hwnd)
        if IsObject(rect) && DllCall("IsWindowVisible", "Ptr", hwnd)
            && x >= rect["left"] && x < rect["right"] && y >= rect["top"] && y < rect["bottom"]
            return entry
    }
    return Map()
}

UA_Dock_ActionCount(item) {
    global UA_Shelf_Items, UA_ClipQueue
    if item.Get("type", "") != "ua_action"
        return -1
    action := item.Get("action", "")
    if InStr("|shelf_show|open_shelf|shelf_bubble|shelf_add|", "|" action "|")
        return IsSet(UA_Shelf_Items) && UA_Shelf_Items is Array ? UA_Shelf_Items.Length : 0
    if InStr("|queue_paste|queue_copy|queue_cut|queue_clear|", "|" action "|")
        return IsSet(UA_ClipQueue) && UA_ClipQueue is Array ? UA_ClipQueue.Length : 0
    return -1
}

; One notification has one visual representation at a time:
; an expanded/compact bubble OR a collapsed dock icon, never both.
UA_Dock_ShouldShowBubble(bubble) {
    if UA_FB_IsDormantWatch(bubble)
        return UA_DockState.Actions.Length > 0
    return bubble["state"] = "icon"
}

UA_Dock_Entries() {
    global UA_FB_Bubbles
    entries := []
    for row in UA_DockState.Actions {
        count := UA_Dock_ActionCount(row["item"])
        label := row["label"] (count >= 0 ? " (" count ")" : "")
        entries.Push(Map("key", "action-" entries.Length, "purpose", "action",
            "label", label, "icon", UA_HD_IconKey(row["item"]), "item", row["item"],
            "count", Max(0, count), "badgeKind", "action"))
    }
    notifications := [], history := [], historyCount := 0
    for bubble in UA_FB_Bubbles {
        if !UA_Dock_ShouldShowBubble(bubble)
            continue
        if UA_FB_IsDormantWatch(bubble) {
            ; UA_FB_Bubbles is oldest-first; prepend so the newest batch is
            ; opened first and appears first in the optional history menu.
            history.InsertAt(1, bubble["id"])
            eventCount := bubble.Get("eventCount", 0)
            historyCount += eventCount > 0 ? eventCount : bubble["items"].Length
        } else
            notifications.Push(bubble)
    }
    ; One recall button for all recent watch batches, rather than adding
    ; ten separate buttons to the horizontal/radial action layout. Its badge
    ; counts changed files, not the number of separate notification batches.
    if history.Length
        entries.Push(Map("key", "watch-history", "purpose", "history",
            "label", "Recent watched files", "count", historyCount,
            "icon", "inbox", "ids", history))
    UA_Provider_Sort(notifications, (a, b) => UA_FB_Rank(a) > UA_FB_Rank(b) ? -1 : 1)
    overflow := []
    for index, bubble in notifications {
        if index > 12 {
            overflow.Push(bubble["id"])
            continue
        }
        entries.Push(Map("key", "bubble-" bubble["id"], "purpose", "notification",
            "bubbleId", bubble["id"], "label", bubble["title"],
            "count", bubble.Get("eventCount", 0) ? bubble["eventCount"] : bubble["items"].Length,
            "pinned", bubble["pinned"],
            "icon", bubble["items"].Length ? "file" : "inbox"))
    }
    if overflow.Length
        entries.Push(Map("key", "overflow", "purpose", "overflow", "label", overflow.Length " more collections",
            "count", overflow.Length, "icon", "layer", "ids", overflow))
    return entries
}

UA_Dock_ScheduleDrain() {
    if !(UA_DockState.PendingDestroy || UA_DockState.PendingRefresh
        || UA_DockState.PendingReposition || UA_DockState.PendingBubbles)
        return
    if !UA_DockState.PendingDestroy && (UA_CT_IsHovering() || IsObject(UA_DockState.Drag))
        return ; drag-end callbacks will wake the queue, without a retry loop
    if !UA_DockState.DrainScheduled && !UA_DockState.Building && !UA_DockState.Closing {
        UA_DockState.DrainScheduled := true
        SetTimer(UA_Dock_Drain, -1)
    }
}

UA_Dock_Drain() {
    Critical
    UA_DockState.DrainScheduled := false
    if UA_DockState.Building || UA_DockState.Closing
        return
    if !UA_DockState.PendingDestroy && (UA_CT_IsHovering() || IsObject(UA_DockState.Drag))
        return
    if UA_DockState.PendingDestroy {
        UA_DockState.PendingDestroy := false
        UA_DockState.PendingRefresh := false
        UA_DockState.PendingForce := false
        UA_DockState.PendingReposition := false
        UA_DockState.PendingBubbles := false
        UA_Dock_Destroy()
        return
    }
    refresh := UA_DockState.PendingRefresh
    force := UA_DockState.PendingForce
    reposition := UA_DockState.PendingReposition
    bubbles := UA_DockState.PendingBubbles
    UA_DockState.PendingRefresh := false, UA_DockState.PendingForce := false
    UA_DockState.PendingReposition := false, UA_DockState.PendingBubbles := false
    if refresh
        UA_Dock_Refresh(force)
    else if reposition
        UA_Dock_Reposition()
    if bubbles
        UA_FB_RenderChanged()
}

UA_Dock_Destroy(internal := false) {
    global UA_HD_Gui, UA_HD_IconHwnds, UA_HD_Controls
    Critical
    if (UA_DockState.Building && !internal) || UA_DockState.Closing {
        UA_DockState.PendingDestroy := true
        return
    }
    if !internal {
        UA_DockState.PendingRefresh := false, UA_DockState.PendingForce := false
        UA_DockState.PendingReposition := false, UA_DockState.PendingBubbles := false
        SetTimer(UA_Dock_Drain, 0)
        UA_DockState.DrainScheduled := false
        UA_DockState.Signature := ""
        UA_DockState.Entries := []
    }
    UA_DockState.Finalizing := !internal
    UA_Dock_CancelPreview()
    SetTimer(UA_Dock_FollowTick, 0)
    UA_DockState.FollowPending := false
    UA_DockState.AnchorSignature := ""
    UA_WD_RequestFollow()
    UA_DockState.Closing := true
    hadDrag := IsObject(UA_DockState.Drag)
    UA_DockState.Drag := 0
    if hadDrag
        DllCall("ReleaseCapture")
    old := UA_DockState.Windows
    oldHwnds := UA_DockState.Hwnds
    UA_DockState.Gui := 0
    UA_DockState.Windows := [], UA_DockState.Hwnds := [], UA_DockState.Controls := []
    UA_DockState.Hits := Map()
    UA_HD_Gui := 0, UA_HD_IconHwnds := [], UA_HD_Controls := []
    UA_DockState.Active := "", UA_DockState.HoverId := 0
    try {
        for hwnd in oldHwnds
            UA_CT_Revoke(hwnd)
        for g in old
            try g.Destroy()
    } finally {
        UA_DockState.Closing := false
        UA_DockState.Finalizing := false
    }
    if !internal && (UA_DockState.PendingDestroy || UA_DockState.PendingRefresh || UA_DockState.PendingBubbles)
        UA_Dock_ScheduleDrain()
}

UA_Dock_Refresh(force := false) {
    Critical
    if UA_DockState.Finalizing
        return
    ; Gui.Show/RegisterDragDrop synchronously dispatch native messages even
    ; in Critical threads. Never let those callbacks rebuild their own host.
    if UA_DockState.Building || UA_DockState.Closing {
        UA_DockState.PendingRefresh := true
        UA_DockState.PendingForce := UA_DockState.PendingForce || force
        return
    }
    UA_DockState.Building := true
    try UA_Dock_RefreshCore(force)
    finally {
        UA_DockState.Building := false
        if UA_DockState.PendingDestroy || UA_DockState.PendingRefresh
            || UA_DockState.PendingReposition || UA_DockState.PendingBubbles
            UA_Dock_ScheduleDrain()
    }
}

UA_Dock_RefreshCore(force := false) {
    global UA_Floater_Gui, UA_HD_Gui, UA_HD_IconHwnds, UA_HD_Controls, UA_HD_ActiveLayout
    if UA_DockState.Closing || !IsObject(UA_Floater_Gui)
        return
    Critical
    entries := UA_Dock_Entries()
    settings := UA_FH_Settings()
    ; Include action payloads, not just captions: callbacks capture each entry.
    signature := Json.stringify([settings.Get("layout", "horizontal"),
        settings.Get("horizontalSize", 36), settings.Get("radialSize", 40), entries], 0)
    if !force && signature = UA_DockState.Signature {
        UA_Dock_Reposition(true)
        return
    }
    ; Never destroy an OLE target while its drag callback is active.
    if UA_CT_IsHovering() || IsObject(UA_DockState.Drag) {
        UA_DockState.PendingRefresh := true
        UA_DockState.PendingForce := UA_DockState.PendingForce || force
        return
    }
    UA_Dock_Destroy(true)
    UA_DockState.Signature := signature
    UA_DockState.Entries := entries
    if !entries.Length
        return
    duck := UA_FL_WindowRect(UA_Floater_Gui.Hwnd)
    work := UA_FL_WorkAreaFor(UA_Floater_Gui.Hwnd)
    size := settings.Get("layout", "horizontal") = "radial"
        ? settings.Get("radialSize", 40) : settings.Get("horizontalSize", 36)
    positions := settings.Get("layout", "horizontal") = "radial"
        ? UA_HD_RadialPositions(duck, work, entries.Length, size) : 0
    if IsObject(positions) {
        UA_DockState.Layout := "radial"
        for index, p in positions {
            g := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000 -DPIScale", "Floater dock icon")
            g.BackColor := "010203", g.MarginX := 0, g.MarginY := 0
            ctrl := UA_Dock_AddIcon(g, entries[index], 0, 0, size)
            if entries[index].Get("bubbleId", 0)
                UA_Dock_AddDismiss(g, entries[index], 0, 0, size)
            UA_Dock_AddBadge(g, entries[index], 0, 0, size)
            g.OnEvent("ContextMenu", UA_Dock_ContextMenu)
            UA_DockState.Windows.Push(g), UA_DockState.Hwnds.Push(g.Hwnd)
            UA_DockState.Hits[g.Hwnd] := entries[index]
            UA_DockState.Controls.Push(ctrl)
            dockHwnd := g.Hwnd
            UA_CT_Register(dockHwnd, entries[index].Get("bubbleId", 0))
            g.Show("NA x" p["x"] " y" p["y"] " w" size " h" size)
            WinSetTransColor("010203 230", "ahk_id " dockHwnd)
        }
    } else {
        UA_DockState.Layout := "horizontal"
        columns := Min(entries.Length, Max(1, Floor((work["right"] - work["left"] - 30) / (size + 10))))
        columns := Min(columns, 10)
        width := Max(80, columns * (size + 10) + 12)
        height := Ceil(entries.Length / columns) * (size + 14) + 12
        place := UA_FL_Place(duck, width, height, work, 10)
        ; Try a narrower grid before giving up near a screen edge.
        while (!IsObject(place) || place["maxW"] < width || place["maxH"] < height) && columns > 1 {
            columns--
            width := Max(80, columns * (size + 10) + 12)
            height := Ceil(entries.Length / columns) * (size + 14) + 12
            place := UA_FL_Place(duck, width, height, work, 10)
        }
        if !IsObject(place) || place["maxW"] < width || place["maxH"] < height {
            UA_DockState.Signature := ""
            return
        }
        g := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000 -DPIScale", "Floater shared dock")
        Theme.ApplyWindow(g)
        g.BackColor := Theme.Get("SurfaceElevated")
        g.MarginX := 0, g.MarginY := 0
        for index, entry in entries {
            x := 6 + Mod(index - 1, columns) * (size + 10)
            y := 6 + Floor((index - 1) / columns) * (size + 14)
            UA_DockState.Controls.Push(UA_Dock_AddIcon(g, entry, x, y, size))
            if entry.Get("bubbleId", 0)
                UA_Dock_AddDismiss(g, entry, x, y, size)
            UA_Dock_AddBadge(g, entry, x, y, size)
            if index > 1 && entries[index - 1]["purpose"] != entry["purpose"]
                g.AddText("x" x - 5 " y" y " w1 h" size " Background" Theme.Get("Border"), "")
        }
        g.OnEvent("ContextMenu", UA_Dock_ContextMenu)
        UA_DockState.Gui := g
        UA_DockState.Windows.Push(g), UA_DockState.Hwnds.Push(g.Hwnd)
        dockHwnd := g.Hwnd
        UA_CT_Register(dockHwnd, -1)
        g.Show("NA x" place["x"] " y" place["y"] " w" width " h" height)
        WinSetTransparent(230, "ahk_id " dockHwnd)
    }
    UA_HD_Gui := UA_DockState.Gui
    UA_HD_IconHwnds := UA_DockState.Hwnds.Clone()
    UA_HD_Controls := UA_DockState.Controls.Clone()
    UA_HD_ActiveLayout := UA_DockState.Layout
    UA_WD_RequestFollow()
    ; Icon-only containers have been presented through this dock, not a popup.
    for entry in entries {
        if entry.Get("bubbleId", 0) && IsObject(bubble := UA_BC_Find(entry["bubbleId"])) {
            if !bubble["presented"] && bubble["state"] = "icon"
                bubble["activity"] := A_TickCount
            bubble["presented"] := true
        }
    }
}

UA_Dock_AddIcon(g, entry, x, y, size) {
    SplitPath(A_LineFile, , &moduleDir)
    asset := moduleDir "\Assets\FloaterIcons\" entry["icon"] ".png"
    if FileExist(asset)
        ctrl := g.AddPicture("x" x " y" y " w" size " h" size " AltSubmit BackgroundTrans", asset)
    else
        ctrl := g.AddText("x" x " y" y " w" size " h" size " Center +0x100", "◆")
    ctrl.OnEvent("Click", UA_Dock_Click.Bind(entry))
    UA_DockState.Hits[ctrl.Hwnd] := entry
    return ctrl
}

; A visible close affordance is available even when a notification
; has collapsed to its icon-only dock representation.
UA_Dock_AddDismiss(g, entry, x, y, size) {
    close := g.AddText("x" (x + size - 14) " y" y " w14 h14 Center +0x100 +0x200 c"
        Theme.Get("TextPrimary") " Background" Theme.Get("SurfaceElevated"), "×")
    close.OnEvent("Click", UA_Dock_DismissBubble.Bind(entry.Get("bubbleId", 0)))
    return close
}

UA_Dock_DismissBubble(id, *) {
    if id
        UA_FB_Remove(id)
}

UA_Dock_AddBadge(g, entry, x, y, size) {
    count := entry.Get("count", 0)
    if !count && !entry.Get("pinned", false)
        return
    badgeText := count > 99 ? "99+" : String(count)
    if entry.Get("pinned", false)
        badgeText := count ? "● " badgeText : "●"
    ; All layouts share this tight, inside-the-icon badge geometry.
    ; The previous y + size - 9 / h14 extended beyond a radial HWND,
    ; clipping the last digits and making compact icons look padded.
    fontSize := size < 32 ? 7 : 8
    badgeHeight := Max(12, Min(16, Round(size * 0.38)))
    badgeWidth := Min(size - 4, Max(20, Round(size * 0.8)))
    badgeX := x + size - badgeWidth - 2
    badgeY := y + size - badgeHeight - 2
    g.SetFont("s" fontSize " bold c" Theme.Get("Accent"), "Segoe UI")
    ctrl := g.AddText("x" badgeX " y" badgeY " w" badgeWidth " h"
        badgeHeight " Right +0x100 +0x200 BackgroundTrans", badgeText)
    ctrl.OnEvent("Click", UA_Dock_Click.Bind(entry))
    UA_DockState.Hits[ctrl.Hwnd] := entry
}

UA_Dock_OverflowMenu(ids) {
    dockOverflow := Menu()
    for id in ids
        if IsObject(bubble := UA_BC_Find(id))
            dockOverflow.Add((bubble["pinned"] ? "● " : "") bubble["title"] " (#" id ")",
                UA_Dock_OpenOverflow.Bind(id))
    dockOverflow.Show()
}

UA_Dock_OpenOverflow(id, *) => UA_BC_Expand(id)

UA_Dock_OpenWatchHistory(ids, *) {
    ; The dock entry is a snapshot; tolerate a batch being dismissed before
    ; the deferred click callback runs.
    for id in ids
        if IsObject(UA_BC_Find(id)) {
            UA_BC_Expand(id)
            return
        }
}

UA_Dock_Click(entry, *) {
    if entry["purpose"] = "notification" {
        bubble := UA_BC_Find(entry["bubbleId"])
        if !IsObject(bubble) || A_TickCount < bubble.Get("ignoreClickUntil", 0)
            return
        SetTimer(UA_BC_Expand.Bind(entry["bubbleId"], false), -1)
    } else if entry["purpose"] = "history" {
        ; A normal click should get the user straight to the actual files.
        ; Older batches remain available from the icon's context menu.
        SetTimer(UA_Dock_OpenWatchHistory.Bind(entry["ids"]), -1)
    } else if entry["purpose"] = "overflow"
        SetTimer(UA_Dock_OverflowMenu.Bind(entry["ids"]), -1)
    else
        SetTimer(UA_HD_Execute.Bind(UA_Item_Clone(entry["item"]), UA_Item_Clone(UA_DockState.Context)), -1)
}

UA_Dock_OnMove(hwnd) {
    if UA_Floater_MenuState.Open
        return
    UA_Floater_TrackLeave(hwnd)
    drag := UA_DockState.Drag
    if drag is Map {
        MouseGetPos(&mx, &my)
        if !(UA_DockState.Drag is Map) || ObjPtr(drag) != ObjPtr(UA_DockState.Drag)
            return
        if Abs(mx - drag["x"]) > 6 || Abs(my - drag["y"]) > 6 {
            drag["moved"] := true
            UA_BC_Move(drag["id"], mx + 12, my + 12)
        }
        return
    }
    MouseGetPos(&mx, &my, &root, &child, 2)
    entry := UA_Dock_EntryAt(child ? child : root)
    if !entry.Count && UA_Dock_IsWindow(root)
        entry := UA_Dock_EntryFromPoint(mx, my)
    UA_Dock_HoverEntry(entry)
    UA_FH_OnSurfaceMove(hwnd)
}

; Dock hover only shows a label; opening a bubble requires a click.
; Delayed hover previews raced the mouse-leave and bubble layout timers.
UA_Dock_HoverEntry(entry) {
    if entry.Count && entry["key"] != UA_DockState.Active {
        UA_Dock_CancelPreview()
        UA_DockState.Active := entry["key"]
        UA_DockState.HoverId := 0
        ToolTip(entry["label"])
    }
}

UA_Dock_CancelPreview() {
    if IsObject(UA_DockState.PreviewTimer)
        SetTimer(UA_DockState.PreviewTimer, 0)
    UA_DockState.PreviewTimer := 0
}

UA_Dock_OnLeave(hwnd) {
    ; A child Picture -> badge transition is still inside the same icon.
    ; Windows sends WM_MOUSELEAVE for both; do not restart its preview.
    MouseGetPos(&mx, &my, &root, &child, 2)
    entry := UA_Dock_EntryAt(child ? child : root)
    if !entry.Count && UA_Dock_IsWindow(root)
        entry := UA_Dock_EntryFromPoint(mx, my)
    if entry.Count {
        UA_Dock_HoverEntry(entry)
        return
    }
    UA_DockState.Active := "", UA_DockState.HoverId := 0
    UA_Dock_CancelPreview()
    ToolTip()
    UA_FH_RequestClose()
}

UA_Dock_MouseDown(hwnd, msg) {
    entry := UA_Dock_EntryAt(hwnd)
    if entry.Get("bubbleId", 0) {
        if msg = 0x207 {
            UA_FB_TogglePin(entry["bubbleId"])
            return
        }
        if msg = 0x201 {
            MouseGetPos(&mx, &my)
            UA_DockState.Drag := Map("id", entry["bubbleId"], "x", mx, "y", my, "moved", false)
            DllCall("SetCapture", "Ptr", hwnd)
        }
    }
}

UA_Dock_MouseUp() {
    if IsObject(UA_DockState.Drag) {
        UA_DockState.Drag := 0
        DllCall("ReleaseCapture")
    }
    UA_Dock_ScheduleDrain()
}

UA_Dock_ContextMenu(g, control, *) {
    entry := UA_Dock_EntryAt(IsObject(control) ? control.Hwnd : g.Hwnd)
    if entry.Get("purpose", "") = "history" && entry.Get("ids", []).Length
        SetTimer(UA_Dock_OverflowMenu.Bind(entry["ids"]), -1)
    else if entry.Get("bubbleId", 0)
        SetTimer(UA_BC_Menu.Bind(entry["bubbleId"], 0, GetKeyState("Shift", "P")), -1)
    else if entry.Get("purpose", "") = "action" && UA_FP_IsShelfBubbleAction(entry.Get("item", 0))
        SetTimer(UA_FP_ShelfIconMenu, -1)
}

UA_Dock_Reposition(internal := false) {
    global UA_Floater_Gui
    if UA_DockState.Finalizing
        return
    if (UA_DockState.Building && !internal) || UA_DockState.Closing {
        UA_DockState.PendingReposition := true
        return
    }
    if !UA_DockState.Windows.Length || !IsObject(UA_Floater_Gui)
        return
    duck := UA_FL_WindowRect(UA_Floater_Gui.Hwnd)
    work := UA_FL_WorkAreaFor(UA_Floater_Gui.Hwnd)
    signature := duck["left"] ":" duck["top"] ":" duck["right"] ":" duck["bottom"]
        . ":" work["left"] ":" work["top"] ":" work["right"] ":" work["bottom"]
    if signature = UA_DockState.AnchorSignature
        return
    if UA_DockState.Layout = "radial" {
        size := UA_FH_Settings().Get("radialSize", 40)
        positions := UA_HD_RadialPositions(duck, work, UA_DockState.Windows.Length, size)
        if !IsObject(positions) {
            UA_DockState.Signature := ""
            for g in UA_DockState.Windows
                g.Hide()
            SetTimer(UA_Dock_Refresh.Bind(true), -1)
            return
        }
        for index, g in UA_DockState.Windows
            g.Move(positions[index]["x"], positions[index]["y"])
    } else {
        rect := UA_FL_WindowRect(UA_DockState.Gui.Hwnd)
        place := UA_FL_Place(duck, rect["right"] - rect["left"], rect["bottom"] - rect["top"], work)
        if IsObject(place) && place["maxW"] >= rect["right"] - rect["left"]
            && place["maxH"] >= rect["bottom"] - rect["top"]
            UA_DockState.Gui.Move(place["x"], place["y"])
        else {
            UA_DockState.Signature := ""
            UA_DockState.Gui.Hide()
            SetTimer(UA_Dock_Refresh.Bind(true), -1)
            return
        }
    }
    UA_DockState.AnchorSignature := signature
    UA_WD_RequestFollow()
}

UA_Dock_FollowCharacter() {
    if UA_DockState.Windows.Length && !UA_DockState.FollowPending {
        UA_DockState.FollowPending := true
        SetTimer(UA_Dock_FollowTick, -16)
    }
}

UA_Dock_FollowTick() {
    UA_DockState.FollowPending := false
    UA_Dock_Reposition()
    UA_FB_Reflow(true)
}

UA_Dock_ProtectedRect(duck) {
    result := UA_Item_Clone(duck)
    for hwnd in UA_DockState.Hwnds {
        rect := UA_FL_WindowRect(hwnd)
        if IsObject(rect) && DllCall("IsWindowVisible", "Ptr", hwnd) {
            result["left"] := Min(result["left"], rect["left"])
            result["top"] := Min(result["top"], rect["top"])
            result["right"] := Max(result["right"], rect["right"])
            result["bottom"] := Max(result["bottom"], rect["bottom"])
        }
    }
    return result
}
