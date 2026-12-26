; Shared executable-item editor for Hot Corners, Floater, Surfaces and
; launcher actions. QAP/Pie retain their complete structure/rule editor but
; use UA_QI_SelectBuiltIn for selecting the very same action catalog.
UA_QI_Describe(item) {
    kind := item.Get("type", "ua_action")
    if kind = "ua_action" {
        action := UA_Action_Get(item.Get("action", ""))
        return IsObject(action) ? action.name : item.Get("action", "Unknown action")
    }
    if kind = "app_launch"
        return "Launch: " item.Get("target", "")
    if kind = "app_switch"
        return "Switch: " item.Get("target", "")
    if kind = "app_open"
        return "Launch or switch: " item.Get("target", "")
    if kind = "shortcut"
        return "Send shortcut: " item.Get("keys", "")
    if kind = "send"
        return "Background send: " item.Get("keys", "")
    return item.Get("label", kind)
}

; Pure item editor commit function. Preserves unrelated properties such as
; context rules, icons, confirmation and enabled state on round-trip edits.
UA_QI_BuildCandidate(original, kind, label, actionKey, content) {
    candidate := UA_Item_Clone(original)
    previousType := candidate.Get("type", "")
    candidate["type"] := kind
    candidate["label"] := Trim(label)
    for property in ["action", "target", "keys", "text", "provider", "function"]
        if candidate.Has(property)
            candidate.Delete(property)
    if previousType != kind && kind != "run" && kind != "command" {
        for property in ["args", "workingDir", "passContext"]
            if candidate.Has(property)
                candidate.Delete(property)
    }
    if kind = "ua_action"
        candidate["action"] := actionKey
    else
        candidate[UA_Item_ValueKey(kind)] := kind = "text" ? content : Trim(content)
    if candidate["label"] = ""
        candidate["label"] := UA_QI_Describe(candidate)
    UA_Items_Validate([candidate])
    return candidate
}

UA_QI_Edit(original, onSave, ownerHwnd := 0, onClose := 0) {
    item := UA_Item_Clone(original)
    kinds := ["ua_action", "app_launch", "app_switch", "app_open", "shortcut", "text", "send", "run", "command"]
    kindLabels := ["Unified Assist action", "Launch application", "Switch to application", "Launch or switch",
        "Send keyboard shortcut", "Type literal text", "Legacy send keys / text", "Run program / path", "Advanced command"]
    g := Gui(ownerHwnd ? "+Owner" ownerHwnd : "", "Configure quick action")
    Theme.ApplyWindow(g)
    g.SetFont("s9", "Segoe UI")
    g.MarginX := 16, g.MarginY := 16
    inputStyle := " c" Theme.Get("TextPrimary") " Background" Theme.Get("Input")
    g.AddText("x16 y16 w512 h20", "Action type")
    kind := g.AddDropDownList("x16 y39 w512" inputStyle, kindLabels)
    for i, name in kinds
        if item.Get("type", "ua_action") = name
            kind.Choose(i)
    if kind.Value = 0
        kind.Choose(1)
    g.AddText("x16 y77 w512 h20", "Label")
    label := g.AddEdit("x16 y100 w512 h26" inputStyle, item.Get("label", ""))
    g.AddText("x16 y139 w512 h20", "Built-in action")
    selectedActionKey := item.Get("action", "shelf_show")
    actionEntry := UA_Action_Get(selectedActionKey)
    actionName := IsObject(actionEntry) ? actionEntry.name : selectedActionKey
    actionDisplay := g.AddEdit("x16 y162 w365 h26 ReadOnly" inputStyle, actionName)
    chooseAction := g.AddButton("x390 y162 w138 h27", "Choose action...")
    chooseAction.OnEvent("Click", (*) => UA_QI_SelectBuiltIn(SelectAction, g.Hwnd, selectedActionKey))
    g.AddText("x16 y202 w512 h20", "Executable / path / shortcut / text")
    target := g.AddEdit("x16 y225 w512 h28" inputStyle, item.Get("target", item.Get("keys", item.Get("text", ""))))
    browse := g.AddButton("x16 y265 w128 h28", "Browse EXE...")
    browse.OnEvent("Click", (*) => UA_QI_BrowseExe(target))
    running := g.AddButton("x154 y265 w148 h28", "Running apps...")
    running.OnEvent("Click", (*) => UA_QI_PickRunning((path) => (target.Value := path), g.Hwnd))
    recordButton := g.AddButton("x16 y265 w160 h28", "Record keys...")
    recordButton.OnEvent("Click", (*) => UA_KeyRecorder_Show(g, "send", target.Value, (recordedValue) => (target.Value := recordedValue)))
    status := g.AddText("x16 y307 w512 h42", "Use executable paths for reliable launch/switch; send keys in AHK syntax.")
    kind.OnEvent("Change", (*) => Refresh())
    g.AddButton("x16 y365 w128 h30 Default", "Save action").OnEvent("Click", (*) => Save())
    g.AddButton("x154 y365 w95 h30", "Cancel").OnEvent("Click", (*) => CloseEditor())
    g.OnEvent("Close", (*) => CloseEditor())
    g.OnEvent("Escape", (*) => CloseEditor())
    Refresh()
    g.Show("w544 h414")
    Theme.ApplyControls(g)

    Refresh() {
        builtin := kinds[kind.Value] = "ua_action"
        actionDisplay.Enabled := builtin
        chooseAction.Enabled := builtin
        target.Enabled := !builtin
        canBrowse := InStr("|app_launch|app_switch|app_open|run|", "|" kinds[kind.Value] "|") > 0
        browse.Visible := canBrowse
        running.Visible := canBrowse
        browse.Enabled := canBrowse
        running.Enabled := canBrowse
        recordButton.Visible := kinds[kind.Value] = "shortcut"
        recordButton.Enabled := recordButton.Visible
    }
    SelectAction(key, name) {
        selectedActionKey := key
        actionDisplay.Value := name
        if label.Value = "" || label.Value = actionName
            label.Value := name
        actionName := name
    }
    Save() {
        try {
            choice := kinds[kind.Value]
            candidate := UA_QI_BuildCandidate(item, choice, label.Value,
                selectedActionKey, target.Value)
            onSave.Call(candidate)
            CloseEditor()
        } catch as err
            status.Text := err.Message
    }
    CloseEditor() {
        UA_KeyRecorder_CancelOwner(g.Hwnd)
        g.Destroy()
        if IsObject(onClose)
            onClose.Call()
    }
}

; One searchable built-in action picker shared by QAP, Pie Menu, Floater
; and Hot Corners. Only the selected key is committed through the caller's
; callback: Cancel never mutates an item or any running configuration.
UA_QI_SelectBuiltIn(onChoose, ownerHwnd := 0, selectedKey := "") {
    g := Gui(ownerHwnd ? "+Owner" ownerHwnd " +ToolWindow" : "+ToolWindow",
        "Choose Unified Assist action")
    Theme.ApplyWindow(g)
    g.MarginX := 12, g.MarginY := 12
    g.SetFont("s9", "Segoe UI")
    g.AddText("w635", "Search by action, module, or context. Disabled modules are shown but cannot execute until enabled.")
    search := g.AddEdit("w635")
    list := g.AddListView("w635 h325 -Multi", ["Action", "Module", "Context", "Status"])
    list.ModifyCol(1, 280), list.ModifyCol(2, 154)
    list.ModifyCol(3, 105), list.ModifyCol(4, 80)
    status := g.AddText("xm y+8 w635", "Select an action.")
    g.AddButton("xm y+8 w112 Default", "Select").OnEvent("Click", (*) => Pick())
    g.AddButton("x+8 w95", "Cancel").OnEvent("Click", (*) => g.Destroy())
    g.OnEvent("Close", (*) => g.Destroy())
    list.OnEvent("DoubleClick", (*) => Pick())
    search.OnEvent("Change", (*) => Refresh())
    rows := []
    Refresh()
    g.Show("w665")
    Theme.ApplyControls(g)
    search.Focus()

    Refresh() {
        rows := UA_Action_ListForPicker(search.Value)
        list.Delete()
        selectedRow := 0
        for index, entry in rows {
            list.Add("", entry["name"], entry["owner"], entry["context"],
                entry["available"] ? "Enabled" : "Disabled")
            if selectedKey != "" && entry["key"] = selectedKey
                selectedRow := index
        }
        if selectedRow
            list.Modify(selectedRow, "Select Focus Vis")
        status.Text := rows.Length " action(s) available for selection."
    }
    Pick() {
        row := list.GetNext()
        if !row || row > rows.Length {
            status.Text := "Select an action from the list."
            return
        }
        entry := rows[row]
        onChoose.Call(entry["key"], entry["name"])
        g.Destroy()
    }
}

UA_QI_BrowseExe(control) {
    picked := FileSelect(1, , "Choose application", "Executables (*.exe)")
    if picked != ""
        control.Value := picked
}

UA_QI_PickRunning(onChoose, ownerHwnd := 0) {
    windows := [], unique := Map()
    for hwnd in WinGetList() {
        try {
            if !DllCall("IsWindowVisible", "Ptr", hwnd)
                continue
            title := WinGetTitle("ahk_id " hwnd)
            path := WinGetProcessPath("ahk_id " hwnd)
            if title = "" || path = "" || unique.Has(StrLower(path))
                continue
            unique[StrLower(path)] := true
            windows.Push(Map("path", path, "title", title))
        }
    }
    g := Gui(ownerHwnd ? "+Owner" ownerHwnd " +ToolWindow" : "+ToolWindow", "Select running application")
    Theme.ApplyWindow(g)
    g.SetFont("s9", "Segoe UI")
    list := g.AddListView("w680 h310", ["Application", "Window"])
    for entry in windows {
        SplitPath(entry["path"], &name)
        list.Add("", name, entry["title"])
    }
    list.ModifyCol(1, 180), list.ModifyCol(2, 480)
    g.AddButton("w100 Default", "Select").OnEvent("Click", (*) => Pick())
    g.AddButton("x+10 w100", "Cancel").OnEvent("Click", (*) => g.Destroy())
    list.OnEvent("DoubleClick", (*) => Pick())
    g.OnEvent("Close", (*) => g.Destroy())
    g.Show()
    Theme.ApplyControls(g)
    Pick() {
        row := list.GetNext()
        if row && row <= windows.Length {
            onChoose.Call(windows[row]["path"])
            g.Destroy()
        }
    }
}
