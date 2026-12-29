;=======================================================================
; QAP CONTEXT PANEL
; Always-visible, non-activating panel that renders one QAP menu
; (Default or a named menu) against the current foreground context.
; Content, per-context rules and editing stay owned by QAP: the panel
; reuses UA_QAP_MenuById, UA_Context_Matches, UA_QAP_BuildMenu and the
; shared item dispatcher. It introduces no second action registry.
; Presentation state (visibility, source menu, layout, position) lives
; in QAPPanel.json so panel writes never conflict with QAP.json edits.
;=======================================================================

global UA_QAP_PanelGui := 0
global UA_QAP_PanelCfg := Map()
global UA_QAP_PanelCfgFile := ""
global UA_QAP_PanelControls := Map()
global UA_QAP_PanelBtnPool := []
global UA_QAP_PanelTextPool := []
global UA_QAP_PanelRowByHwnd := Map()
global UA_QAP_PanelTooltips := Map()
global UA_QAP_PanelRows := []
global UA_QAP_PanelContext := 0
global UA_QAP_PanelMenu := 0
global UA_QAP_PanelPendingHwnd := 0
global UA_QAP_PanelOwnPid := DllCall("GetCurrentProcessId", "UInt")
global UA_QAP_PanelWidth := 272

UA_QAP_PanelDefaultCfg() {
    return Map("version", 1, "visible", false, "menuId", "", "mode", "buttons",
        "x", -1, "y", -1, "maxRows", 12)
}

UA_QAP_PanelValidateCfg(cfg) {
    if !(cfg is Map) || cfg.Get("version", 0) != 1
        throw ValueError("Unsupported QAP panel configuration version.")
    if !InStr("|buttons|list|", "|" cfg.Get("mode", "buttons") "|")
        throw ValueError("QAP panel mode must be buttons or list.")
    menuId := cfg.Get("menuId", "")
    if menuId != "" && !RegExMatch(menuId, "^[a-z][a-z0-9_-]{0,49}$")
        throw ValueError("QAP panel menuId must match a named menu id.")
    maxRows := cfg.Get("maxRows", 12)
    if !IsInteger(maxRows) || maxRows < 3 || maxRows > 40
        throw ValueError("QAP panel maxRows must be an integer from 3 to 40.")
    for key in ["x", "y"]
        if !IsInteger(cfg.Get(key, -1))
            throw ValueError("QAP panel " key " must be an integer.")
}

UA_QAP_PanelLoadCfg() {
    global UA_QAP_PanelCfg, UA_QAP_PanelCfgFile
    UA_QAP_PanelCfg := UA_QAP_PanelDefaultCfg()
    try {
        if FileExist(UA_QAP_PanelCfgFile) {
            parsed := Json.parse(FileRead(UA_QAP_PanelCfgFile, "UTF-8"), false, true)
            UA_QAP_PanelValidateCfg(parsed)
            for key, value in parsed
                UA_QAP_PanelCfg[key] := value
        }
    } catch as err {
        UA_Diag_Record("Quick Access Popup", "Load context panel settings", err)
    }
}

UA_QAP_PanelSaveCfg() {
    global UA_QAP_PanelCfg, UA_QAP_PanelCfgFile
    try UA_Config_Write(UA_QAP_PanelCfgFile, UA_QAP_PanelCfg)
    catch as err
        UA_Diag_Record("Quick Access Popup", "Save context panel settings", err)
}

;--- Pure collection logic ---------------------------------------------
; Rows: {kind:"item", label, item, reason} executable entry (reason != ""
; disables it), {kind:"group", label, rows} flattened small submenu,
; {kind:"submenu", label, item} button opening the native QAP submenu,
; {kind:"more"} overflow button opening the full native menu.
; Hybrid rule: a submenu whose visible children are all executable leaves
; (at most six) is inlined as a group; anything deeper or larger stays a
; single button. Providers expand through the existing QAP provider path.

UA_QAP_PanelCollect(items, context, maxRows := 12) {
    rows := []
    UA_QAP_PanelWalk(items, context, rows, 0)
    capped := [], used := 0, overflow := false
    for row in rows {
        cost := row["kind"] = "group" ? 1 + row["rows"].Length : 1
        if used + cost > maxRows {
            overflow := true
            break
        }
        capped.Push(row), used += cost
    }
    if overflow
        capped.Push(Map("kind", "more"))
    return capped
}

UA_QAP_PanelWalk(items, context, rows, depth) {
    for item in items {
        if !item.Get("enabled", true) || !UA_Context_Matches(item.Get("when", 0), context)
            continue
        kind := StrLower(item.Get("type", ""))
        if kind = "separator"
            continue
        if kind = "provider" && depth = 0 {
            for entry in UA_QAP_GetProviderItems(item, context)
                UA_QAP_PanelWalk([entry], context, rows, depth + 1)
            continue
        }
        if kind = "submenu" {
            UA_QAP_PanelAddSubmenu(item, context, rows)
            continue
        }
        if kind = "provider"
            continue
        rows.Push(UA_QAP_PanelItemRow(item, context))
    }
}

UA_QAP_PanelAddSubmenu(item, context, rows) {
    if !item.Get("items", []).Length
        return
    children := [], flat := true
    for child in item["items"] {
        if !child.Get("enabled", true) || !UA_Context_Matches(child.Get("when", 0), context)
            continue
        childKind := StrLower(child.Get("type", ""))
        if childKind = "separator"
            continue
        if childKind = "submenu" || childKind = "provider" {
            flat := false
            break
        }
        children.Push(UA_QAP_PanelItemRow(child, context))
    }
    if flat && !children.Length
        return
    if flat && children.Length <= 6
        rows.Push(Map("kind", "group", "label", item.Get("label", "Group"), "rows", children))
    else
        rows.Push(Map("kind", "submenu", "label", item.Get("label", "Submenu"), "item", item))
}

UA_QAP_PanelItemRow(item, context) {
    label := item.Get("label", "")
    if label = ""
        label := item.Get("action", item.Get("target", item.Get("provider", "Item")))
    return Map("kind", "item", "label", label, "item", item, "reason", UA_Item_Reason(item, context))
}

UA_QAP_PanelResolveMenu(config, menuId) {
    if menuId != "" {
        named := UA_QAP_MenuById(config, menuId)
        if IsObject(named)
            return named
    }
    return UA_QAP_MenuById(config, "")
}

;--- Context ------------------------------------------------------------

UA_QAP_PanelContextFor(hwnd) {
    global UA_QAP_PanelOwnPid, UA_Provider_MRUWindows
    if !hwnd
        hwnd := WinExist("A")
    if hwnd {
        pid := 0
        try pid := WinGetPID("ahk_id " hwnd)
        if pid = UA_QAP_PanelOwnPid {
            ; Our own editor/dialog took focus: keep the last external app.
            hwnd := 0
            if IsSet(UA_Provider_MRUWindows) {
                for candidate in UA_Provider_MRUWindows {
                    if !WinExist("ahk_id " candidate)
                        continue
                    candidatePid := 0
                    try candidatePid := WinGetPID("ahk_id " candidate)
                    if candidatePid && candidatePid != UA_QAP_PanelOwnPid {
                        hwnd := candidate
                        break
                    }
                }
            }
        }
    }
    return UA_Context_Capture("panel", hwnd)
}

UA_QAP_PanelOnForeground(hwnd) {
    global UA_QAP_PanelPendingHwnd, UA_QAP_PanelGui, UA_QAP_PanelCfg
    if !IsObject(UA_QAP_PanelGui) || !UA_QAP_PanelCfg.Get("visible", false)
        return
    UA_QAP_PanelPendingHwnd := hwnd
    ; One shared timer coalesces rapid app switches into a single rebuild.
    SetTimer(UA_QAP_PanelApplyPending, -80)
}

UA_QAP_PanelApplyPending() {
    global UA_QAP_PanelPendingHwnd
    hwnd := UA_QAP_PanelPendingHwnd
    UA_QAP_PanelPendingHwnd := 0
    UA_QAP_PanelRefresh(hwnd)
}

;--- Lifecycle ----------------------------------------------------------

UA_QAP_PanelInit() {
    global UA_QAP_PanelCfgFile
    UA_QAP_PanelCfgFile := UA_GetConfigPath("QAPPanel.json")
    UA_QAP_PanelLoadCfg()
    if UA_QAP_PanelCfg.Get("visible", false) && UA_ModuleEnabled("Quick Access Popup")
        UA_QAP_PanelShow()
}

UA_QAP_PanelToggle(*) {
    global UA_QAP_PanelGui, UA_QAP_PanelCfg
    if !UA_ModuleEnabled("Quick Access Popup")
        return UA_QAP_Notify("Quick Access Popup is disabled. Enable it from Tray > Modules.")
    if UA_QAP_PanelCfg.Get("visible", false) && IsObject(UA_QAP_PanelGui)
        UA_QAP_PanelHide()
    else
        UA_QAP_PanelShow()
}

UA_QAP_PanelShow() {
    global UA_QAP_PanelGui, UA_QAP_PanelCfg
    UA_QAP_PanelEnsureGui()
    UA_QAP_PanelCfg["visible"] := true
    UA_QAP_PanelRefresh()
    UA_QAP_PanelGui.Show("NoActivate")
    UA_QAP_PanelSaveCfg()
}

UA_QAP_PanelHide(*) {
    global UA_QAP_PanelGui, UA_QAP_PanelCfg
    if IsObject(UA_QAP_PanelGui)
        UA_QAP_PanelGui.Hide()
    UA_QAP_PanelCfg["visible"] := false
    ToolTip()
    UA_QAP_PanelSaveCfg()
}

UA_QAP_PanelShutdown() {
    global UA_QAP_PanelGui, UA_QAP_PanelBtnPool, UA_QAP_PanelTextPool, UA_QAP_PanelRowByHwnd
    global UA_QAP_PanelTooltips, UA_QAP_PanelMenu, UA_QAP_PanelContext, UA_QAP_PanelControls
    OnMessage(0x201, UA_QAP_PanelLButtonDown, 0)
    OnMessage(0x200, UA_QAP_PanelMouseMove, 0)
    OnMessage(0x232, UA_QAP_PanelExitSizeMove, 0)
    if IsObject(UA_QAP_PanelGui)
        UA_QAP_PanelGui.Destroy()
    UA_QAP_PanelGui := 0
    UA_QAP_PanelBtnPool := [], UA_QAP_PanelTextPool := [], UA_QAP_PanelRowByHwnd := Map()
    UA_QAP_PanelTooltips := Map(), UA_QAP_PanelControls := Map()
    UA_QAP_PanelMenu := 0, UA_QAP_PanelContext := 0
}

UA_QAP_PanelEnsureGui() {
    global UA_QAP_PanelGui, UA_QAP_PanelControls, UA_QAP_PanelWidth
    if IsObject(UA_QAP_PanelGui)
        return UA_QAP_PanelGui
    w := UA_QAP_PanelWidth
    g := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000", "QAP Context Panel")
    Theme.ApplyWindow(g)
    g.SetFont("s9")
    g.MarginX := 0, g.MarginY := 0
    UA_QAP_PanelControls["title"] := g.AddText("x8 y7 w" (w - 92) " h20 +0x100", "Default")
    UA_QAP_PanelControls["mode"] := g.AddButton("x" (w - 80) " y4 w54 h22", "▦ Grid")
    UA_QAP_PanelControls["close"] := g.AddButton("x" (w - 24) " y4 w20 h22", "×")
    UA_QAP_PanelControls["mode"].OnEvent("Click", (*) => UA_QAP_PanelCycleMode())
    UA_QAP_PanelControls["close"].OnEvent("Click", (*) => UA_QAP_PanelHide())
    g.OnEvent("ContextMenu", UA_QAP_PanelOptions)
    OnMessage(0x201, UA_QAP_PanelLButtonDown)
    OnMessage(0x200, UA_QAP_PanelMouseMove)
    OnMessage(0x232, UA_QAP_PanelExitSizeMove)
    Theme.ApplyControls(g)
    UA_QAP_PanelGui := g
    return g
}

;--- Refresh and rendering ----------------------------------------------

UA_QAP_PanelRefresh(hwnd := 0) {
    global UA_QAP_PanelGui, UA_QAP_PanelCfg, UA_QAP_PanelContext, UA_QAP_Config
    if !IsObject(UA_QAP_PanelGui) || !UA_QAP_PanelCfg.Get("visible", false)
        return
    if !UA_ModuleEnabled("Quick Access Popup")
        return
    UA_QAP_PanelContext := UA_QAP_PanelContextFor(hwnd)
    menuId := UA_QAP_PanelCfg.Get("menuId", "")
    if menuId != "" && !IsObject(UA_QAP_MenuById(UA_QAP_Config, menuId)) {
        UA_QAP_PanelCfg["menuId"] := ""
        UA_QAP_PanelSaveCfg()
    }
    sourceMenu := UA_QAP_PanelResolveMenu(UA_QAP_Config, UA_QAP_PanelCfg.Get("menuId", ""))
    rows := UA_QAP_PanelCollect(sourceMenu.Get("items", []), UA_QAP_PanelContext, UA_QAP_PanelCfg.Get("maxRows", 12))
    UA_QAP_PanelRender(rows, sourceMenu)
}

UA_QAP_PanelRender(rows, sourceMenu) {
    global UA_QAP_PanelGui, UA_QAP_PanelCfg, UA_QAP_PanelControls, UA_QAP_PanelContext
    global UA_QAP_PanelBtnPool, UA_QAP_PanelTextPool, UA_QAP_PanelRowByHwnd
    global UA_QAP_PanelTooltips, UA_QAP_PanelRows, UA_QAP_PanelWidth
    g := UA_QAP_PanelGui
    UA_QAP_PanelRows := rows
    DllCall("SendMessage", "Ptr", g.Hwnd, "UInt", 0x000B, "Ptr", 0, "Ptr", 0)
    try {
        ; AHK 2.0 controls have no Destroy(); pooled controls are reused and
        ; the surplus hidden, so context rebuilds never leak windows.
        for btn in UA_QAP_PanelBtnPool
            btn.Visible := false
        for txt in UA_QAP_PanelTextPool
            txt.Visible := false
        UA_QAP_PanelTooltips := Map(), UA_QAP_PanelRowByHwnd := Map()
        btnIndex := 0, textIndex := 0
        mode := UA_QAP_PanelCfg.Get("mode", "buttons")
        y := 32
        if mode = "list" {
            for row in rows {
                if row["kind"] = "group" {
                    UA_QAP_PanelNextText(&textIndex, row["label"], 8, y, 256)
                    y += 20
                    for child in row["rows"] {
                        UA_QAP_PanelNextBtn(&btnIndex, UA_QAP_PanelEllipsis(child["label"], 34), 16, y, 248, 26, child)
                        y += 29
                    }
                } else {
                    if row["kind"] = "more"
                        label := "More…"
                    else if row["kind"] = "submenu"
                        label := "▸ " UA_QAP_PanelEllipsis(row["label"], 32)
                    else
                        label := UA_QAP_PanelEllipsis(row["label"], 34)
                    UA_QAP_PanelNextBtn(&btnIndex, label, 8, y, 256, 26, row)
                    y += 29
                }
            }
        } else {
            col := 0
            for row in rows {
                if row["kind"] = "group" {
                    if col {
                        col := 0, y += 34
                    }
                    UA_QAP_PanelNextText(&textIndex, row["label"], 8, y, 256)
                    y += 20
                    for child in row["rows"] {
                        UA_QAP_PanelNextBtn(&btnIndex, UA_QAP_PanelEllipsis(child["label"], 16), col ? 139 : 8, y, 125, 30, child)
                        if col {
                            col := 0, y += 34
                        } else
                            col := 1
                    }
                    if col {
                        col := 0, y += 34
                    }
                } else {
                    if row["kind"] = "more"
                        label := "More…"
                    else if row["kind"] = "submenu"
                        label := "▸ " UA_QAP_PanelEllipsis(row["label"], 14)
                    else
                        label := UA_QAP_PanelEllipsis(row["label"], 16)
                    UA_QAP_PanelNextBtn(&btnIndex, label, col ? 139 : 8, y, 125, 30, row)
                    if col {
                        col := 0, y += 34
                    } else
                        col := 1
                }
            }
            if col
                y += 34
        }
        if !rows.Length {
            UA_QAP_PanelNextText(&textIndex, "(No items for this context)", 8, y, 256)
            y += 22
        }
        height := y + 8
        exe := UA_QAP_PanelContext.Get("exe", "")
        titleText := UA_QAP_PanelEllipsis(sourceMenu.Get("label", "Default"), 16)
        if exe != ""
            titleText .= " · " SubStr(exe, 1, 18)
        UA_QAP_PanelControls["title"].Text := titleText
        UA_QAP_PanelControls["mode"].Text := mode = "buttons" ? "▦ Grid" : "☰ List"
        w := UA_QAP_PanelWidth
        x := UA_QAP_PanelCfg.Get("x", -1), posY := UA_QAP_PanelCfg.Get("y", -1)
        if x = -1 || posY = -1 {
            MonitorGetWorkArea(, &workLeft, &workTop, &workRight, &workBottom)
            x := workRight - w - 24, posY := workTop + 96
        }
        clamped := UA_QAP_PanelClamp(x, posY, w, height)
        g.Move(clamped[1], clamped[2], w, height)
        Theme.ApplyControls(g)
    } finally {
        DllCall("SendMessage", "Ptr", g.Hwnd, "UInt", 0x000B, "Ptr", 1, "Ptr", 0)
        DllCall("RedrawWindow", "Ptr", g.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0181)
    }
}

UA_QAP_PanelNextBtn(&index, label, x, y, w, h, row) {
    global UA_QAP_PanelGui, UA_QAP_PanelBtnPool, UA_QAP_PanelTooltips, UA_QAP_PanelRowByHwnd
    index += 1
    if index <= UA_QAP_PanelBtnPool.Length
        btn := UA_QAP_PanelBtnPool[index]
    else {
        btn := UA_QAP_PanelGui.AddButton("", label)
        btn.OnEvent("Click", UA_QAP_PanelPoolClick)
        UA_QAP_PanelBtnPool.Push(btn)
    }
    btn.Text := label
    btn.Move(x, y, w, h)
    btn.Enabled := row.Get("reason", "") = ""
    btn.Visible := true
    btn.Redraw()
    UA_QAP_PanelRowByHwnd[btn.Hwnd] := row
    tip := row.Get("reason", "")
    if tip = "" && StrLen(row.Get("label", "")) > StrLen(label)
        tip := row["label"]
    if tip != ""
        UA_QAP_PanelTooltips[btn.Hwnd] := tip
    return btn
}

UA_QAP_PanelNextText(&index, label, x, y, w) {
    global UA_QAP_PanelGui, UA_QAP_PanelTextPool
    index += 1
    if index <= UA_QAP_PanelTextPool.Length
        ctrl := UA_QAP_PanelTextPool[index]
    else {
        ctrl := UA_QAP_PanelGui.AddText("c" Theme.Get("TextMuted") " BackgroundTrans", label)
        UA_QAP_PanelTextPool.Push(ctrl)
    }
    ctrl.Text := label
    ctrl.Move(x, y, w, 18)
    ctrl.Visible := true
    ctrl.Redraw()
    return ctrl
}

; Pool controls keep one permanent click handler; the current row is looked
; up by HWND so rebinding on every context refresh is unnecessary.
UA_QAP_PanelPoolClick(ctrl, *) {
    global UA_QAP_PanelRowByHwnd
    row := UA_QAP_PanelRowByHwnd.Get(ctrl.Hwnd, 0)
    if IsObject(row)
        UA_QAP_PanelRowClick(row)
}

UA_QAP_PanelEllipsis(text, maxChars) {
    return StrLen(text) > maxChars ? SubStr(text, 1, maxChars - 1) "…" : text
}

UA_QAP_PanelClamp(x, y, w, h) {
    monitor := 1
    loop MonitorGetCount() {
        MonitorGet(A_Index, &left, &top, &right, &bottom)
        if x + w // 2 >= left && x + w // 2 < right && y + h // 2 >= top && y + h // 2 < bottom {
            monitor := A_Index
            break
        }
    }
    MonitorGetWorkArea(monitor, &workLeft, &workTop, &workRight, &workBottom)
    return [Max(workLeft, Min(x, workRight - w)), Max(workTop, Min(y, workBottom - h))]
}

;--- Interaction ---------------------------------------------------------

UA_QAP_PanelRowClick(row, *) {
    global UA_QAP_PanelContext
    if row["kind"] = "item" {
        if row.Get("reason", "") != ""
            return
        item := UA_Item_Clone(row["item"]), context := UA_Item_Clone(UA_QAP_PanelContext)
        SetTimer(() => UA_Item_Invoke(item, context, "QAP Panel"), -25)
    } else if row["kind"] = "submenu"
        SetTimer(UA_QAP_PanelOpenNative.Bind(row["item"]), -25)
    else if row["kind"] = "more"
        SetTimer(UA_QAP_PanelOpenNative.Bind(0), -25)
}

UA_QAP_PanelOpenNative(item, *) {
    global UA_QAP_PanelMenu, UA_QAP_PanelContext, UA_QAP_Config, UA_QAP_PanelCfg
    context := UA_Item_Clone(UA_QAP_PanelContext)
    popup := Menu()
    if IsObject(item)
        added := UA_QAP_BuildMenu(popup, item.Get("items", []), context)
    else {
        sourceMenu := UA_QAP_PanelResolveMenu(UA_QAP_Config, UA_QAP_PanelCfg.Get("menuId", ""))
        added := UA_QAP_BuildMenu(popup, sourceMenu.Get("items", []), context)
    }
    if !added
        popup.Add("(No items for this context)", (*) => 0)
    UA_QAP_PanelMenu := popup
    try popup.Show()
}

UA_QAP_PanelCycleMode() {
    global UA_QAP_PanelCfg
    UA_QAP_PanelCfg["mode"] := UA_QAP_PanelCfg.Get("mode", "buttons") = "buttons" ? "list" : "buttons"
    UA_QAP_PanelSaveCfg()
    UA_QAP_PanelRefresh()
}

UA_QAP_PanelSelectMenu(id, *) {
    global UA_QAP_PanelCfg
    UA_QAP_PanelCfg["menuId"] := id
    UA_QAP_PanelSaveCfg()
    UA_QAP_PanelRefresh()
}

UA_QAP_PanelResetPosition(*) {
    global UA_QAP_PanelCfg
    UA_QAP_PanelCfg["x"] := -1, UA_QAP_PanelCfg["y"] := -1
    UA_QAP_PanelSaveCfg()
    UA_QAP_PanelRefresh()
}

UA_QAP_PanelOptions(*) {
    global UA_QAP_PanelCfg, UA_QAP_Config
    options := Menu(), menus := Menu()
    currentId := UA_QAP_PanelCfg.Get("menuId", "")
    menus.Add("Default (context-aware)", UA_QAP_PanelSelectMenu.Bind(""))
    if currentId = ""
        menus.Check("Default (context-aware)")
    seen := Map("default (context-aware)", true)
    for named in UA_QAP_Config.Get("menus", []) {
        label := named["label"], suffix := 2
        while seen.Has(StrLower(label))
            label := named["label"] " (" suffix++ ")"
        seen[StrLower(label)] := true
        menus.Add(label, UA_QAP_PanelSelectMenu.Bind(named["id"]))
        if named["id"] = currentId
            menus.Check(label)
    }
    options.Add("Source menu", menus)
    options.Add(UA_QAP_PanelCfg.Get("mode", "buttons") = "buttons" ? "Switch to list" : "Switch to grid",
        (*) => UA_QAP_PanelCycleMode())
    options.Add("Edit QAP...", (*) => UA_QAP_ShowEditor())
    options.Add("Reset position", UA_QAP_PanelResetPosition)
    options.Show()
}

; Drag by the header/background; buttons keep their own click handling.
UA_QAP_PanelLButtonDown(wParam, lParam, msg, hwnd) {
    global UA_QAP_PanelGui
    if IsObject(UA_QAP_PanelGui) && hwnd = UA_QAP_PanelGui.Hwnd
        PostMessage(0xA1, 2, , , "ahk_id " hwnd)
}

UA_QAP_PanelExitSizeMove(wParam, lParam, msg, hwnd) {
    global UA_QAP_PanelGui, UA_QAP_PanelCfg
    if !IsObject(UA_QAP_PanelGui) || hwnd != UA_QAP_PanelGui.Hwnd || !UA_QAP_PanelCfg.Get("visible", false)
        return
    WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
    clamped := UA_QAP_PanelClamp(x, y, w, h)
    if clamped[1] != x || clamped[2] != y
        UA_QAP_PanelGui.Move(clamped[1], clamped[2])
    UA_QAP_PanelCfg["x"] := clamped[1], UA_QAP_PanelCfg["y"] := clamped[2]
    UA_QAP_PanelSaveCfg()
}

UA_QAP_PanelMouseMove(wParam, lParam, msg, hwnd) {
    global UA_QAP_PanelGui, UA_QAP_PanelTooltips
    if !IsObject(UA_QAP_PanelGui) || hwnd != UA_QAP_PanelGui.Hwnd
        return
    MouseGetPos(, , , &ctrlHwnd, 2)
    tip := UA_QAP_PanelTooltips.Get(ctrlHwnd, "")
    ToolTip(tip)
    ; Auto-clear so a tooltip never lingers after the pointer leaves.
    if tip != ""
        SetTimer(UA_QAP_PanelClearTip, -2000)
}

UA_QAP_PanelClearTip() => ToolTip()
