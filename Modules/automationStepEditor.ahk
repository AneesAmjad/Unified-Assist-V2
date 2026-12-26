; Edit complete input gestures rather than individual down/up events.
; Applies only to the in-memory recording. Explicit Save persists it.
UA_Auto_EditRecording(*) {
    global UA_Auto_Last, UA_Auto_Gui
    if UA_Auto_Active() || !IsObject(UA_Auto_Last)
        return
    try {
        original := UA_Auto_Last
        target := original["target"]
        groups := UA_AR_Groups(UA_AR_Parse(original["events"], target["width"], target["height"]))
        g := Gui(IsObject(UA_Auto_Gui) ? "+Owner" UA_Auto_Gui.Hwnd : "", "Edit recording steps")
        Theme.ApplyWindow(g)
        g.MarginX := 12, g.MarginY := 10
        g.Add("Text", "w740", "Select multiple steps to remove them, or use Cleanup to filter an entire recording.")
        lv := g.Add("ListView", "w740 r12 Multi", ["#", "Action", "Application", "Delay (ms)", "Events"])
        lv.ModifyCol(1, 45), lv.ModifyCol(2, 280), lv.ModifyCol(3, 220), lv.ModifyCol(4, 100), lv.ModifyCol(5, 75)
        g.Add("Text",, "Delay before selected step (milliseconds)")
        delay := g.Add("Edit", "w100 Number")
        g.Add("Button", "x+6 w100", "Set delay").OnEvent("Click", (*) => UA_Auto_EditChange("delay", groups, lv, delay))
        g.Add("Button", "x+6 w100", "Remove").OnEvent("Click", (*) => UA_Auto_EditChange("remove", groups, lv, delay))
        g.Add("Button", "x+6 w100", "Move up").OnEvent("Click", (*) => UA_Auto_EditChange("up", groups, lv, delay))
        g.Add("Button", "x+6 w100", "Move down").OnEvent("Click", (*) => UA_Auto_EditChange("down", groups, lv, delay))
        lv.OnEvent("ItemSelect", (ctrl,row,selected) => UA_Auto_EditSelect(groups,row,selected,delay))
        g.Add("Button", "xm y+10 w120", "Batch cleanup...").OnEvent("Click", (*) => UA_Auto_EditCleanup(g, groups, lv))
        g.Add("Button", "x+6 w120", "Smart cleanup...").OnEvent("Click", (*) => UA_Auto_EditSmart(g, groups, lv))
        g.Add("Button", "x+6 w100", "Reset draft").OnEvent("Click", (*) => UA_Auto_EditReset(original, groups, lv))
        g.Add("Text", "xm y+10 w740", "Changes apply to the last recording only. Save recording to keep a named copy.")
        g.Add("Button", "w120 Default", "Apply").OnEvent("Click", (*) => UA_Auto_EditApply(g, original, groups))
        g.Add("Button", "x+6 w100", "Cancel").OnEvent("Click", (*) => g.Destroy())
        g.OnEvent("Close", (*) => g.Destroy())
        UA_Auto_EditList(lv,groups)
        Theme.ApplyControls(g)
        g.Show()
    } catch as err {
        MsgBox(err.Message,"Automation",48)
    }
}

UA_Auto_EditLabel(group) {
    keys := Map(), label := "", drag := false, buttonKind := 0, anchor := false
    for p in group {
        if p[2] = "k" && p[5] {
            name := GetKeyName("vk" Format("{:02X}",p[3]) "sc" Format("{:03X}",p[4]))
            if name = ""
                name := "Key " p[3]
            if !keys.Has(name) {
                keys[name] := true
                label .= (label = "" ? "" : " + ") name
            }
        } else if p[2] = "b" && p[6] {
            buttonKind := p[5]
            anchor := p.Length >= 7 && p[7] != ""
        } else if p[2] = "m"
            drag := true
        else if p[2] = "w"
            label .= (label = "" ? "" : " + ") (p[5] ? "Horizontal scroll" : p[6] > 0 ? "Scroll up" : "Scroll down")
    }
    if buttonKind {
        names := ["Left","Right","Middle","X1","X2"]
        label .= (label = "" ? "" : " + ") names[buttonKind] (drag ? " drag" : " click") (anchor && !drag ? " (native target)" : "")
    }
    return label = "" ? "Input gesture" : label
}
UA_Auto_EditList(lv,groups) {
    lv.Delete()
    for idx, group in groups {
        apps := ""
        for name in UA_AR_GroupApps(group)
            apps .= (apps = "" ? "" : ", ") (name = "?" ? "Unknown" : name)
        lv.Add(,idx,UA_Auto_EditLabel(group),apps,idx = 1 ? 0 : group[1][1],group.Length)
    }
}
UA_Auto_EditSelect(groups,row,selected,delay) {
    if selected && row >= 1 && row <= groups.Length
        delay.Value := row = 1 ? 0 : groups[row][1][1]
}
UA_Auto_EditChange(operation,groups,lv,delay) {
    row := lv.GetNext()
    if !row || row > groups.Length
        return
    if operation = "remove" {
        rows := [], nextRow := 0
        while nextRow := lv.GetNext(nextRow)
            rows.Push(nextRow)
        loop rows.Length
            groups.RemoveAt(rows[rows.Length - A_Index + 1])
        row := Min(row,groups.Length)
    } else if lv.GetNext(row) {
        MsgBox("Select one step for reordering or changing its delay.","Automation",48)
        return
    } else if operation = "delay" {
        if !RegExMatch(delay.Value,"^\d{1,6}$") || delay.Value > 600000 {
            MsgBox("Enter a delay between 0 and 600000 ms.","Automation",48)
            return
        }
        groups[row][1][1] := row = 1 ? 0 : Integer(delay.Value)
    } else {
        other := operation = "up" ? row-1 : row+1
        if other < 1 || other > groups.Length
            return
        temp := groups[row], groups[row] := groups[other], groups[other] := temp, row := other
    }
    UA_Auto_EditList(lv,groups)
    if row {
        lv.Modify(row,"Select Focus Vis")
        UA_Auto_EditSelect(groups,row,true,delay)
    }
}
UA_Auto_EditApply(g,original,groups) {
    global UA_Auto_Last, UA_Auto_Status
    if UA_Auto_Active() || !IsObject(UA_Auto_Last) || ObjPtr(UA_Auto_Last) != ObjPtr(original) {
        MsgBox("The last recording changed. Reopen the editor.","Automation",48)
        return
    }
    if !groups.Length {
        MsgBox("Keep at least one complete step.","Automation",48)
        return
    }
    events := UA_AR_Flatten(groups)
    next := original.Clone(), next["events"] := UA_AR_Serialize(events)
    UA_Auto_Last := next
    UA_Auto_Status := "Edited recording · " events.Length " events. Save to retain changes."
    g.Destroy()
    UA_Auto_Refresh()
}


UA_Auto_EditReset(original, groups, lv) {
    if MsgBox("Discard all changes in this editor?", "Cleanup", "YesNo Default2") != "Yes"
        return
    target := original["target"]
    fresh := UA_AR_Groups(UA_AR_Parse(original["events"],target["width"],target["height"]))
    UA_Auto_EditReplaceGroups(groups, fresh, lv)
}

UA_Auto_EditReplaceGroups(groups, fresh, lv) {
    while groups.Length
        groups.Pop()
    for group in fresh
        groups.Push(group)
    UA_Auto_EditList(lv, groups)
}

UA_Auto_EditCleanup(owner, groups, lv) {
    g := Gui("+Owner" owner.Hwnd, "Batch cleanup")
    Theme.ApplyWindow(g)
    g.MarginX := 12, g.MarginY := 10
    g.Add("Text", "w440", "Remove gestures involving selected applications")
    names := [], seen := Map()
    for group in groups
        for name in UA_AR_GroupApps(group)
            if !seen.Has(name) {
                seen[name] := true
                names.Push(name)
            }
    if !names.Length {
        g.Destroy()
        return
    }
    choices := g.Add("ListBox", "w440 r5 Multi", names)
    g.Add("Text", "w440", "Keep interaction types")
    boxes := Map()
    for kind, labelText in Map("keyboard","Keyboard / chords","click","Mouse clicks","drag","Mouse drags","scroll","Scrolling")
        boxes[kind] := g.Add("CheckBox", "Checked w440", labelText)
    g.Add("Text", "w440", "Cap delay before each gesture (ms; blank = unchanged)")
    cap := g.Add("Edit", "w120 Number", "")
    g.Add("Text", "w440", "Mixed gestures are kept or removed as a whole. '?' means unknown or legacy application.")
    g.Add("Button", "w100 Default", "Apply").OnEvent("Click", (*) => UA_Auto_EditCleanupApply(g,groups,lv,names,choices,boxes,cap))
    g.Add("Button", "x+6 w100", "Cancel").OnEvent("Click", (*) => g.Destroy())
    Theme.ApplyControls(g)
    g.Show()
}

UA_Auto_EditCleanupApply(g,groups,lv,names,choices,boxes,cap) {
    if cap.Value != "" && (!RegExMatch(cap.Value,"^\d{1,6}$") || cap.Value > 600000) {
        MsgBox("Delay cap must be 0–600000 ms.", "Cleanup", 48)
        return
    }
    excluded := Map(), allowed := Map()
    selected := choices.Value
    if selected is Array
        for idx in selected
            excluded[names[idx]] := true
    for kind, box in boxes
        allowed[kind] := !!box.Value
    fresh := UA_AR_FilterGroups(groups, excluded, allowed)
    if !fresh.Length {
        MsgBox("Cleanup would remove every step. Nothing changed.", "Cleanup", 48)
        return
    }
    if cap.Value != ""
        for group in fresh
            group[1][1] := Min(group[1][1], Integer(cap.Value))
    UA_Auto_EditReplaceGroups(groups,fresh,lv)
    g.Destroy()
}


UA_Auto_EditSmart(owner, groups, lv) {
    if !groups.Length
        return
    g := Gui("+Owner" owner.Hwnd, "Smart cleanup")
    Theme.ApplyWindow(g)
    g.MarginX := 12, g.MarginY := 10
    g.Add("Text", "w450", "Shorten idle gaps without changing recorded actions.")
    profile := g.Add("DropDownList", "w450 Choose1", ["Smart (pointer travel)", "Fast (additional idle gaps)"])
    summary := g.Add("Text", "w450 h42", "")
    g.Add("Text", "w450", "Both modes preserve drag paths, held keys, chords and known application switches. Fast can trim legacy click gaps with unknown apps. Neither mode can tell whether an application was loading.")
    g.Add("Text", "w450", "Review the result and restore required waits if needed. Reset draft restores the original.")
    profile.OnEvent("Change", (*) => UA_Auto_EditSmartPreview(groups, profile, summary))
    g.Add("Button", "w110 Default", "Apply to draft").OnEvent("Click", (*) => UA_Auto_EditSmartApply(g,groups,lv,profile))
    g.Add("Button", "x+6 w100", "Cancel").OnEvent("Click", (*) => g.Destroy())
    UA_Auto_EditSmartPreview(groups,profile,summary)
    Theme.ApplyControls(g)
    g.Show()
}

UA_Auto_EditSmartPreview(groups, profile, summary) {
    result := UA_AR_Optimize(groups, profile.Value = 1 ? "smart" : "fast")
    summary.Text := UA_AR_TimingSummary(result)
}

UA_Auto_EditSmartApply(g, groups, lv, profile) {
    result := UA_AR_Optimize(groups, profile.Value = 1 ? "smart" : "fast")
    UA_Auto_EditReplaceGroups(groups, result["groups"], lv)
    g.Destroy()
}
