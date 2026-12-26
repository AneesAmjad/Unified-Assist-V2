; Native scheduling adapter. No resident timer or service, no stored passwords.
global UA_Auto_TaskUI := Map(), UA_Auto_TaskRows := []
UA_Auto_TaskService() {
    service := ComObject("Schedule.Service")
    service.Connect()
    return service.GetFolder("\")
}

UA_Auto_TaskOwn(task) {
    return SubStr(task.Name, 1, StrLen("UnifiedAssist.Automation.")) = "UnifiedAssist.Automation."
        && task.Definition.RegistrationInfo.Source = "UnifiedAssist.Automation"
}

UA_Auto_TaskCreate(label, exe, args, workDir, schedule, startStamp, interval := 0, extraSteps := 0, macroName := "", workflowSteps := 0) {
    if !UA_ModuleEnabled("Automation")
        throw Error("Automation is disabled.")
    label := Trim(label)
    if label = "" || StrLen(label) > 80 || InStr(label, "`n") || InStr(label, "`r")
        throw Error("Enter a task name (up to 80 characters).")
    steps := []
    if macroName != ""
        UA_Auto_Read(UA_Auto_NamePath(macroName))
    else {
        candidates := workflowSteps is Array ? workflowSteps : [UA_Auto_CommandStep(exe, args, workDir)]
        if !(workflowSteps is Array) && extraSteps is Array
            for step in extraSteps
                candidates.Push(step)
        if candidates.Length < 1 || candidates.Length > 32
            throw Error("Add between 1 and 32 workflow steps.")
        for step in candidates
            steps.Push(UA_Auto_NormalizeTaskStep(step))
    }
    if !(schedule = "Once" || schedule = "Daily" || schedule = "Interval" || schedule = "Manual / event")
        throw Error("Invalid schedule.")
    if schedule != "Manual / event" && (!RegExMatch(startStamp, "^\d{14}$") || startStamp <= A_Now)
        throw Error("Choose a future date and time.")
    if schedule = "Interval" && (!RegExMatch(String(interval), "^\d{1,4}$") || interval < 1 || interval > 1440)
        throw Error("Interval must be between 1 and 1440 minutes.")
    service := ComObject("Schedule.Service"), service.Connect()
    folder := service.GetFolder("\")
    definition := service.NewTask(0)
    definition.RegistrationInfo.Description := label
    definition.RegistrationInfo.Source := "UnifiedAssist.Automation"
    definition.Principal.LogonType := 3 ; interactive token: logged-on account only
    definition.Principal.RunLevel := 0 ; least privilege
    settings := definition.Settings
    settings.Enabled := true
    settings.StartWhenAvailable := false ; do not unexpectedly catch up missed runs
    settings.AllowDemandStart := true
    settings.DisallowStartIfOnBatteries := false
    settings.StopIfGoingOnBatteries := false
    settings.WakeToRun := false
    settings.MultipleInstances := 2 ; ignore new instance
    settings.ExecutionTimeLimit := "PT1H"
    if schedule != "Manual / event" {
        trigger := definition.Triggers.Create(schedule = "Daily" ? 2 : 1)
        trigger.StartBoundary := FormatTime(startStamp, "yyyy-MM-dd") "T" FormatTime(startStamp, "HH:mm:ss")
        trigger.Enabled := true
        if schedule = "Daily"
            trigger.DaysInterval := 1
        if schedule = "Interval"
            trigger.Repetition.Interval := "PT" interval "M"
    }
    taskName := "UnifiedAssist.Automation." A_Now "." Random(100000,999999)
    action := definition.Actions.Create(0)
    ; The worker receives a fixed definition path, never a generated script.
    ; Both single and multi-step commands use the same completion contract.
    taskDir := UA_Auto_TaskDir(taskName)
    if DirExist(taskDir)
        throw Error("Task identifier already exists. Try again.")
    DirCreate(taskDir)
    try {
        definitionPath := taskDir "\task.json"
        if macroName != "" {
            UA_Config_Write(definitionPath, Map("version", 1, "kind", "macro", "name", macroName))
            bridge := A_ScriptDir "\Modules\automationMacroBridge.ahk"
            if !FileExist(bridge)
                throw Error("Scheduled recording bridge is missing.")
            action.Path := A_AhkPath
            action.Arguments := '"' bridge '" "' taskName '"'
        } else {
            UA_Config_Write(definitionPath, Map("version", 1, "steps", steps))
            action.Path := UA_PS_Executable()
            worker := UA_PS_Worker("automation")
            action.Arguments := "-NoLogo -NoProfile -NonInteractive"
                . (UA_PS_AllowBypass() ? " -ExecutionPolicy Bypass" : "")
                . " -File " UA_PS_Quote(worker) " -TaskDir " UA_PS_Quote(taskDir) " -AhkPath " UA_PS_Quote(A_AhkPath)
        }
        action.WorkingDirectory := A_ScriptDir
        return folder.RegisterTaskDefinition(taskName, definition, 2, "", "", 3)
    } catch as err {
        try DirDelete(taskDir, true)
        throw err
    }
}

UA_Auto_TaskDir(taskName) {
    if !RegExMatch(taskName, "^UnifiedAssist\.Automation\.\d{14}\.\d{6}$")
        throw Error("Invalid Automation task identifier.")
    return UA_Auto_Dir() "\Tasks\" taskName
}

; Use the existing provider command item vocabulary, without foreground
; context expansion or interactive action dispatch in an unattended worker.
UA_Auto_CommandStep(exe, args, workDir) {
    if !RegExMatch(exe, "i)^[a-z]:\\.*\.exe$") || !FileExist(exe) || DirExist(exe)
        throw Error("Choose an existing executable by its full local path.")
    if workDir != "" && (!RegExMatch(workDir, "i)^[a-z]:\\") || !DirExist(workDir))
        throw Error("Choose an existing local working folder.")
    if InStr(args, Chr(10)) || InStr(args, Chr(13))
        throw Error("Command arguments must be on one line.")
    return Map("type", "command", "target", exe, "args", args, "workingDir", workDir)
}

UA_Auto_NormalizeTaskStep(step) {
    if !(step is Map)
        throw Error("Invalid workflow step.")
    if step.Get("type", "") = "module"
        return UA_Auto_ModuleStep(step["action"], step["target"], step.Get("args", ""), step.Get("transferOptions", 0))
    if step.Get("type", "") = "command"
        return UA_Auto_CommandStep(step["target"], step.Get("args", ""), step.Get("workingDir", ""))
    throw Error("Unsupported workflow step type.")
}

UA_Auto_TaskControls(g) {
    global UA_Auto_TaskUI
    g.Add("Text", "x30 y52 w565 h36", "Schedule commands, native actions and attended recordings. Events require Unified Assist running.")
    lv := g.Add("ListView", "x30 y92 w565 h150 -Multi", ["Task", "State", "Last result"])
    lv.ModifyCol(1, 290), lv.ModifyCol(2, 95), lv.ModifyCol(3, 150)
    UA_Auto_TaskUI["list"] := lv
    g.Add("Button", "x30 y252 w105 h28", "New task").OnEvent("Click", UA_Auto_TaskNew)
    g.Add("Button", "x141 y252 w105 h28", "Run now").OnEvent("Click", (*) => UA_Auto_TaskManage("run"))
    g.Add("Button", "x252 y252 w119 h28", "Enable / pause").OnEvent("Click", (*) => UA_Auto_TaskManage("toggle"))
    g.Add("Button", "x377 y252 w105 h28", "Stop").OnEvent("Click", (*) => UA_Auto_TaskManage("stop"))
    g.Add("Button", "x488 y252 w107 h28", "Delete").OnEvent("Click", (*) => UA_Auto_TaskManage("delete"))
    g.Add("Button", "x30 y288 w105 h28", "Refresh").OnEvent("Click", UA_Auto_TaskRefresh)
    g.Add("Button", "x141 y288 w130 h28", "Run history").OnEvent("Click", UA_Auto_TaskHistory)
    g.Add("Button", "x277 y288 w150 h28", "Event trigger").OnEvent("Click", UA_Auto_EventEdit)
    g.Add("Button", "x433 y288 w162 h28", "Schedule macro").OnEvent("Click", UA_Auto_MacroSchedule)
    UA_Auto_TaskUI["status"] := g.Add("Text", "x30 y324 w565 h36", "")

}

UA_Auto_TaskRefresh(*) {
    global UA_Auto_TaskUI, UA_Auto_TaskRows
    if !UA_Auto_TaskUI.Has("list")
        return
    lv := UA_Auto_TaskUI["list"], lv.Delete(), UA_Auto_TaskRows := []
    try {
        folder := UA_Auto_TaskService()
        for task in folder.GetTasks(0) {
            if !UA_Auto_TaskOwn(task)
                continue
            state := !task.Enabled ? "Paused" : task.State = 4 ? "Running" : task.State = 2 ? "Queued" : UA_Auto_EventHas(task.Name) ? "Event" : "Ready"
            result := Format("0x{:08X}", task.LastTaskResult & 0xFFFFFFFF)
            lv.Add(, task.Definition.RegistrationInfo.Description, state, result)
            UA_Auto_TaskRows.Push(task.Name)
        }
        UA_Auto_TaskUI["status"].Text := UA_Auto_TaskRows.Length " native task(s). Last result is the Windows task result code."
    } catch as err {
        UA_Auto_TaskUI["status"].Text := "Task Scheduler unavailable: " err.Message
    }
}

UA_Auto_TaskManage(operation, *) {
    global UA_Auto_TaskUI, UA_Auto_TaskRows
    if !UA_ModuleEnabled("Automation")
        return
    row := UA_Auto_TaskUI["list"].GetNext()
    if !row || row > UA_Auto_TaskRows.Length
        return
    try {
        folder := UA_Auto_TaskService(), task := folder.GetTask(UA_Auto_TaskRows[row])
        if !UA_Auto_TaskOwn(task)
            throw Error("Task does not belong to Unified Assist.")
        if operation = "run" {
            if !task.Enabled
                throw Error("Enable this task before running it.")
            if MsgBox("Run this scheduled command now?", "Automation", "YesNo Icon!") = "Yes"
                task.Run("")
        } else if operation = "toggle"
            task.Enabled := !task.Enabled
        else if operation = "stop" {
            if MsgBox("Stop running instances of this task? Child processes may continue.", "Automation", "YesNo Icon!") = "Yes"
                task.Stop(0)
        } else if operation = "delete" {
            if task.State = 4 || task.State = 2
                throw Error("Stop the task before deleting it.")
            if MsgBox("Delete this scheduled task and its local history?", "Automation", "YesNo Icon!") = "Yes" {
                ownedName := task.Name
                folder.DeleteTask(ownedName, 0)
                try UA_Auto_EventRemove(ownedName)
                try {
                    ownedDir := UA_Auto_TaskDir(ownedName)
                    if DirExist(ownedDir)
                        DirDelete(ownedDir, true)
                }
            }
        }
        UA_Auto_TaskRefresh()
    } catch as err {
        UA_Auto_TaskUI["status"].Text := err.Message
    }
}

UA_Auto_TaskNew(*) {
    global UA_Auto_Gui
    g := Gui("+Owner" UA_Auto_Gui.Hwnd, "New scheduled task")
    Theme.ApplyWindow(g)
    g.MarginX := 14, g.MarginY := 12
    steps := []
    g.Add("Text",, "Name")
    label := g.Add("Edit", "w540")
    g.Add("Text", "w540", "Add commands or native Unified Assist actions. Steps run in order and stop on failure.")
    stepButton := g.Add("Button", "w220", "Configure steps (0)")
    stepButton.OnEvent("Click", (*) => UA_Auto_TaskEditSteps(g, steps, stepButton))
    g.Add("Text",, "Schedule")
    kind := g.Add("DropDownList", "w150 Choose1", ["Once", "Daily", "Interval", "Manual / event"])
    g.Add("Text", "x+12", "Interval minutes")
    interval := g.Add("Edit", "x+8 w80 Number", "30")
    g.Add("Text", "xm", "First run (local time; defaults to 30 minutes from now)")
    when := g.Add("DateTime", "w300 Choose" DateAdd(A_Now, 30, "Minutes"), "yyyy-MM-dd HH:mm:ss")
    g.Add("Text", "w540", "Runs only while logged on. Missed runs are skipped; overlapping runs are ignored. Scheduled runs: 1-hour limit.")
    g.Add("Button", "w130 Default", "Create task").OnEvent("Click", (*) => UA_Auto_TaskSave(g, label, kind, when, interval, steps))
    g.Add("Button", "x+8 w100", "Cancel").OnEvent("Click", (*) => g.Destroy())
    g.OnEvent("Close", (*) => g.Destroy())
    Theme.ApplyControls(g)
    Theme.SetControlTheme(when.Hwnd, "DarkMode_Explorer")
    g.Show()
}

UA_Auto_TaskPick(control) {
    path := FileSelect(1, , "Select executable", "Executable (*.exe)")
    if path != ""
        control.Value := path
}

UA_Auto_TaskSave(g, label, kind, when, interval, steps) {
    try {
        if !steps.Length
            throw Error("Configure at least one step first.")
        if MsgBox("Create this authorized workflow under your Windows account? Native actions require Unified Assist running.", "Automation", "YesNo Icon!") != "Yes"
            return
        schedule := kind.Text
        task := UA_Auto_TaskCreate(label.Value, "", "", "", schedule, when.Value, interval.Value, 0, "", steps)
        name := task.Name
        g.Destroy()
        UA_Auto_TaskRefresh()
        if schedule = "Manual / event"
            UA_Auto_EventEditFor(name)
    } catch as err {
        MsgBox(err.Message, "Automation", 48)
    }
}


UA_Auto_TaskEditSteps(owner, steps, button) {
    g := Gui("+Owner" owner.Hwnd, "Workflow steps")
    Theme.ApplyWindow(g)
    g.MarginX := 14, g.MarginY := 12
    draft := UA_Item_Clone(steps)
    g.Add("Text", "w540", "Steps run sequentially. Native actions use the existing module and wait for completion.")
    lv := g.Add("ListView", "w540 r5 -Multi", ["#", "Action", "Source / executable"])
    lv.ModifyCol(1, 40), lv.ModifyCol(2, 190), lv.ModifyCol(3, 290)
    g.Add("Text",, "Action type")
    types := ["Command"]
    for actionName in UA_Auto_ModuleActions()
        types.Push(actionName)
    kind := g.Add("DropDownList", "w250 Choose1", types)
    sourceLabel := g.Add("Text", "w540", "Executable")
    source := g.Add("Edit", "w320")
    g.Add("Button", "x+6 w100", "Browse file").OnEvent("Click", (*) => UA_Auto_TaskStepPick(source, kind))
    folderButton := g.Add("Button", "x+6 w100", "Browse folder")
    folderButton.OnEvent("Click", (*) => UA_Auto_TaskFolderPick(source))
    destLabel := g.Add("Text", "xm w540", "Arguments")
    args := g.Add("Edit", "w540")
    workLabel := g.Add("Text", "w540", "Working folder")
    work := g.Add("Edit", "w540")
    fields := Map("kind", kind, "source", source, "args", args, "work", work, "sourceLabel", sourceLabel,
        "destLabel", destLabel, "workLabel", workLabel, "folderButton", folderButton)
    kind.OnEvent("Change", (*) => UA_Auto_TaskStepFields(fields))
    g.Add("Button", "w100", "Add").OnEvent("Click", (*) => UA_Auto_TaskStepChange("add", draft, lv, fields))
    g.Add("Button", "x+8 w100", "Replace").OnEvent("Click", (*) => UA_Auto_TaskStepChange("replace", draft, lv, fields))
    g.Add("Button", "x+8 w100", "Remove").OnEvent("Click", (*) => UA_Auto_TaskStepChange("remove", draft, lv, fields))
    g.Add("Button", "x+8 w100", "Move up").OnEvent("Click", (*) => UA_Auto_TaskStepChange("up", draft, lv, fields))
    g.Add("Button", "x+8 w100", "Move down").OnEvent("Click", (*) => UA_Auto_TaskStepChange("down", draft, lv, fields))
    lv.OnEvent("ItemSelect", (ctrl, row, selected) => UA_Auto_TaskStepSelect(draft, row, selected, fields))
    g.Add("Button", "xm y+14 w120", "Apply").OnEvent("Click", (*) => UA_Auto_TaskStepApply(g, steps, draft, button))
    g.Add("Button", "x+8 w100", "Cancel").OnEvent("Click", (*) => g.Destroy())
    g.OnEvent("Close", (*) => g.Destroy())
    UA_Auto_TaskStepList(lv, draft)
    UA_Auto_TaskStepFields(fields)
    Theme.ApplyControls(g)
    g.Show()
}

UA_Auto_TaskStepPick(control, kind) {
    if kind.Value = 1
        UA_Auto_TaskPick(control)
    else {
        path := FileSelect(1,, "Choose source file")
        if path != ""
            control.Value := path
    }
}

UA_Auto_TaskFolderPick(control) {
    path := DirSelect(,, "Choose source folder")
    if path != ""
        control.Value := path
}

UA_Auto_TaskStepFields(fields) {
    choice := fields["kind"].Value
    fields["sourceLabel"].Text := choice = 1 ? "Executable" : choice = 3 ? "Archive file (RAR, ZIP, 7Z)" : "Source file or folder"
    fields["destLabel"].Text := choice = 1 ? "Arguments (no passwords or tokens)" : choice = 2 ? "Output archive (.rar full path)" : choice = 3 ? "Extracts into a unique folder beside the archive" : "Existing destination folder"
    fields["args"].Enabled := choice != 3
    fields["work"].Enabled := choice = 1
    fields["workLabel"].Text := choice = 1 ? "Working folder" : "Working folder (not used for native actions)"
    fields["folderButton"].Enabled := choice = 2 || choice >= 4
}

UA_Auto_TaskStepFromFields(fields) {
    choice := fields["kind"].Value
    if choice = 1
        return UA_Auto_CommandStep(fields["source"].Value, fields["args"].Value, fields["work"].Value)
    return UA_Auto_ModuleStep(UA_Auto_ModuleKey(choice - 1), fields["source"].Value, fields["args"].Value)
}

UA_Auto_TaskStepList(lv, steps) {
    lv.Delete()
    for idx, step in steps {
        description := step["type"] = "module" ? UA_Auto_ModuleActions()[UA_Auto_ModuleChoice(step["action"])] : "Command"
        lv.Add(, idx, description, step["target"])
    }
}

UA_Auto_TaskStepSelect(steps, row, selected, fields) {
    if !selected || row < 1 || row > steps.Length
        return
    step := steps[row]
    fields["kind"].Choose(step["type"] = "module" ? UA_Auto_ModuleChoice(step["action"]) + 1 : 1)
    fields["source"].Value := step["target"], fields["args"].Value := step.Get("args", ""), fields["work"].Value := step.Get("workingDir", "")
    UA_Auto_TaskStepFields(fields)
}

UA_Auto_TaskStepChange(operation, steps, lv, fields) {
    row := lv.GetNext()
    try {
        if operation = "add" {
            if steps.Length >= 32
                throw Error("Maximum 32 steps per workflow.")
            steps.Push(UA_Auto_TaskStepFromFields(fields))
            row := steps.Length
        } else if !row || row > steps.Length
            return
        else if operation = "replace"
            steps[row] := UA_Auto_TaskStepFromFields(fields)
        else if operation = "remove" {
            steps.RemoveAt(row)
            row := Min(row, steps.Length)
        } else {
            other := operation = "up" ? row - 1 : row + 1
            if other < 1 || other > steps.Length
                return
            temp := steps[row], steps[row] := steps[other], steps[other] := temp, row := other
        }
        UA_Auto_TaskStepList(lv, steps)
        if row
            lv.Modify(row, "Select Focus Vis")
    } catch as err {
        MsgBox(err.Message, "Automation", 48)
    }
}

UA_Auto_TaskStepApply(g, steps, draft, button) {
    while steps.Length
        steps.Pop()
    for step in draft
        steps.Push(step)
    button.Text := "Configure steps (" steps.Length ")"
    g.Destroy()
}

UA_Auto_TaskHistory(*) {
    global UA_Auto_TaskUI, UA_Auto_TaskRows, UA_Auto_Gui
    row := UA_Auto_TaskUI["list"].GetNext()
    if !row || row > UA_Auto_TaskRows.Length
        return
    try {
        folder := UA_Auto_TaskService(), task := folder.GetTask(UA_Auto_TaskRows[row])
        if !UA_Auto_TaskOwn(task)
            throw Error("Task does not belong to Unified Assist.")
        g := Gui("+Owner" UA_Auto_Gui.Hwnd, "Task run history")
        Theme.ApplyWindow(g)
        g.Add("Text", "w620", task.Definition.RegistrationInfo.Description)
        g.Add("Text", "w620", "Last native result: " Format("0x{:08X}", task.LastTaskResult & 0xFFFFFFFF))
        lv := g.Add("ListView", "w620 r10 -Multi", ["Started", "Result", "Step", "Exit code"])
        lv.ModifyCol(1, 220), lv.ModifyCol(2, 150), lv.ModifyCol(3, 100), lv.ModifyCol(4, 120)
        historyDir := UA_Auto_TaskDir(task.Name) "\History"
        entries := []
        if DirExist(historyDir) {
            Loop Files, historyDir "\*.json", "F" {
                if A_LoopFileSize > 32768
                    continue
                try {
                    entry := Json.parse(FileRead(A_LoopFileFullPath, "UTF-8"), false, true)
                    if entry is Map
                        entries.Push(entry)
                }
            }
        }
        ; Sort on the actual start time, not filesystem enumeration order.
        for entry in entries {
            state := entry.Get("status", "")
            if state = "Running" && task.State != 4 && task.State != 2
                state := "Interrupted / unknown"
            lv.Add(, entry.Get("started", ""), state, entry.Get("step", ""), entry.Get("exitCode", ""))
        }
        lv.ModifyCol(1, "SortDesc")
        if !entries.Length
            g.Add("Text", "w620", "No worker history yet. Legacy tasks expose their last result in Windows Task Scheduler.")
        g.Add("Button", "w100", "Close").OnEvent("Click", (*) => g.Destroy())
        g.OnEvent("Close", (*) => g.Destroy())
        Theme.ApplyControls(g)
        g.Show()
    } catch as err {
        MsgBox(err.Message, "Automation", 48)
    }
}


UA_Auto_MacroSchedule(*) {
    global UA_Auto_Gui
    names := []
    Loop Files, UA_Auto_Dir() "\*.json", "F" {
        SplitPath(A_LoopFileName,,,, &name)
        try {
            UA_Auto_NamePath(name)
            names.Push(name)
        }
    }
    if !names.Length {
        MsgBox("Save a recording first, then schedule it by name.", "Automation")
        return
    }
    g := Gui("+Owner" UA_Auto_Gui.Hwnd, "Schedule recording")
    Theme.ApplyWindow(g)
    g.MarginX := 14, g.MarginY := 12
    g.Add("Text", "w500", "The recording will request approval when due. It never runs silently.")
    g.Add("Text",, "Task name")
    label := g.Add("Edit", "w500", "Replay saved recording")
    g.Add("Text",, "Saved recording")
    recording := g.Add("DropDownList", "w500 Choose1", names)
    g.Add("Text",, "Schedule")
    kind := g.Add("DropDownList", "w150 Choose1", ["Once", "Daily", "Interval", "Manual / event"])
    g.Add("Text", "x+12", "Interval minutes")
    interval := g.Add("Edit", "x+8 w80 Number", "30")
    g.Add("Text", "xm", "First run (local time)")
    when := g.Add("DateTime", "w300 Choose" DateAdd(A_Now, 30, "Minutes"), "yyyy-MM-dd HH:mm:ss")
    g.Add("Text", "w500", "Unified Assist must be running. You have 60 seconds to approve, then three seconds to restore the starting desktop.")
    g.Add("Button", "w130 Default", "Create schedule").OnEvent("Click", (*) => UA_Auto_MacroScheduleSave(g, label, recording, kind, interval, when))
    g.Add("Button", "x+8 w100", "Cancel").OnEvent("Click", (*) => g.Destroy())
    g.OnEvent("Close", (*) => g.Destroy())
    Theme.ApplyControls(g)
    Theme.SetControlTheme(when.Hwnd, "DarkMode_Explorer")
    g.Show()
}

UA_Auto_MacroScheduleSave(g, label, recording, kind, interval, when) {
    try {
        if MsgBox("Schedule this recording to request approval at the selected time?", "Automation", "YesNo Icon!") != "Yes"
            return
        schedule := kind.Text
        task := UA_Auto_TaskCreate(label.Value, "", "", "", schedule, when.Value, interval.Value, [], recording.Text)
        name := task.Name
        g.Destroy()
        UA_Auto_TaskRefresh()
        if schedule = "Manual / event"
            UA_Auto_EventEditFor(name)
    } catch as err {
        MsgBox(err.Message, "Automation", 48)
    }
}
