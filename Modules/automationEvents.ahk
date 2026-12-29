; Optional event rules reference the existing Windows Task Scheduler tasks.
; Reuse the provider foreground hook and Floater's stable folder snapshots.
; No separate daemon, no input hooks and no polling with zero active rules.
global UA_Auto_EventRules := Map(), UA_Auto_EventStates := Map(), UA_Auto_EventPending := Map()
global UA_Auto_EventLoaded := false, UA_Auto_EventBusy := false

UA_Auto_EventPath() => UA_Auto_Dir() "\EventTriggers.json"

UA_Auto_EventRule(kind, target, cooldown := 30) {
    if !RegExMatch(String(cooldown), "^\d{1,4}$") || cooldown < 5 || cooldown > 3600
        throw Error("Cooldown must be 5–3600 seconds.")
    target := Trim(target)
    if kind = "folder" {
        target := UA_Auto_LocalPath(target)
        ; A shallow local folder only. Shared snapshot code ignores temp files.
        if !DirExist(target)
            throw Error("Choose an existing local folder.")
    } else if kind = "launch" || kind = "activate" {
        if !RegExMatch(target, 'i)^[^\\/:*?<>|"\r\n]+\.exe$')
            throw Error("Enter an executable name, for example notepad.exe.")
        target := StrLower(target)
    } else
        throw Error("Unknown trigger.")
    return Map("kind", kind, "target", target, "cooldown", Integer(cooldown))
}

UA_Auto_EventsStart(*) {
    global UA_Auto_EventRules, UA_Auto_EventStates, UA_Auto_EventLoaded
    if !UA_ModuleEnabled("Automation")
        return
    if !UA_Auto_EventLoaded {
        try {
            path := UA_Auto_EventPath()
            if FileExist(path) {
                if FileGetSize(path) > 65536
                    throw Error("Event configuration exceeds the size limit.")
                data := Json.parse(FileRead(path, "UTF-8"), false, true)
                if !(data is Map) || data.Get("version", 0) != 1 || !(data.Get("rules", 0) is Map) || data["rules"].Count > 20
                    throw Error("Invalid event configuration.")
                validated := Map()
                for taskName, rule in data["rules"] {
                    UA_Auto_TaskDir(taskName)
                    ; A disconnected folder may become available later.
                    if rule.Get("kind", "") = "folder" && !DirExist(rule["target"]) {
                        target := UA_Auto_LocalPath(rule["target"])
                        cooldown := rule["cooldown"]
                        if !IsInteger(cooldown) || cooldown < 5 || cooldown > 3600
                            throw Error("Invalid folder cooldown.")
                        validated[taskName] := Map("kind", "folder", "target", target, "cooldown", cooldown)
                    } else
                        validated[taskName] := UA_Auto_EventRule(rule["kind"], rule["target"], rule["cooldown"])
                }
                UA_Auto_EventRules := validated
            }
            UA_Auto_EventLoaded := true
        } catch {
            UA_Diag_Record("Automation", "Load event triggers", "Event configuration could not be loaded. Existing file was preserved.")
            return
        }
    }
    UA_Auto_EventStates := Map()
    UA_Auto_EventsUpdateTimer()
    UA_Auto_EventForeground(WinExist("A"))
}

UA_Auto_EventsStop(*) {
    global UA_Auto_EventStates, UA_Auto_EventPending
    SetTimer(UA_Auto_EventTick, 0)
    SetTimer(UA_Auto_EventFlush, 0)
    UA_Auto_EventStates := Map(), UA_Auto_EventPending := Map()
}

UA_Auto_EventsUpdateTimer() {
    global UA_Auto_EventRules
    polling := false
    if UA_ModuleEnabled("Automation")
        for _, rule in UA_Auto_EventRules
            if rule["kind"] != "activate" {
                polling := true
                break
            }
    SetTimer(UA_Auto_EventTick, polling ? 3000 : 0)
}

UA_Auto_EventHas(taskName) {
    global UA_Auto_EventRules
    return UA_Auto_EventRules.Has(taskName)
}

UA_Auto_EventPersist(next) {
    global UA_Auto_EventRules, UA_Auto_EventLoaded, UA_Auto_EventStates, UA_Auto_EventPending
    if !UA_Auto_EventLoaded
        throw Error("Fix the event configuration before editing.")
    if next.Count > 20
        throw Error("Maximum 20 event triggers.")
    UA_Config_Write(UA_Auto_EventPath(), Map("version", 1, "rules", next))
    UA_Auto_EventRules := next
    UA_Auto_EventStates := Map(), UA_Auto_EventPending := Map()
    UA_Auto_EventsUpdateTimer()
    UA_Auto_EventForeground(WinExist("A"))
}

UA_Auto_EventRemove(taskName) {
    global UA_Auto_EventRules
    if !UA_Auto_EventRules.Has(taskName)
        return
    next := UA_Auto_EventRules.Clone()
    next.Delete(taskName)
    UA_Auto_EventPersist(next)
}

UA_Auto_EventState(taskName) {
    global UA_Auto_EventStates
    if !UA_Auto_EventStates.Has(taskName)
        UA_Auto_EventStates[taskName] := Map("ready", false, "last", 0, "matched", false, "known", Map(), "pending", Map())
    return UA_Auto_EventStates[taskName]
}

UA_Auto_EventQueue(taskName, rule, state) {
    global UA_Auto_EventPending
    now := A_TickCount
    if state["last"] && now - state["last"] < rule["cooldown"] * 1000
        return
    state["last"] := now
    UA_Auto_EventPending[taskName] := true
    SetTimer(UA_Auto_EventFlush, -100)
}

UA_Auto_EventFlush(*) {
    global UA_Auto_EventPending, UA_Auto_EventRules
    pending := UA_Auto_EventPending
    UA_Auto_EventPending := Map()
    if !UA_ModuleEnabled("Automation")
        return
    ; Events during interactive recording/playback are skipped, never queued.
    if UA_Auto_Active()
        return
    for taskName, _ in pending {
        if !UA_Auto_EventRules.Has(taskName)
            continue
        try {
            task := UA_Auto_TaskService().GetTask(taskName)
            if UA_Auto_TaskOwn(task) && task.Enabled && task.State != 4 && task.State != 2
                task.Run("")
        } catch {
            ; Stable category only, no file contents or paths in diagnostics.
            UA_Diag_Record("Automation", "Event trigger", "A configured task was unavailable or could not start.")
        }
    }
}

; Called from the existing foreground event hook. No COM or filesystem work here.
UA_Auto_EventForeground(hwnd) {
    global UA_Auto_EventRules
    if !UA_ModuleEnabled("Automation") || !UA_Auto_EventRules.Count
        return
    exe := ""
    try exe := StrLower(WinGetProcessName("ahk_id " hwnd))
    if exe = ""
        return
    for taskName, rule in UA_Auto_EventRules {
        if rule["kind"] != "activate"
            continue
        state := UA_Auto_EventState(taskName), matched := exe = rule["target"]
        if state["ready"] && matched && !state["matched"]
            UA_Auto_EventQueue(taskName, rule, state)
        state["ready"] := true, state["matched"] := matched
    }
}

UA_Auto_EventFileSnapshot(folder) {
    snapshot := UA_FP_ExportSnapshot(folder, false, [])
    files := Map()
    for key, entry in snapshot
        if !InStr(entry["signature"], "|directory")
            files[key] := entry
    return files
}

; Pure stable-change detector: baseline existing files, require two matching
; observations of new/modified files, and acknowledge deletes without firing.
UA_Auto_EventStable(state, current) {
    if !state["ready"] {
        state["known"] := current.Clone(), state["pending"] := Map(), state["ready"] := true
        return false
    }
    known := state["known"], pending := state["pending"], changed := false
    for key, entry in current {
        signature := entry["signature"]
        if known.Has(key) && known[key]["signature"] = signature {
            if pending.Has(key)
                pending.Delete(key)
            continue
        }
        if !pending.Has(key) || pending[key] != signature {
            pending[key] := signature
            continue
        }
        changed := true
        known[key] := entry
        pending.Delete(key)
    }
    for key in known.Clone()
        if !current.Has(key)
            known.Delete(key)
    for key in pending.Clone()
        if !current.Has(key)
            pending.Delete(key)
    return changed
}

UA_Auto_ProcessRunning(target, results) {
    if !results.Has(target)
        results[target] := !!ProcessExist(target)
    return results[target]
}

UA_Auto_EventTick(*) {
    global UA_Auto_EventRules, UA_Auto_EventBusy, UA_Auto_EventStates
    if UA_Auto_EventBusy || !UA_ModuleEnabled("Automation")
        return
    UA_Auto_EventBusy := true
    try {
        ; Share one snapshot per folder per tick even when several tasks watch it.
        snapshots := Map(), processes := Map()
        rules := UA_Auto_EventRules
        for taskName, rule in rules {
            if ObjPtr(rules) != ObjPtr(UA_Auto_EventRules)
                return
            if rule["kind"] = "activate"
                continue
            state := UA_Auto_EventState(taskName)
            try {
                if rule["kind"] = "launch" {
                    matched := UA_Auto_ProcessRunning(rule["target"], processes)
                    if state["ready"] && matched && !state["matched"]
                        UA_Auto_EventQueue(taskName, rule, state)
                    state["ready"] := true, state["matched"] := matched
                } else {
                    folder := rule["target"], key := StrLower(folder)
                    if !DirExist(folder) {
                        state["ready"] := false
                        continue
                    }
                    if !snapshots.Has(key)
                        snapshots[key] := UA_Auto_EventFileSnapshot(folder)
                    if ObjPtr(rules) != ObjPtr(UA_Auto_EventRules) || !UA_ModuleEnabled("Automation")
                        return
                    if UA_Auto_EventStable(state, snapshots[key])
                        UA_Auto_EventQueue(taskName, rule, state)
                }
            } catch {
                ; Reset after unavailable folders instead of replaying stale changes.
                state["ready"] := false
            }
        }
    } finally UA_Auto_EventBusy := false
}

UA_Auto_EventEdit(*) {
    global UA_Auto_TaskUI, UA_Auto_TaskRows
    row := UA_Auto_TaskUI["list"].GetNext()
    if !row || row > UA_Auto_TaskRows.Length {
        MsgBox("Select a scheduled task first.", "Automation")
        return
    }
    UA_Auto_EventEditFor(UA_Auto_TaskRows[row])
}

UA_Auto_EventEditFor(taskName) {
    global UA_Auto_Gui, UA_Auto_EventRules
    try {
        task := UA_Auto_TaskService().GetTask(taskName)
        if !UA_Auto_TaskOwn(task)
            throw Error("Task does not belong to Unified Assist.")
        UA_Auto_TaskDir(taskName)
        g := Gui("+Owner" UA_Auto_Gui.Hwnd, "Event trigger")
        Theme.ApplyWindow(g)
        g.MarginX := 14, g.MarginY := 12
        current := UA_Auto_EventRules.Get(taskName, Map())
        selected := current.Get("kind", "") = "folder" ? 2 : current.Get("kind", "") = "launch" ? 3 : current.Get("kind", "") = "activate" ? 4 : 1
        g.Add("Text", "w510", task.Definition.RegistrationInfo.Description)
        g.Add("Text",, "Trigger")
        kind := g.Add("DropDownList", "w510 Choose" selected, ["None", "New / changed file", "Application starts", "Application becomes active"])
        label := g.Add("Text", "w510", "Folder or executable name")
        target := g.Add("Edit", "w390", current.Get("target", ""))
        browse := g.Add("Button", "x+8 w110", "Browse folder")
        browse.OnEvent("Click", (*) => UA_Auto_TaskFolderPick(target))
        g.Add("Text", "xm", "Cooldown (seconds)")
        cooldown := g.Add("Edit", "w100 Number", current.Get("cooldown", 30))
        g.Add("Text", "w510", "Events run only while Unified Assist is open. Existing files/apps do not trigger at startup. Folder watch is nonrecursive; keep workflow outputs outside the watched folder.")
        g.Add("Text", "w510", "Changes are coalesced; busy, paused or cooldown events are skipped. App-start detection checks every three seconds.")
        kind.OnEvent("Change", (*) => UA_Auto_EventFields(kind, label, target, browse, cooldown))
        g.Add("Button", "w130 Default", "Save trigger").OnEvent("Click", (*) => UA_Auto_EventSave(g, taskName, kind, target, cooldown))
        g.Add("Button", "x+8 w100", "Cancel").OnEvent("Click", (*) => g.Destroy())
        g.OnEvent("Close", (*) => g.Destroy())
        UA_Auto_EventFields(kind, label, target, browse, cooldown)
        Theme.ApplyControls(g)
        g.Show()
    } catch as err {
        MsgBox(err.Message, "Automation", 48)
    }
}

UA_Auto_EventFields(kind, label, target, browse, cooldown) {
    label.Text := kind.Value = 2 ? "Watch folder (full local path)" : "Executable name (e.g. notepad.exe)"
    target.Enabled := kind.Value != 1
    browse.Enabled := kind.Value = 2
    cooldown.Enabled := kind.Value != 1
}

UA_Auto_EventSave(g, taskName, kind, target, cooldown) {
    global UA_Auto_EventRules
    try {
        next := UA_Auto_EventRules.Clone()
        if kind.Value = 1 {
            if next.Has(taskName)
                next.Delete(taskName)
        } else {
            types := ["folder", "launch", "activate"]
            next[taskName] := UA_Auto_EventRule(types[kind.Value - 1], target.Value, cooldown.Value)
            if MsgBox("Enable this event trigger? It can start the configured task automatically whenever the event occurs.", "Automation", "YesNo Default2 Icon!") != "Yes"
                return
        }
        UA_Auto_EventPersist(next)
        g.Destroy()
        UA_Auto_TaskRefresh()
    } catch as err {
        MsgBox(err.Message, "Automation", 48)
    }
}
