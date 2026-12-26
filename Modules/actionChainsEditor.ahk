; Action Chains editor: draft-based CRUD, step editing, keyboard and drag reorder.

global UA_Chain_Editor := 0
global UA_Chain_EditorC := Map()
global UA_Chain_EditorRows := []
global UA_Chain_EditorDraft := Map()
global UA_Chain_EditorSelected := ""
global UA_Chain_EditorDirty := false
global UA_Chain_EditorLoading := false
global UA_Chain_EditorStepList := 0
global UA_Chain_EditorStepListHwnd := 0
global UA_Chain_EditorStepRows := []
global UA_Chain_EditorStepIndex := 0
global UA_Chain_EditorDrag := 0
global UA_Chain_EditorNotifyCallback := 0
global UA_Chain_EditorContext := 0
global UA_Chain_CodeGui := 0
global UA_Chain_CodeC := Map()
global UA_Chain_CodeStep := 0
global UA_Chain_CodeApply := 0
global UA_Chain_CodeChainId := ""

UA_Chain_EditorChain() {
    global UA_Chain_EditorDraft, UA_Chain_EditorSelected
    return UA_Chain_EditorSelected != "" && UA_Chain_EditorDraft.Has(UA_Chain_EditorSelected)
        ? UA_Chain_EditorDraft[UA_Chain_EditorSelected] : 0
}

UA_Chain_NextEnabledStep(chain, index) {
    for nextIndex, step in chain["steps"]
        if nextIndex > index && step["enabled"]
            return step
    return 0
}

UA_Chain_EditorStatus(message) {
    global UA_Chain_EditorC
    if UA_Chain_EditorC.Has("Status")
        UA_Chain_EditorC["Status"].Value := message
}

UA_Chain_EditorUniqueName(base) {
    global UA_Chain_EditorDraft
    base := Trim(base)
    if base = ""
        base := "New chain"
    if StrLen(base) > 80
        base := SubStr(base, 1, 80)
    name := base, suffix := 2
    while true {
        exists := false
        for id, chain in UA_Chain_EditorDraft
            if StrLower(chain["name"]) = StrLower(name) {
                exists := true
                break
            }
        if !exists
            return name
        tail := " (" suffix ")"
        name := SubStr(base, 1, 80 - StrLen(tail)) tail
        suffix++
    }
}

UA_Chain_EditorUniqueChainId() {
    global UA_Chain_EditorDraft
    id := UA_Chain_NewId()
    while UA_Chain_EditorDraft.Has(id)
        id .= "_x"
    return id
}

UA_Chain_EditorUniqueStepId(steps) {
    id := UA_Chain_NewStepId()
    while true {
        used := false
        for step in steps
            if step["id"] = id {
                used := true
                break
            }
        if !used
            return id
        id .= "_x"
    }
}

UA_Chain_ShowEditor(*) {
    global UA_Chain_Editor, UA_Chain_EditorC, UA_Chain_EditorDraft, UA_Chain_EditorSelected
    global UA_Chain_EditorDirty, UA_Chain_EditorLoading, UA_Chain_EditorStepList, UA_Chain_EditorStepListHwnd
    global UA_Chain_EditorStepRows, UA_Chain_EditorStepIndex, UA_Chain_EditorRows, UA_Settings_Gui
    global UA_Chain_EditorNotifyCallback, UA_Chain_EditorContext
    if IsObject(UA_Chain_Editor) {
        UA_Chain_Editor.Show()
        return
    }
    ; Capture the source window before the editor takes focus so Run saved chain
    ; can still act on the window the user came from.
    UA_Chain_EditorContext := UA_Context_Capture("action")
    UA_Chain_EditorDraft := UA_Chain_CloneChains()
    UA_Chain_EditorSelected := ""
    for id, chain in UA_Chain_EditorDraft {
        UA_Chain_EditorSelected := id
        break
    }
    UA_Chain_EditorDirty := false
    UA_Chain_EditorLoading := true
    UA_Chain_EditorStepIndex := 0
    UA_Chain_EditorStepRows := []
    options := IsObject(UA_Settings_Gui) ? "+Owner" UA_Settings_Gui.Hwnd " " : ""
    g := UA_Chain_Editor := Gui(options "+MinSize1000x600", "Action Chains")
    Theme.ApplyWindow(g)
    g.MarginX := 12, g.MarginY := 10
    g.Add("Text", "xm w976", "Build reusable workflows from Unified Assist actions or custom AutoHotkey code. Saved chains appear in Action Palette, Pie Menu, QAP and launcher action pickers.")
    c := UA_Chain_EditorC := Map()

    g.Add("Text", "x12 y34 w350", "Chains")
    c["ChainList"] := g.Add("ListView", "x12 y54 w350 h170 -Multi NoSortHdr", ["Chain", "Status", "Steps", "Shortcut"])
    c["ChainList"].ModifyCol(1, 145), c["ChainList"].ModifyCol(2, 62)
    c["ChainList"].ModifyCol(3, 48), c["ChainList"].ModifyCol(4, 75)
    c["ChainList"].OnEvent("ItemSelect", UA_Chain_EditorSelectChain)
    c["New"] := g.Add("Button", "x12 y232 w80 h26", "New")
    c["New"].OnEvent("Click", UA_Chain_EditorNew)
    c["Duplicate"] := g.Add("Button", "x100 y232 w90 h26", "Duplicate")
    c["Duplicate"].OnEvent("Click", UA_Chain_EditorDuplicate)
    c["Remove"] := g.Add("Button", "x198 y232 w90 h26", "Delete")
    c["Remove"].OnEvent("Click", UA_Chain_EditorDelete)

    g.Add("Text", "x12 y268 w350", "Chain name")
    c["Name"] := g.Add("Edit", "x12 y287 w350 h24")
    c["Name"].OnEvent("Change", UA_Chain_EditorPropertyChanged.Bind("name"))
    g.Add("Text", "x12 y317 w350", "Description (optional)")
    c["Description"] := g.Add("Edit", "x12 y336 w350 h42 Multi")
    c["Description"].OnEvent("Change", UA_Chain_EditorPropertyChanged.Bind("description"))
    c["Enabled"] := g.Add("Checkbox", "x12 y386 w110 Checked", "Enabled")
    c["Enabled"].OnEvent("Click", UA_Chain_EditorPropertyChanged.Bind("enabled"))
    c["StopOnError"] := g.Add("Checkbox", "x132 y386 w220 Checked", "Stop if a step fails")
    c["StopOnError"].OnEvent("Click", UA_Chain_EditorPropertyChanged.Bind("stopOnError"))
    c["Save"] := g.Add("Button", "x12 y420 w105 h28 Default", "Save changes")
    c["Save"].OnEvent("Click", UA_Chain_EditorSave)
    c["Revert"] := g.Add("Button", "x125 y420 w90 h28", "Revert")
    c["Revert"].OnEvent("Click", UA_Chain_EditorRevert)
    c["Run"] := g.Add("Button", "x12 y456 w160 h28", "Run saved chain")
    c["Run"].OnEvent("Click", UA_Chain_EditorRunSelected)
    c["Close"] := g.Add("Button", "x180 y456 w100 h28", "Close")
    c["Close"].OnEvent("Click", UA_Chain_EditorClose)

    g.Add("Text", "x376 y10 w612", "Steps - drag rows to reorder, use Up / Down, or double-click an AutoHotkey step to edit its code")
    c["StepList"] := g.Add("ListView", "x376 y30 w612 h300 -Multi NoSortHdr", ["#", "Step", "Type", "Status", "Delay", "Next"])
    c["StepList"].ModifyCol(1, 34), c["StepList"].ModifyCol(2, 252)
    c["StepList"].ModifyCol(3, 64), c["StepList"].ModifyCol(4, 56)
    c["StepList"].ModifyCol(5, 70), c["StepList"].ModifyCol(6, 62)
    c["StepList"].OnEvent("ItemSelect", UA_Chain_EditorSelectStep)
    c["StepList"].OnEvent("DoubleClick", UA_Chain_EditorStepDoubleClick)
    UA_Chain_EditorStepList := c["StepList"]
    UA_Chain_EditorStepListHwnd := c["StepList"].Hwnd
    if !UA_Chain_EditorNotifyCallback
        UA_Chain_EditorNotifyCallback := CallbackCreate(UA_Chain_EditorListNotify, , 6)
    ; The ListView sends WM_NOTIFY to the parent Gui, so intercept it there.
    DllCall("comctl32\SetWindowSubclass", "Ptr", g.Hwnd
        , "Ptr", UA_Chain_EditorNotifyCallback, "UPtr", 7, "UPtr", UA_Chain_EditorNotifyCallback)

    c["AddStep"] := g.Add("Button", "x376 y338 w112 h26", "Add step...")
    c["AddStep"].OnEvent("Click", UA_Chain_EditorAddStep)
    c["AddAhkStep"] := g.Add("Button", "x494 y338 w124 h26", "Custom AHK...")
    c["AddAhkStep"].OnEvent("Click", UA_Chain_EditorAddAhkStep)
    c["RemoveStep"] := g.Add("Button", "x624 y338 w76 h26", "Remove")
    c["RemoveStep"].OnEvent("Click", UA_Chain_EditorRemoveStep)
    c["ToggleStep"] := g.Add("Button", "x706 y338 w112 h26", "Enable / disable")
    c["ToggleStep"].OnEvent("Click", UA_Chain_EditorToggleStep)
    c["UpStep"] := g.Add("Button", "x824 y338 w52 h26", "Up")
    c["UpStep"].OnEvent("Click", UA_Chain_EditorStepUp)
    c["DownStep"] := g.Add("Button", "x882 y338 w52 h26", "Down")
    c["DownStep"].OnEvent("Click", UA_Chain_EditorStepDown)

    g.Add("Text", "x376 y378 w612", "Step options")
    c["StepEnabled"] := g.Add("Checkbox", "x376 y402 w150 Checked", "Run this step")
    c["StepEnabled"].OnEvent("Click", UA_Chain_EditorStepParamChanged.Bind("enabled"))
    g.Add("Text", "x536 y404 w70", "Delay (ms)")
    c["StepDelay"] := g.Add("Edit", "x608 y400 w86 h24")
    c["StepDelay"].OnEvent("Change", UA_Chain_EditorStepDelayChanged)
    g.Add("Text", "x710 y404 w86", "Timeout (ms)")
    c["StepTimeout"] := g.Add("Edit", "x800 y400 w86 h24")
    c["StepTimeout"].OnEvent("Change", UA_Chain_EditorStepTimeoutChanged)
    c["StepOutput"] := g.Add("Checkbox", "x376 y432 w330", "Pass clipboard output to next compatible step")
    c["StepOutput"].OnEvent("Click", UA_Chain_EditorStepParamChanged.Bind("outputToNext"))
    c["EditStepCode"] := g.Add("Button", "x712 y430 w176 h26", "Edit AutoHotkey code...")
    c["EditStepCode"].OnEvent("Click", UA_Chain_EditorEditStepCode)
    c["StepHint"] := g.Add("Text", "x376 y464 w612 h62 c" Theme.Get("TextSecondary"), "")
    c["Status"] := g.Add("Text", "xm y536 w976 h44 c" Theme.Get("TextSecondary"), "")

    g.OnEvent("Close", UA_Chain_EditorClose)
    g.OnEvent("Escape", UA_Chain_EditorClose)
    UA_Chain_EditorLoading := false
    UA_Chain_EditorRefreshChains()
    UA_Chain_EditorLoadSelected()
    Theme.ApplyControls(g)
    g.Show("w1000 h600")
    if UA_Chain_LoadError != ""
        UA_Chain_EditorStatus("Configuration error: " UA_Chain_LoadError ". Repair ActionChains.json before saving changes.")
    else
        UA_Chain_EditorStatus("Select a chain or create a new one. Changes apply after Save changes.")
}

UA_Chain_EditorFindChainRow(id) {
    global UA_Chain_EditorRows
    for row, rowId in UA_Chain_EditorRows
        if rowId = id
            return row
    return 0
}

UA_Chain_EditorRefreshChains() {
    global UA_Chain_EditorDraft, UA_Chain_EditorC, UA_Chain_EditorRows, UA_Chain_EditorSelected, UA_Chain_EditorLoading
    c := UA_Chain_EditorC
    UA_Chain_EditorLoading := true
    try {
        c["ChainList"].Delete()
        UA_Chain_EditorRows := []
        selectedRow := 0
        for id, chain in UA_Chain_EditorDraft {
            UA_Chain_EditorRows.Push(id)
            enabledSteps := 0
            for step in chain["steps"]
                if step["enabled"]
                    enabledSteps++
            shortcut := ""
            try shortcut := UA_Settings_ActionShortcut(id)
            c["ChainList"].Add("", chain["name"], chain["enabled"] ? "Enabled" : "Disabled",
                enabledSteps "/" chain["steps"].Length, shortcut)
            if id = UA_Chain_EditorSelected
                selectedRow := UA_Chain_EditorRows.Length
        }
        if selectedRow
            c["ChainList"].Modify(selectedRow, "Select Focus Vis")
    } finally UA_Chain_EditorLoading := false
}

UA_Chain_EditorUpdateChainRow() {
    global UA_Chain_EditorC, UA_Chain_EditorSelected
    chain := UA_Chain_EditorChain()
    if !IsObject(chain)
        return
    row := UA_Chain_EditorFindChainRow(UA_Chain_EditorSelected)
    if !row
        return
    enabledSteps := 0
    for step in chain["steps"]
        if step["enabled"]
            enabledSteps++
    c := UA_Chain_EditorC
    c["ChainList"].Modify(row, "", chain["name"])
    c["ChainList"].Modify(row, "", , chain["enabled"] ? "Enabled" : "Disabled")
    c["ChainList"].Modify(row, "", , , enabledSteps "/" chain["steps"].Length)
}

UA_Chain_EditorLoadSelected() {
    global UA_Chain_EditorC, UA_Chain_EditorLoading, UA_Chain_EditorStepIndex
    c := UA_Chain_EditorC
    chain := UA_Chain_EditorChain()
    UA_Chain_EditorLoading := true
    try {
        if IsObject(chain) {
            c["Name"].Value := chain["name"]
            c["Description"].Value := chain["description"]
            c["Enabled"].Value := chain["enabled"] ? 1 : 0
            c["StopOnError"].Value := chain["stopOnError"] ? 1 : 0
        } else {
            c["Name"].Value := "", c["Description"].Value := ""
            c["Enabled"].Value := 0, c["StopOnError"].Value := 0
        }
        UA_Chain_EditorStepIndex := IsObject(chain) && chain["steps"].Length ? 1 : 0
    } finally UA_Chain_EditorLoading := false
    UA_Chain_EditorUpdateControlState()
    UA_Chain_EditorRefreshSteps(UA_Chain_EditorStepIndex)
}

UA_Chain_EditorUpdateControlState() {
    global UA_Chain_EditorC, UA_Chain_EditorStepIndex
    c := UA_Chain_EditorC
    chain := UA_Chain_EditorChain()
    editable := UA_Chain_LoadError = "" && IsObject(chain)
    for key in ["Name", "Description", "Enabled", "StopOnError", "Save", "Revert", "Remove", "Duplicate"]
        c[key].Enabled := editable
    c["New"].Enabled := UA_Chain_LoadError = ""
    c["Run"].Enabled := UA_Chain_LoadError = "" && IsObject(chain)
    hasStep := editable && IsObject(chain) && UA_Chain_EditorStepIndex >= 1
        && UA_Chain_EditorStepIndex <= chain["steps"].Length
    for key in ["StepEnabled", "StepDelay", "StepOutput", "RemoveStep", "ToggleStep", "UpStep", "DownStep"]
        c[key].Enabled := hasStep
    c["AddStep"].Enabled := editable && chain["steps"].Length < UA_Chain_MaxSteps()
    c["AddAhkStep"].Enabled := editable && chain["steps"].Length < UA_Chain_MaxSteps()
    isAhk := false
    if hasStep
        isAhk := UA_Chain_StepKind(chain["steps"][UA_Chain_EditorStepIndex]) = "ahk"
    c["StepTimeout"].Enabled := isAhk
    c["EditStepCode"].Enabled := isAhk
}

UA_Chain_EditorStepHint() {
    global UA_Chain_EditorC, UA_Chain_EditorStepIndex
    c := UA_Chain_EditorC
    chain := UA_Chain_EditorChain()
    if !IsObject(chain) || UA_Chain_EditorStepIndex < 1 || UA_Chain_EditorStepIndex > chain["steps"].Length {
        c["StepHint"].Value := "Select a chain and add steps."
        return
    }
    step := chain["steps"][UA_Chain_EditorStepIndex]
    next := UA_Chain_NextEnabledStep(chain, UA_Chain_EditorStepIndex)
    lines := []
    if UA_Chain_StepKind(step) = "ahk" {
        hints := UA_Chain_AhkHints(step["code"])
        if hints.Length
            lines.Push(hints[1])
        else
            lines.Push("Runs as a separate hidden AutoHotkey v2 process. Available: UA_Hwnd, UA_Pid, UA_Exe, UA_Class, UA_Title, UA_Folder, UA_WorkDir, UA_ScriptDir, UA_Desktop, UA_Documents, UA_Now, UA_Selection, UA_SelectionCount.")
    }
    if step["outputToNext"] {
        if IsObject(next) && UA_Chain_AcceptsOutput(next)
            lines.Push("Clipboard text from this step will be handed to: " UA_Chain_StepLabel(next))
        else if IsObject(next)
            lines.Push("Next enabled step is not a clipboard-text input; output will be ignored: " UA_Chain_StepLabel(next))
        else
            lines.Push("There is no later enabled step to receive this output.")
    } else if UA_Chain_StepKind(step) != "ahk"
        lines.Push("Optional: pass clipboard text from this step to the next compatible clipboard-input step.")
    joined := ""
    for line in lines
        joined .= (joined = "" ? "" : "`n") line
    c["StepHint"].Value := joined
}

UA_Chain_EditorLoadStepFields() {
    global UA_Chain_EditorC, UA_Chain_EditorStepIndex, UA_Chain_EditorLoading
    c := UA_Chain_EditorC
    chain := UA_Chain_EditorChain()
    hasStep := IsObject(chain) && UA_Chain_EditorStepIndex >= 1 && UA_Chain_EditorStepIndex <= chain["steps"].Length
    UA_Chain_EditorLoading := true
    try {
        if hasStep {
            step := chain["steps"][UA_Chain_EditorStepIndex]
            c["StepEnabled"].Value := step["enabled"] ? 1 : 0
            c["StepDelay"].Value := step["delayMs"]
            c["StepTimeout"].Value := UA_Chain_StepKind(step) = "ahk" ? step["timeoutMs"] : ""
            c["StepOutput"].Value := step["outputToNext"] ? 1 : 0
        } else {
            c["StepEnabled"].Value := 0, c["StepDelay"].Value := ""
            c["StepTimeout"].Value := ""
            c["StepOutput"].Value := 0
        }
    } finally UA_Chain_EditorLoading := false
    UA_Chain_EditorUpdateControlState()
    UA_Chain_EditorStepHint()
}

UA_Chain_EditorRefreshSteps(preferred := -1) {
    global UA_Chain_EditorC, UA_Chain_EditorStepRows, UA_Chain_EditorStepIndex
    global UA_Chain_EditorLoading, UA_Chain_EditorStepList
    c := UA_Chain_EditorC
    chain := UA_Chain_EditorChain()
    UA_Chain_EditorLoading := true
    try {
        c["StepList"].Opt("-Redraw")
        c["StepList"].Delete()
        UA_Chain_EditorStepRows := []
        if IsObject(chain) {
            for index, step in chain["steps"] {
                UA_Chain_EditorStepRows.Push(step["id"])
                isAhk := UA_Chain_StepKind(step) = "ahk"
                c["StepList"].Add("", index, UA_Chain_StepLabel(step), isAhk ? "AHK" : "Action",
                    step["enabled"] ? "On" : "Off",
                    step["delayMs"] > 0 ? step["delayMs"] " ms" : "-",
                    step["outputToNext"] ? "Yes" : "-")
            }
        }
        if preferred < 0
            preferred := UA_Chain_EditorStepIndex
        if preferred > UA_Chain_EditorStepRows.Length
            preferred := UA_Chain_EditorStepRows.Length
        if preferred < 1
            preferred := UA_Chain_EditorStepRows.Length ? 1 : 0
        UA_Chain_EditorStepIndex := preferred
        if preferred > 0
            c["StepList"].Modify(preferred, "Select Focus Vis")
    } finally {
        UA_Chain_EditorLoading := false
        c["StepList"].Opt("+Redraw")
    }
    UA_Chain_EditorLoadStepFields()
}

UA_Chain_EditorSelectChain(ctrl, row, selected) {
    global UA_Chain_EditorLoading, UA_Chain_EditorRows, UA_Chain_EditorSelected
    if UA_Chain_EditorLoading || !selected || row < 1 || row > UA_Chain_EditorRows.Length
        return
    id := UA_Chain_EditorRows[row]
    if id = UA_Chain_EditorSelected
        return
    UA_Chain_EditorApplyStepTiming(false)
    UA_Chain_EditorSelected := id
    UA_Chain_EditorLoadSelected()
}

UA_Chain_EditorSelectStep(ctrl, row, selected) {
    global UA_Chain_EditorLoading, UA_Chain_EditorStepRows, UA_Chain_EditorStepIndex
    if UA_Chain_EditorLoading || !selected || row < 1 || row > UA_Chain_EditorStepRows.Length
        return
    if row = UA_Chain_EditorStepIndex
        return
    UA_Chain_EditorApplyStepTiming(false)
    UA_Chain_EditorStepIndex := row
    UA_Chain_EditorLoadStepFields()
}

UA_Chain_EditorApplyStepDelay(strict := false) {
    global UA_Chain_EditorC, UA_Chain_EditorStepIndex, UA_Chain_EditorDirty
    c := UA_Chain_EditorC
    chain := UA_Chain_EditorChain()
    if !IsObject(chain) || UA_Chain_EditorStepIndex < 1 || UA_Chain_EditorStepIndex > chain["steps"].Length
        return true
    raw := Trim(c["StepDelay"].Value)
    if !RegExMatch(raw, "^\d+$") || StrLen(raw) > 6 || Integer(raw) > UA_Chain_MaxDelayMs() {
        if strict
            UA_Chain_EditorStatus("Delay must be a whole number from 0 to " UA_Chain_MaxDelayMs() " milliseconds.")
        return false
    }
    step := chain["steps"][UA_Chain_EditorStepIndex]
    delay := Integer(raw)
    if step["delayMs"] != delay {
        step["delayMs"] := delay
        UA_Chain_EditorDirty := true
        row := UA_Chain_EditorStepIndex
        c["StepList"].Modify(row, "", , , , , delay > 0 ? delay " ms" : "-")
    }
    return true
}

; Timeout only applies to custom AutoHotkey steps; action steps keep it at zero.
UA_Chain_EditorApplyStepTimeout(strict := false) {
    global UA_Chain_EditorC, UA_Chain_EditorStepIndex, UA_Chain_EditorDirty
    c := UA_Chain_EditorC
    chain := UA_Chain_EditorChain()
    if !IsObject(chain) || UA_Chain_EditorStepIndex < 1 || UA_Chain_EditorStepIndex > chain["steps"].Length
        return true
    step := chain["steps"][UA_Chain_EditorStepIndex]
    if UA_Chain_StepKind(step) != "ahk"
        return true
    raw := Trim(c["StepTimeout"].Value)
    if !RegExMatch(raw, "^\d+$") || Integer(raw) < UA_Chain_MinAhkTimeoutMs()
        || Integer(raw) > UA_Chain_MaxAhkTimeoutMs() {
        if strict
            UA_Chain_EditorStatus("Timeout must be a whole number from " UA_Chain_MinAhkTimeoutMs()
                " to " UA_Chain_MaxAhkTimeoutMs() " milliseconds.")
        return false
    }
    timeout := Integer(raw)
    if step["timeoutMs"] != timeout {
        step["timeoutMs"] := timeout
        UA_Chain_EditorDirty := true
    }
    return true
}

; Commits both numeric step fields. Delay applies to every step; timeout only to
; custom AutoHotkey steps.
UA_Chain_EditorApplyStepTiming(strict := false) {
    if !UA_Chain_EditorApplyStepDelay(false) {
        if strict
            UA_Chain_EditorStatus("Delay must be a whole number from 0 to " UA_Chain_MaxDelayMs() " milliseconds.")
        return false
    }
    if !UA_Chain_EditorApplyStepTimeout(false) {
        if strict
            UA_Chain_EditorStatus("Timeout must be a whole number from " UA_Chain_MinAhkTimeoutMs()
                " to " UA_Chain_MaxAhkTimeoutMs() " milliseconds.")
        return false
    }
    return true
}

UA_Chain_EditorStepTimeoutChanged(ctrl, *) {
    global UA_Chain_EditorLoading
    if UA_Chain_EditorLoading
        return
    if !UA_Chain_EditorApplyStepTimeout(false)
        UA_Chain_EditorStatus("Timeout must be a whole number from " UA_Chain_MinAhkTimeoutMs()
            " to " UA_Chain_MaxAhkTimeoutMs() " milliseconds.")
    else
        UA_Chain_EditorStatus("Unsaved step changes.")
}

UA_Chain_EditorPropertyChanged(field, ctrl, *) {
    global UA_Chain_EditorLoading, UA_Chain_EditorDirty
    if UA_Chain_EditorLoading
        return
    chain := UA_Chain_EditorChain()
    if !IsObject(chain)
        return
    if field = "name"
        chain["name"] := ctrl.Value
    else if field = "description"
        chain["description"] := ctrl.Value
    else if field = "enabled"
        chain["enabled"] := !!ctrl.Value
    else if field = "stopOnError"
        chain["stopOnError"] := !!ctrl.Value
    UA_Chain_EditorDirty := true
    if field = "name" || field = "enabled"
        UA_Chain_EditorUpdateChainRow()
    if field = "enabled" || field = "stopOnError"
        UA_Chain_EditorStatus("Unsaved chain changes.")
}

UA_Chain_EditorStepParamChanged(field, ctrl, *) {
    global UA_Chain_EditorLoading, UA_Chain_EditorDirty, UA_Chain_EditorStepIndex
    if UA_Chain_EditorLoading
        return
    chain := UA_Chain_EditorChain()
    if !IsObject(chain) || UA_Chain_EditorStepIndex < 1 || UA_Chain_EditorStepIndex > chain["steps"].Length
        return
    step := chain["steps"][UA_Chain_EditorStepIndex]
    if field = "enabled"
        step["enabled"] := !!ctrl.Value
    else if field = "outputToNext"
        step["outputToNext"] := !!ctrl.Value
    UA_Chain_EditorDirty := true
    row := UA_Chain_EditorStepIndex
    UA_Chain_EditorC["StepList"].Modify(row, "", , , , step["enabled"] ? "On" : "Off")
    UA_Chain_EditorC["StepList"].Modify(row, "", , , , , , step["outputToNext"] ? "Yes" : "-")
    UA_Chain_EditorUpdateChainRow()
    UA_Chain_EditorStepHint()
    UA_Chain_EditorStatus("Unsaved step changes.")
}

UA_Chain_EditorStepDelayChanged(ctrl, *) {
    global UA_Chain_EditorLoading
    if UA_Chain_EditorLoading
        return
    if !UA_Chain_EditorApplyStepDelay(false)
        UA_Chain_EditorStatus("Delay must be a whole number from 0 to " UA_Chain_MaxDelayMs() " milliseconds.")
    else
        UA_Chain_EditorStatus("Unsaved step changes.")
}

UA_Chain_EditorNew(*) {
    global UA_Chain_EditorDraft, UA_Chain_EditorSelected, UA_Chain_EditorDirty
    if UA_Chain_LoadError != ""
        return UA_Chain_EditorStatus("Repair ActionChains.json before adding chains.")
    UA_Chain_EditorApplyStepTiming(false)
    id := UA_Chain_EditorUniqueChainId()
    chain := Map("id", id, "name", UA_Chain_EditorUniqueName("New chain"),
        "description", "", "enabled", true, "stopOnError", true, "steps", [])
    UA_Chain_EditorDraft[id] := chain
    UA_Chain_EditorSelected := id
    UA_Chain_EditorDirty := true
    UA_Chain_EditorRefreshChains()
    UA_Chain_EditorLoadSelected()
    UA_Chain_EditorStatus("New chain created. Add steps, then Save changes.")
}

UA_Chain_EditorDuplicate(*) {
    global UA_Chain_EditorDraft, UA_Chain_EditorSelected, UA_Chain_EditorDirty
    if UA_Chain_LoadError != ""
        return UA_Chain_EditorStatus("Repair ActionChains.json before duplicating chains.")
    chain := UA_Chain_EditorChain()
    if !IsObject(chain)
        return UA_Chain_EditorStatus("Select a chain to duplicate.")
    UA_Chain_EditorApplyStepTiming(false)
    id := UA_Chain_EditorUniqueChainId()
    copy := UA_Chain_Clone(chain)
    copy["id"] := id
    copy["name"] := UA_Chain_EditorUniqueName(chain["name"] " copy")
    used := Map()
    for step in copy["steps"] {
        step["id"] := UA_Chain_EditorUniqueStepId(copy["steps"])
        while used.Has(step["id"])
            step["id"] .= "_x"
        used[step["id"]] := true
    }
    UA_Chain_EditorDraft[id] := copy
    UA_Chain_EditorSelected := id
    UA_Chain_EditorDirty := true
    UA_Chain_EditorRefreshChains()
    UA_Chain_EditorLoadSelected()
    UA_Chain_EditorStatus("Chain duplicated. Save changes to keep the copy.")
}

UA_Chain_EditorDelete(*) {
    global UA_Chain_EditorDraft, UA_Chain_EditorSelected, UA_Chain_EditorDirty
    if UA_Chain_LoadError != ""
        return UA_Chain_EditorStatus("Repair ActionChains.json before deleting chains.")
    chain := UA_Chain_EditorChain()
    if !IsObject(chain)
        return UA_Chain_EditorStatus("Select a chain to delete.")
    if MsgBox("Delete the action chain '" chain["name"] "'? Existing launcher or shortcut references will stop working after saving.",
        "Action Chains", "YesNo Icon?") != "Yes"
        return
    id := UA_Chain_EditorSelected
    UA_Chain_EditorDraft.Delete(id)
    UA_Chain_EditorSelected := ""
    for nextId, nextChain in UA_Chain_EditorDraft {
        UA_Chain_EditorSelected := nextId
        break
    }
    UA_Chain_EditorDirty := true
    UA_Chain_EditorRefreshChains()
    UA_Chain_EditorLoadSelected()
    UA_Chain_EditorStatus("Chain deleted. Save changes to apply.")
}

UA_Chain_EditorAddStep(*) {
    global UA_Chain_Editor
    if UA_Chain_LoadError != ""
        return UA_Chain_EditorStatus("Repair ActionChains.json before adding steps.")
    chain := UA_Chain_EditorChain()
    if !IsObject(chain)
        return UA_Chain_EditorStatus("Create or select a chain first.")
    if chain["steps"].Length >= UA_Chain_MaxSteps()
        return UA_Chain_EditorStatus("A chain can contain at most " UA_Chain_MaxSteps() " steps.")
    UA_Chain_EditorApplyStepTiming(false)
    UA_QI_SelectBuiltIn(UA_Chain_EditorAddPicked, UA_Chain_Editor.Hwnd, "")
}

UA_Chain_EditorAddPicked(actionKey, actionName, *) {
    global UA_Chain_EditorSelected, UA_Chain_EditorDirty
    chain := UA_Chain_EditorChain()
    if !IsObject(chain) || actionKey = UA_Chain_EditorSelected
        return UA_Chain_EditorStatus("A chain cannot contain itself. Choose another action or chain.")
    if actionKey = "action_chains_settings"
        return UA_Chain_EditorStatus("Choose a runnable action rather than the Action Chains editor.")
    if chain["steps"].Length >= UA_Chain_MaxSteps()
        return UA_Chain_EditorStatus("A chain can contain at most " UA_Chain_MaxSteps() " steps.")
    step := Map("id", UA_Chain_EditorUniqueStepId(chain["steps"]), "kind", "action",
        "action", actionKey, "title", "", "code", "", "timeoutMs", 0,
        "enabled", true, "delayMs", 0, "outputToNext", false)
    chain["steps"].Push(step)
    UA_Chain_EditorDirty := true
    UA_Chain_EditorRefreshSteps(chain["steps"].Length)
    UA_Chain_EditorUpdateChainRow()
    UA_Chain_EditorStatus("Added step: " actionName ". Save changes to apply.")
}

; ---------------------------------------------------------------------------
; Custom AutoHotkey steps

UA_Chain_NewAhkStep(steps) {
    return Map("id", UA_Chain_EditorUniqueStepId(steps), "kind", "ahk", "action", "",
        "title", "Custom AutoHotkey code", "code",
        "; Runs in a separate hidden AutoHotkey v2 process.`n; UA_Hwnd, UA_Title, UA_Exe, UA_Folder and UA_Selection hold the captured context.`nSend " Chr(34) "{Tab 3}" Chr(34) "`n",
        "timeoutMs", UA_Chain_DefaultAhkTimeoutMs(), "enabled", true, "delayMs", 0, "outputToNext", false)
}

UA_Chain_EditorAddAhkStep(*) {
    if UA_Chain_LoadError != ""
        return UA_Chain_EditorStatus("Repair ActionChains.json before adding steps.")
    chain := UA_Chain_EditorChain()
    if !IsObject(chain)
        return UA_Chain_EditorStatus("Create or select a chain first.")
    if chain["steps"].Length >= UA_Chain_MaxSteps()
        return UA_Chain_EditorStatus("A chain can contain at most " UA_Chain_MaxSteps() " steps.")
    UA_Chain_EditorApplyStepTiming(false)
    step := UA_Chain_NewAhkStep(chain["steps"])
    UA_Chain_ShowCodeEditor(step, UA_Chain_EditorAhkStepApplied, chain)
}

; The code window works on a copy. This callback runs only after Apply, so
; cancelling never appends a step.
UA_Chain_EditorAhkStepApplied(step, chainId) {
    global UA_Chain_EditorDraft, UA_Chain_EditorDirty, UA_Chain_EditorSelected
    if !UA_Chain_EditorDraft.Has(chainId)
        return UA_Chain_EditorStatus("The chain was removed before the code was applied.")
    chain := UA_Chain_EditorDraft[chainId]
    if chain["steps"].Length >= UA_Chain_MaxSteps()
        return UA_Chain_EditorStatus("A chain can contain at most " UA_Chain_MaxSteps() " steps.")
    chain["steps"].Push(step)
    UA_Chain_EditorDirty := true
    if UA_Chain_EditorSelected = chainId {
        UA_Chain_EditorRefreshSteps(chain["steps"].Length)
        UA_Chain_EditorUpdateChainRow()
    }
    UA_Chain_EditorStatus("Added custom AutoHotkey step. Save changes to apply.")
}

UA_Chain_EditorCurrentStep() {
    chain := UA_Chain_EditorChain()
    global UA_Chain_EditorStepIndex
    if !IsObject(chain) || UA_Chain_EditorStepIndex < 1 || UA_Chain_EditorStepIndex > chain["steps"].Length
        return 0
    return Map("chain", chain, "step", chain["steps"][UA_Chain_EditorStepIndex])
}

UA_Chain_EditorEditStepCode(*) {
    current := UA_Chain_EditorCurrentStep()
    if !IsObject(current)
        return UA_Chain_EditorStatus("Select a step to edit.")
    if UA_Chain_StepKind(current["step"]) != "ahk"
        return UA_Chain_EditorStatus("Only custom AutoHotkey steps have code to edit.")
    UA_Chain_EditorApplyStepTiming(false)
    UA_Chain_ShowCodeEditor(UA_Chain_Clone(current["step"]), UA_Chain_EditorAhkStepUpdated,
        current["chain"]["id"])
}

UA_Chain_EditorAhkStepUpdated(step, chainId) {
    global UA_Chain_EditorDraft, UA_Chain_EditorDirty, UA_Chain_EditorStepIndex
    if !UA_Chain_EditorDraft.Has(chainId)
        return UA_Chain_EditorStatus("The chain was removed before the code was applied.")
    chain := UA_Chain_EditorDraft[chainId]
    for index, existing in chain["steps"]
        if existing["id"] = step["id"] {
            existing["title"] := step["title"]
            existing["code"] := step["code"]
            existing["timeoutMs"] := step["timeoutMs"]
            break
        }
    UA_Chain_EditorDirty := true
    if UA_Chain_EditorSelected = chainId {
        UA_Chain_EditorRefreshSteps(UA_Chain_EditorStepIndex)
        UA_Chain_EditorUpdateChainRow()
    }
    UA_Chain_EditorStatus("Custom AutoHotkey step updated. Save changes to apply.")
}

UA_Chain_EditorStepDoubleClick(ctrl, row, *) {
    global UA_Chain_EditorStepIndex, UA_Chain_EditorStepRows
    if row < 1 || row > UA_Chain_EditorStepRows.Length
        return
    UA_Chain_EditorApplyStepTiming(false)
    UA_Chain_EditorStepIndex := row
    UA_Chain_EditorLoadStepFields()
    current := UA_Chain_EditorCurrentStep()
    if IsObject(current) && UA_Chain_StepKind(current["step"]) = "ahk"
        UA_Chain_EditorEditStepCode()
}

; Modal-free code editing window: it works on a copy of the step and commits only
; through onApply. Validation and test runs use the context captured when the
; Action Chains editor was opened.
UA_Chain_ShowCodeEditor(step, onApply, chainId) {
    global UA_Chain_CodeGui, UA_Chain_CodeC, UA_Chain_CodeStep, UA_Chain_CodeApply, UA_Chain_CodeChainId
    global UA_Chain_Editor, UA_Chain_EditorContext, UA_Chain_EditorDirty, UA_Chain_EditorStepIndex
    if IsObject(UA_Chain_CodeGui)
        return UA_Chain_EditorStatus("Finish or close the open AutoHotkey code window first.")
    UA_Chain_CodeStep := step
    UA_Chain_CodeApply := onApply
    UA_Chain_CodeChainId := chainId
    owner := IsObject(UA_Chain_Editor) ? "+Owner" UA_Chain_Editor.Hwnd " " : ""
    g := UA_Chain_CodeGui := Gui(owner "+MinSize760x520", "Custom AutoHotkey step")
    Theme.ApplyWindow(g)
    g.SetFont("s9", "Segoe UI")
    g.MarginX := 12, g.MarginY := 10
    c := UA_Chain_CodeC := Map()
    g.Add("Text", "xm w880", "The code runs once in a separate hidden AutoHotkey v2 process. Plain Exit only ends that thread; end the step with ExitApp N (0 = success) when you need a specific result.")
    g.Add("Text", "x12 y40 w240", "Step name")
    c["Title"] := g.Add("Edit", "x12 y60 w400 h24", step.Get("title", ""))
    g.Add("Text", "x432 y40 w200", "Timeout (ms, 100-600000)")
    c["Timeout"] := g.Add("Edit", "x432 y60 w130 h24", step.Get("timeoutMs", UA_Chain_DefaultAhkTimeoutMs()))
    g.Add("Text", "x580 y43 w312", "Available: UA_Hwnd UA_Pid UA_Exe UA_Class UA_Title")
    g.Add("Text", "x580 y60 w312", "UA_Folder UA_WorkDir UA_ScriptDir UA_Selection")
    g.Add("Text", "x12 y92 w880", "AutoHotkey v2 statements (directives, hotkeys and hotstrings need External Run instead)")
    c["Code"] := g.Add("Edit", "x12 y112 w880 h320 Multi WantTab -Wrap vscroll", step.Get("code", ""))
    c["Code"].SetFont("s10", "Consolas")
    c["Status"] := g.Add("Text", "xm y440 w880 h56 c" Theme.Get("TextSecondary"),
        "Ready. AutoHotkey is checked when you save the chain.")
    c["Validate"] := g.Add("Button", "x12 y502 w110 h28", "Check syntax")
    c["Validate"].OnEvent("Click", UA_Chain_CodeValidate)
    c["Test"] := g.Add("Button", "x130 y502 w110 h28", "Run once")
    c["Test"].OnEvent("Click", UA_Chain_CodeTestRun)
    c["Apply"] := g.Add("Button", "x248 y502 w120 h28 Default", "Apply step")
    c["Apply"].OnEvent("Click", UA_Chain_CodeApplyClick)
    g.Add("Button", "x376 y502 w100 h28", "Cancel").OnEvent("Click", UA_Chain_CodeClose)
    g.OnEvent("Close", UA_Chain_CodeClose)
    g.OnEvent("Escape", UA_Chain_CodeClose)
    Theme.ApplyControls(g)
    g.Show("w904 h544")
    c["Code"].Focus()
}

UA_Chain_CodeStatus(message) {
    global UA_Chain_CodeC
    if UA_Chain_CodeC.Has("Status")
        UA_Chain_CodeC["Status"].Value := message
}

; Returns a committed copy of the window fields, or 0 with the reason shown.
UA_Chain_CodeCollect(checkCode := true) {
    global UA_Chain_CodeStep, UA_Chain_CodeC
    draft := UA_Chain_Clone(UA_Chain_CodeStep)
    draft["kind"] := "ahk"
    draft["action"] := ""
    draft["title"] := Trim(UA_Chain_CodeC["Title"].Value)
    draft["code"] := UA_Chain_CodeC["Code"].Value
    raw := Trim(UA_Chain_CodeC["Timeout"].Value)
    if !RegExMatch(raw, "^\d+$") || Integer(raw) < UA_Chain_MinAhkTimeoutMs() || Integer(raw) > UA_Chain_MaxAhkTimeoutMs() {
        UA_Chain_CodeStatus("Timeout must be a whole number from " UA_Chain_MinAhkTimeoutMs()
            " to " UA_Chain_MaxAhkTimeoutMs() " milliseconds.")
        return 0
    }
    draft["timeoutMs"] := Integer(raw)
    if StrLen(draft["code"]) > UA_Chain_MaxCodeChars() {
        UA_Chain_CodeStatus("Code must be up to " UA_Chain_MaxCodeChars() " characters.")
        return 0
    }
    if checkCode && Trim(draft["code"]) = "" {
        UA_Chain_CodeStatus("Enter at least one AutoHotkey statement.")
        return 0
    }
    try UA_Chain_NormalizeStep(draft)
    catch as err {
        UA_Chain_CodeStatus(err.Message)
        return 0
    }
    return draft
}

UA_Chain_CodeContext() {
    global UA_Chain_EditorContext
    if IsObject(UA_Chain_EditorContext)
        return UA_Chain_EditorContext
    return UA_Context_Capture("action")
}

UA_Chain_CodeValidate(*) {
    draft := UA_Chain_CodeCollect()
    if !IsObject(draft)
        return
    result := UA_Chain_ValidateAhkCode(draft["code"], UA_Chain_CodeContext())
    UA_Chain_CodeStatus(result["ok"] ? result["message"] : "Not accepted: " result["message"])
}

UA_Chain_CodeTestRun(*) {
    global UA_Chain_CodeStep
    draft := UA_Chain_CodeCollect()
    if !IsObject(draft)
        return
    if UA_Chain_IsRunning()
        return UA_Chain_CodeStatus("A chain is still running. Stop it before testing code.")
    UA_Chain_CodeStatus("Running once against the captured context ...")
    started := A_TickCount
    outcome := UA_Chain_RunAhkCode(draft["code"], UA_Chain_CodeContext(), draft["timeoutMs"])
    detail := Trim(outcome["message"])
    if outcome["ok"]
        UA_Chain_CodeStatus("Ran successfully in " (A_TickCount - started) " ms.")
    else
        UA_Chain_CodeStatus("Failed in " (A_TickCount - started) " ms (exit " outcome["exit"] "): "
            (detail != "" ? detail : "no error message was reported"))
    UA_Chain_CodeStep["code"] := draft["code"]
}

UA_Chain_CodeApplyClick(*) {
    global UA_Chain_CodeApply, UA_Chain_CodeChainId, UA_Chain_CodeStep
    draft := UA_Chain_CodeCollect()
    if !IsObject(draft)
        return
    result := UA_Chain_ValidateAhkCode(draft["code"], UA_Chain_CodeContext())
    if !result["ok"]
        return UA_Chain_CodeStatus("Not applied: " result["message"])
    UA_Chain_CodeClose()
    UA_Chain_CodeApply.Call(draft, UA_Chain_CodeChainId)
}

UA_Chain_CodeClose(*) {
    global UA_Chain_CodeGui, UA_Chain_CodeC, UA_Chain_CodeApply, UA_Chain_CodeChainId, UA_Chain_CodeStep
    g := UA_Chain_CodeGui
    UA_Chain_CodeGui := 0, UA_Chain_CodeC := Map(), UA_Chain_CodeApply := 0
    UA_Chain_CodeChainId := "", UA_Chain_CodeStep := 0
    if IsObject(g)
        g.Destroy()
    return false
}

UA_Chain_EditorRemoveStep(*) {
    chain := UA_Chain_EditorChain()
    global UA_Chain_EditorStepIndex, UA_Chain_EditorDirty
    if !IsObject(chain) || UA_Chain_EditorStepIndex < 1 || UA_Chain_EditorStepIndex > chain["steps"].Length
        return UA_Chain_EditorStatus("Select a step to remove.")
    UA_Chain_EditorApplyStepTiming(false)
    chain["steps"].RemoveAt(UA_Chain_EditorStepIndex)
    UA_Chain_EditorDirty := true
    UA_Chain_EditorRefreshSteps(Min(UA_Chain_EditorStepIndex, chain["steps"].Length))
    UA_Chain_EditorUpdateChainRow()
    UA_Chain_EditorStatus("Step removed. Save changes to apply.")
}

UA_Chain_EditorToggleStep(*) {
    global UA_Chain_EditorStepIndex, UA_Chain_EditorDirty
    chain := UA_Chain_EditorChain()
    if !IsObject(chain) || UA_Chain_EditorStepIndex < 1 || UA_Chain_EditorStepIndex > chain["steps"].Length
        return UA_Chain_EditorStatus("Select a step to enable or disable.")
    UA_Chain_EditorApplyStepTiming(false)
    step := chain["steps"][UA_Chain_EditorStepIndex]
    step["enabled"] := !step["enabled"]
    UA_Chain_EditorDirty := true
    UA_Chain_EditorRefreshSteps(UA_Chain_EditorStepIndex)
    UA_Chain_EditorUpdateChainRow()
    UA_Chain_EditorStatus("Step " (step["enabled"] ? "enabled" : "disabled") ". Save changes to apply.")
}

UA_Chain_EditorMoveStep(from, to) {
    chain := UA_Chain_EditorChain()
    if !IsObject(chain) || from < 1 || from > chain["steps"].Length
        || to < 1 || to > chain["steps"].Length || from = to
        return false
    step := chain["steps"][from]
    chain["steps"].RemoveAt(from)
    chain["steps"].InsertAt(to, step)
    return true
}

UA_Chain_EditorStepUp(*) {
    global UA_Chain_EditorStepIndex, UA_Chain_EditorDirty
    UA_Chain_EditorApplyStepTiming(false)
    if UA_Chain_EditorMoveStep(UA_Chain_EditorStepIndex, UA_Chain_EditorStepIndex - 1) {
        UA_Chain_EditorStepIndex--
        UA_Chain_EditorDirty := true
        UA_Chain_EditorRefreshSteps(UA_Chain_EditorStepIndex)
        UA_Chain_EditorStatus("Step moved up. Save changes to apply.")
    }
}

UA_Chain_EditorStepDown(*) {
    global UA_Chain_EditorStepIndex, UA_Chain_EditorDirty
    UA_Chain_EditorApplyStepTiming(false)
    if UA_Chain_EditorMoveStep(UA_Chain_EditorStepIndex, UA_Chain_EditorStepIndex + 1) {
        UA_Chain_EditorStepIndex++
        UA_Chain_EditorDirty := true
        UA_Chain_EditorRefreshSteps(UA_Chain_EditorStepIndex)
        UA_Chain_EditorStatus("Step moved down. Save changes to apply.")
    }
}

UA_Chain_EditorSave(*) {
    global UA_Chain_EditorDraft, UA_Chain_EditorSelected, UA_Chain_EditorDirty
    if UA_Chain_LoadError != ""
        return UA_Chain_EditorStatus("Configuration error: " UA_Chain_LoadError ". Repair ActionChains.json before saving.")
    if IsObject(UA_Chain_CodeGui)
        return UA_Chain_EditorStatus("Apply or cancel the open AutoHotkey code window before saving.")
    if !UA_Chain_EditorApplyStepTiming(true)
        return
    ; Custom code is only parsed by AutoHotkey itself, so every custom step is
    ; syntax-checked once before the whole draft is committed.
    if UA_Chain_AhkAvailable() {
        for id, chain in UA_Chain_EditorDraft {
            for index, step in chain["steps"] {
                if UA_Chain_StepKind(step) != "ahk"
                    continue
                result := UA_Chain_ValidateAhkCode(step["code"], UA_Chain_EditorContext)
                if !result["ok"]
                    return UA_Chain_EditorStatus("Not saved: '" chain["name"] "' step " index " - " result["message"])
            }
        }
    }
    selectedId := UA_Chain_EditorSelected
    try {
        UA_Chain_Commit(UA_Chain_EditorDraft)
    } catch as err {
        UA_Chain_EditorStatus("Not saved: " err.Message)
        UA_Diag_Record("Action Chains", "Save changes", err)
        return
    }
    UA_Chain_EditorDraft := UA_Chain_CloneChains()
    UA_Chain_EditorSelected := UA_Chain_EditorDraft.Has(selectedId) ? selectedId : ""
    if UA_Chain_EditorSelected = "" {
        for id, chain in UA_Chain_EditorDraft {
            UA_Chain_EditorSelected := id
            break
        }
    }
    UA_Chain_EditorDirty := false
    UA_Chain_EditorRefreshChains()
    UA_Chain_EditorLoadSelected()
    UA_Chain_EditorStatus("Saved. Saved chains are available in action pickers, Action Palette and Settings > Shortcuts (reopen shortcut settings if it is already open).")
}

UA_Chain_EditorRevert(*) {
    global UA_Chain_EditorDraft, UA_Chain_EditorSelected, UA_Chain_EditorDirty
    if UA_Chain_EditorDirty && MsgBox("Discard unsaved action chain changes?", "Action Chains", "YesNo Icon?") != "Yes"
        return
    UA_Chain_EditorDraft := UA_Chain_CloneChains()
    UA_Chain_EditorSelected := ""
    for id, chain in UA_Chain_EditorDraft {
        UA_Chain_EditorSelected := id
        break
    }
    UA_Chain_EditorDirty := false
    UA_Chain_EditorRefreshChains()
    UA_Chain_EditorLoadSelected()
    UA_Chain_EditorStatus("Reverted to saved chains.")
}

UA_Chain_EditorRunSelected(*) {
    global UA_Chain_EditorSelected, UA_Chain_EditorContext
    if UA_Chain_LoadError != "" || UA_Chain_EditorSelected = "" || !UA_Chain_Has(UA_Chain_EditorSelected)
        return UA_Chain_EditorStatus("Save the chain before running it.")
    name := UA_Chain_EditorDraft[UA_Chain_EditorSelected]["name"]
    UA_Chain_EditorStatus("Running saved chain: " name)
    if UA_Action_Invoke(UA_Chain_EditorSelected, UA_Chain_EditorContext)
        UA_Chain_EditorStatus("Chain finished: " name)
    else
        UA_Chain_EditorStatus("Chain did not run or did not complete: " name " (see notifications or Diagnostics)")
}

UA_Chain_EditorListNotify(hwnd, msg, wParam, lParam, subclassId, refData) {
    global UA_Chain_EditorStepListHwnd, UA_Chain_EditorStepList, UA_Chain_EditorDrag, UA_Chain_EditorStepRows
    if msg = 0x0082 ; WM_NCDESTROY
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hwnd, "Ptr", refData, "UPtr", subclassId)
    if msg = 0x004E && UA_Chain_EditorStepListHwnd && lParam
        && NumGet(lParam, 0, "Ptr") = UA_Chain_EditorStepListHwnd
        && NumGet(lParam, A_PtrSize * 2, "Int") = -109 { ; LVN_BEGINDRAG
        row := NumGet(lParam, A_PtrSize = 8 ? 24 : 12, "Int") + 1
        if row >= 1 && row <= UA_Chain_EditorStepRows.Length && IsObject(UA_Chain_EditorStepList) {
            UA_Chain_EditorStepList.Modify(row, "Select")
            UA_Chain_EditorDrag := row
            SetTimer(UA_Chain_EditorDragLoop, -1)
        }
    }
    return DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "Ptr", wParam, "Ptr", lParam, "Ptr")
}

UA_Chain_EditorDragLoop(*) {
    global UA_Chain_EditorDrag, UA_Chain_EditorStepListHwnd, UA_Chain_EditorStepRows
    global UA_Chain_EditorDirty, UA_Chain_EditorStepIndex
    from := UA_Chain_EditorDrag
    hwnd := UA_Chain_EditorStepListHwnd
    UA_Chain_EditorDrag := 0
    if from < 1 || !hwnd || !DllCall("IsWindow", "Ptr", hwnd)
        return
    target := from
    while GetKeyState("LButton", "P") {
        if !DllCall("IsWindow", "Ptr", hwnd)
            return
        MouseGetPos(&mx, &my)
        pt := Buffer(8, 0)
        NumPut("Int", mx, "Int", my, pt)
        DllCall("User32\ScreenToClient", "Ptr", hwnd, "Ptr", pt)
        hit := Buffer(16, 0)
        NumPut("Int", NumGet(pt, 0, "Int"), "Int", NumGet(pt, 4, "Int"), hit)
        index := DllCall("User32\SendMessageW", "Ptr", hwnd, "UInt", 0x1012
            , "Ptr", 0, "Ptr", hit.Ptr, "Int") ; LVM_HITTEST
        if index >= 0 && index < UA_Chain_EditorStepRows.Length
            target := index + 1
        Sleep(20)
    }
    if target != from && UA_Chain_EditorMoveStep(from, target) {
        UA_Chain_EditorStepIndex := target
        UA_Chain_EditorDirty := true
        UA_Chain_EditorRefreshSteps(target)
        UA_Chain_EditorStatus("Step reordered. Save changes to apply.")
    }
}

UA_Chain_EditorClose(*) {
    global UA_Chain_Editor, UA_Chain_EditorC, UA_Chain_EditorRows, UA_Chain_EditorDirty
    global UA_Chain_EditorStepList, UA_Chain_EditorStepListHwnd, UA_Chain_EditorStepRows, UA_Chain_EditorDrag
    global UA_Chain_EditorContext
    if IsObject(UA_Chain_CodeGui)
        UA_Chain_CodeClose()
    if UA_Chain_EditorDirty
        && MsgBox("Discard unsaved action chain changes?", "Action Chains", "YesNo Icon?") != "Yes"
        return true
    g := UA_Chain_Editor
    UA_Chain_Editor := 0, UA_Chain_EditorC := Map(), UA_Chain_EditorRows := []
    UA_Chain_EditorStepList := 0, UA_Chain_EditorStepListHwnd := 0
    UA_Chain_EditorStepRows := [], UA_Chain_EditorDrag := 0, UA_Chain_EditorDirty := false
    UA_Chain_EditorContext := 0
    if IsObject(g)
        g.Destroy()
    return false
}
