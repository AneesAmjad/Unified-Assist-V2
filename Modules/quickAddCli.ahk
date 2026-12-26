; Obsidian QuickAdd adapter. Action Engine and Quick Capture use the same
; asynchronous bridge; no simulated Obsidian keystrokes or duplicate template
; logic. The Windows worker receives data via JSON, never command-shell text.
global UA_QA_Jobs := Map()
global UA_QA_PickerGui := 0
global UA_QA_PickerOwner := 0
global UA_QA_LastFile := ""

UA_QA_VaultSelector() {
    settings := UA_QC_ReadSettings(false)
    vault := RTrim(settings.Get("vault", ""), "\")
    if !DirExist(vault "\.obsidian")
        throw Error("Select an existing Obsidian vault in Quick Capture settings.")
    name := Trim(settings.Get("quickAddVault", ""))
    if name = "" {
        SplitPath(vault, &name)
    }
    return name
}

UA_QA_UrlEncode(value) {
    utf8Bytes := Buffer(StrPut(value, "UTF-8"), 0)
    StrPut(value, utf8Bytes, "UTF-8")
    out := ""
    Loop utf8Bytes.Size - 1 {
        byte := NumGet(utf8Bytes, A_Index - 1, "UChar")
        if (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
            || (byte >= 48 && byte <= 57) || InStr("-._~", Chr(byte))
            out .= Chr(byte)
        else
            out .= "%" Format("{:02X}", byte)
    }
    return out
}

UA_QA_OpenVault(*) {
    try {
        name := UA_QA_VaultSelector()
        Run("obsidian://open?vault=" UA_QA_UrlEncode(name))
        return true
    } catch as err {
        UA_QA_Notify("Cannot open Obsidian vault: " err.Message)
        return false
    }
}

UA_QA_OpenNativePicker(*) {
    ; Open the configured vault first, so the native QuickAdd dialog is visible
    ; in the correct Obsidian window. The CLI command is dispatched asynchronously.
    try {
        config := UA_QA_CliSettings()
        vault := config["vault"]
        if InStr(vault, '"')
            throw Error("The Obsidian vault selector contains an invalid quote.")
        Run("obsidian://open?vault=" UA_QA_UrlEncode(vault))
        ; Restore hidden and minimized Obsidian windows before showing QuickAdd.
        previousHidden := A_DetectHiddenWindows
        DetectHiddenWindows(true)
        try {
            if !WinWait("ahk_exe Obsidian.exe", , 15)
                throw Error("Obsidian did not start.")
            window := 0
            for candidate in WinGetList("ahk_exe Obsidian.exe") {
                title := WinGetTitle("ahk_id " candidate)
                if title = ""
                    continue
                if !window
                    window := candidate
                if InStr(StrLower(title), StrLower(vault)) {
                    window := candidate
                    break
                }
            }
            if !window
                throw Error("No Obsidian application window was found.")
            WinShow("ahk_id " window)
            if WinGetMinMax("ahk_id " window) = -1
                WinRestore("ahk_id " window)
            WinActivate("ahk_id " window)
            if !WinWaitActive("ahk_id " window, , 6)
                throw Error("Could not activate Obsidian.")
        } finally
            DetectHiddenWindows(previousHidden)
        Run('"' config["cli"] '" "vault=' vault '" command id=quickadd:runQuickAdd', , "Hide")
        return true
    } catch as err {
        UA_Diag_Record("QuickAdd", "Open native QuickAdd picker", err)
        UA_QA_Notify("Could not open Obsidian QuickAdd: " err.Message, 4500)
        return false
    }
}

UA_QA_OpenLast(*) {
    global UA_QA_LastFile
    if UA_QA_LastFile = "" {
        UA_QA_Notify("No confirmed QuickAdd destination in this session.")
        return false
    }
    try {
        name := UA_QA_VaultSelector()
        relativeFilePath := StrReplace(UA_QA_LastFile, "\", "/")
        if relativeFilePath = "" || InStr(relativeFilePath, ":") || InStr(relativeFilePath, "..")
            throw Error("QuickAdd returned an invalid vault-relative path.")
        Run("obsidian://open?vault=" UA_QA_UrlEncode(name)
            "&file=" UA_QA_UrlEncode(relativeFilePath))
        return true
    } catch as err {
        UA_QA_Notify("Cannot open QuickAdd result: " err.Message)
        return false
    }
}

UA_QA_CliSettings() {
    settings := UA_QC_ReadSettings(false)
    vault := RTrim(Trim(settings.Get("vault", "")), "\")
    if vault = "" || !DirExist(vault "\.obsidian")
        throw Error("Configure a valid Obsidian vault in Quick Capture settings.")
    cli := Trim(settings.Get("quickAddCli", ""))
    if cli = ""
        cli := EnvGet("LOCALAPPDATA") "\Obsidian\Obsidian.com"
    if !FileExist(cli)
        throw Error("Obsidian CLI executable not found. Enable Obsidian CLI and select Obsidian.com in Quick Capture settings.")
    SplitPath(vault, &vaultName)
    selector := Trim(settings.Get("quickAddVault", ""))
    if selector = ""
        selector := vaultName
    return Map("cli", cli, "vault", selector, "vaultPath", vault)
}

UA_QA_Start(command, payload, callback) {
    global UA_QA_Jobs
    requestPath := ""
    try {
        config := UA_QA_CliSettings()
        request := Map("command", command, "cli", config["cli"],
            "vault", config["vault"], "vaultPath", config["vaultPath"])
        for key, value in payload
            request[key] := value
        id := FormatTime(, "yyyyMMdd-HHmmss") "-" Format("{:04}", Random(0, 9999)) "-" A_TickCount
        prefix := A_Temp "\UA_QuickAdd-" id
        requestPath := prefix "-request.json"
        responsePath := prefix "-response.json"
        FileAppend(Json.stringify(request), requestPath, "UTF-8-RAW")
        Run(UA_PS_WorkerCommand("quickadd", requestPath, responsePath), , "Hide", &pid)
        UA_QA_Jobs[id] := Map("callback", callback, "start", A_TickCount, "pid", pid,
            "request", requestPath, "response", responsePath)
        SetTimer(UA_QA_Poll, 130)
        return true
    } catch as err {
        if requestPath != ""
            try FileDelete(requestPath)
        callback.Call(Map("ok", false, "error", err.Message))
        return false
    }
}

UA_QA_Poll(*) {
    global UA_QA_Jobs
    completed := []
    for id, job in UA_QA_Jobs {
        response := job["response"]
        if FileExist(response) {
            try {
                data := Json.parse(FileRead(response, "UTF-8"))
                if !(data is Map)
                    throw Error("Invalid QuickAdd bridge response.")
            } catch as err
                data := Map("ok", false, "error", "Could not parse CLI response: " err.Message)
            completed.Push(Map("id", id, "job", job, "data", data))
        } else if (A_TickCount - job["start"]) > 23000 {
            completed.Push(Map("id", id, "job", job, "data",
                Map("ok", false, "error",
                    "QuickAdd response timed out; outcome uncertain. The capture backup was kept.")))
        }
    }
    ; Remove completed jobs before invoking callbacks, which may start a new
    ; request (for example Refresh in the choices picker).
    for entry in completed {
        job := entry["job"], id := entry["id"]
        UA_QA_Jobs.Delete(id)
        for temporaryPath in [job["request"], job["response"]] {
            try FileDelete(temporaryPath)
            try FileDelete(temporaryPath ".partial")
        }
    }
    if !UA_QA_Jobs.Count
        SetTimer(UA_QA_Poll, 0)
    for entry in completed {
        try entry["job"]["callback"].Call(entry["data"])
        catch as err
            UA_Diag_Record("QuickAdd", "Handle CLI callback", err)
    }
}

UA_QA_ParseOutput(text) {
    text := Trim(text, " `t`r`n")
    if text = ""
        throw Error("QuickAdd returned an empty response.")
    try return Json.parse(text)
    catch {
        ; Recent QuickAdd versions can emit a JSON object per line.
        rows := []
        for line in StrSplit(text, "`n", "`r") {
            line := Trim(line)
            if line = ""
                continue
            try rows.Push(Json.parse(line))
            catch
                continue
        }
        if rows.Length
            return rows
    }
    throw Error("QuickAdd output was not valid JSON.")
}

UA_QA_ParseChoices(text) {
    result := UA_QA_ParseOutput(text)
    if result is Map {
        if result.Get("ok", true) = false
            throw Error(result.Get("error", "QuickAdd choice listing failed."))
        if result.Has("name") && result.Has("type")
            result := [result]
        else
            result := result.Get("choices", result.Get("items", []))
    }
    if !(result is Array)
        throw Error("QuickAdd did not return a choice list.")
    choices := []
    for item in result {
        if !(item is Map)
            continue
        name := item.Get("name", ""), kind := item.Get("type", "")
        if name = "" || !InStr("|Capture|Template|Macro|Multi|", "|" kind "|")
            continue
        choices.Push(Map("name", name, "id", item.Get("id", ""),
            "type", kind, "currentNote", item.Get("currentNote", "none"),
            "writes", item.Get("writes", Map())))
    }
    return choices
}

UA_QA_LocalTemplates() {
    ; Enumerate only configured templates (including subfolders). Formatting,
    ; properties and filename generation remain owned by QuickAdd.
    result := []
    settings := UA_QC_ReadSettings(false)
    vault := RTrim(settings.Get("vault", ""), "\")
    if !DirExist(vault "\.obsidian")
        return result
    folder := Trim(settings.Get("quickAddTemplates", ""))
    if folder = "" {
        config := vault "\.obsidian\templates.json"
        if FileExist(config) {
            try {
                data := Json.parse(FileRead(config, "UTF-8"))
                if data is Map
                    folder := data.Get("folder", "")
            }
        }
    }
    if folder = "" && DirExist(vault "\_System\_Templates")
        folder := "_System\_Templates"
    if folder = ""
        return result
    try folder := UA_QC_InboxSubfolder(folder)
    catch
        return result
    root := vault "\" folder
    if !DirExist(root)
        return result
    Loop Files, root "\*.md", "FR" {
        relative := StrReplace(SubStr(A_LoopFileFullPath, StrLen(vault) + 2), "\", "/")
        result.Push(Map("name", relative, "id", "", "path", relative,
            "type", "Vault template", "currentNote", "none",
            "writes", Map("template", relative)))
        if result.Length >= 200
            break
    }
    return result
}

UA_QA_FormatValue(capture) {
    value := Trim(capture.Get("note", ""))
    selected := Trim(capture.Get("selected", ""))
    if selected != ""
        value .= (value = "" ? "" : "`n`n") selected
    clipboard := Trim(capture.Get("clipboard", ""))
    if clipboard != ""
        value .= (value = "" ? "" : "`n`n") clipboard
    for path in capture.Get("paths", [])
        value .= (value = "" ? "" : "`n") path
    return value
}

UA_QA_BackupFolder() {
    ; Honour the user's configured local Inbox even when the default
    ; destination is Obsidian. Invalid older config falls back to legacy Inbox.
    try return UA_QC_LocalFolder(UA_QC_ReadSettings(false)["localFolder"])
    catch
        return UA_GetInboxDir()
}

UA_QA_RunCapture(choice, capture, backup, hasScreenshot := false, onFinish := 0) {
    value := UA_QA_FormatValue(capture)
    if Trim(value) = "" {
        UA_QA_Notify("QuickAdd requires text; capture kept in local Inbox.")
        return false
    }
    title := Trim(capture.Get("note", ""))
    if title = ""
        title := Trim(value)
    title := StrSplit(UA_QC_NormalizeText(title), "`n")[1]
    if StrLen(title) > 120
        title := SubStr(title, 1, 120)
    source := capture.Get("source", Map())
    args := Map("choice", choice["name"], "id", choice["id"],
        "path", choice.Get("path", ""),
        "variable", choice.Get("variable", "value"), "value", value,
        "type", choice["type"], "title", title,
        "app", source.Get("exe", ""), "window", source.Get("title", ""),
        "folder", source.Get("folder", ""), "captured", capture.Get("when", ""))
    command := choice["type"] = "Vault template" ? "template" : "run"
    return UA_QA_Start(command, args, UA_QA_RunFinished.Bind(backup, hasScreenshot, choice["name"], onFinish))
}

UA_QA_OpenArchive(*) {
    try {
        folder := A_MyDocuments "\UnifiedAssist\QuickAddArchive"
        DirCreate(folder)
        Run('explorer.exe "' folder '"')
        return true
    } catch as err {
        UA_QA_Notify("Could not open QuickAdd archive: " err.Message)
        return false
    }
}

UA_QA_ArchiveBackup(backup, folder := "") {
    ; QuickAdd verifies a *vault change*, not that a custom template consumed
    ; every captured field. Keep a recoverable local archive rather than
    ; permanently deleting a source note that might contain extra context.
    if folder = ""
        folder := A_MyDocuments "\UnifiedAssist\QuickAddArchive"
    DirCreate(folder)
    SplitPath(backup, &name)
    archive := folder "\" name
    if FileExist(archive)
        throw Error("An archived capture already exists; keeping original backup.")
    FileMove(backup, archive, false)
    return archive
}

UA_QA_RunFinished(backup, hasScreenshot, choiceName, onFinish, response) {
    global UA_QA_LastFile
    ; Preserve the existing advanced-capture notification/backup handling.
    ; The optional listener lets an open QuickNote close *only* after a verified
    ; vault change. Any failure, cancellation or unknown outcome keeps it open.
    completionVerified := false
    try {
        if !response.Get("ok", false) {
            UA_QA_Notify("QuickAdd could not confirm '" choiceName "': "
                response.Get("error", "Unknown CLI error") ". Backup: " backup, 7500)
            return
        }
        try result := UA_QA_ParseOutput(response["stdout"])
        catch as err {
            UA_QA_Notify("QuickAdd response unclear: " err.Message ". Backup: " backup, 7500)
            return
        }
        if !(result is Map) || !result.Get("ok", false) {
            message := result is Map ? result.Get("error", "Missing inputs or cancelled choice.") : "No confirmed choice result."
            UA_QA_Notify("QuickAdd did not complete: " message ". Backup: " backup, 7500)
            return
        }
        effect := result.Get("effect", "unknown")
        if result.Get("verified", false) && (effect = "created" || effect = "changed") {
            resultFile := result.Get("file", "")
            UA_QA_LastFile := Type(resultFile) = "String" ? resultFile : ""
            ; Never destroy source material merely because a custom template
            ; created a note: it may have used only the title or a few variables.
            archived := false
            if !hasScreenshot {
                try {
                    UA_QA_ArchiveBackup(backup)
                    archived := true
                } catch as err
                    UA_Diag_Record("QuickAdd", "Archive confirmed backup", err)
            }
            try UA_FB_ProviderChanged("inbox")
            if hasScreenshot
                backupMessage := "Screenshot backup kept in local Inbox."
            else if archived
                backupMessage := "Original capture archived locally."
            else
                backupMessage := "Original backup remains in local Inbox."
            UA_QA_Notify("QuickAdd: " choiceName " (" effect "). " backupMessage, 4800)
            completionVerified := true
        } else
            UA_QA_Notify("QuickAdd returned " effect " (not verified as changed). Backup: " backup, 7500)
    } finally {
        if IsObject(onFinish) {
            try onFinish.Call(completionVerified)
            catch as err
                UA_Diag_Record("QuickAdd", "Notify capture completion", err)
        }
    }
}

UA_QA_Notify(message, ms := 3300) {
    ToolTip(message)
    SetTimer(() => ToolTip(), -ms)
}

UA_QA_ChoiceTarget(choice) {
    writes := choice.Get("writes", Map())
    if !(writes is Map)
        return ""
    if writes.Has("template")
        return writes["template"]
    if writes.Has("target")
        return writes["target"]
    if writes.Has("folder")
        return writes["folder"]
    return ""
}

UA_QA_ShowPicker(onChoose, ownerHwnd := 0, allowInbox := false) {
    global UA_QA_PickerGui, UA_QA_PickerOwner
    if IsObject(UA_QA_PickerGui) {
        pickerAlive := false
        try pickerAlive := !!WinExist("ahk_id " UA_QA_PickerGui.Hwnd)
        if !pickerAlive {
            UA_QA_PickerGui := 0
            UA_QA_PickerOwner := 0
        } else {
            ; Do not reuse a picker callback that belongs to another note.
            if UA_QA_PickerOwner != ownerHwnd {
                UA_QA_Notify("Close the open QuickAdd picker before choosing for another note.")
                return false
            }
            UA_QA_PickerGui.Show()
            return true
        }
    }
    UA_QA_PickerOwner := ownerHwnd
    g := UA_QA_PickerGui := Gui(ownerHwnd ? "+Owner" ownerHwnd : "", "QuickAdd choices")
    Theme.ApplyWindow(g)
    g.MarginX := 14, g.MarginY := 12
    g.SetFont("s9", "Segoe UI")
    g.Add("Text", "x14 y12 w588", "Select an existing QuickAdd choice or vault template.")
    search := g.Add("Edit", "x14 y36 w588 h27 c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Input"))
    list := g.Add("ListView", "x14 y70 w588 h246 -Multi", ["Choice", "Type", "Destination"])
    list.ModifyCol(1, 225), list.ModifyCol(2, 92), list.ModifyCol(3, 250)
    status := g.Add("Text", "x14 y323 w588 h33", "Loading QuickAdd choices...")
    g.Add("Button", "x14 y365 w123 h29 Default", "Select choice").OnEvent("Click", (*) => Choose())
    if allowInbox
        g.Add("Button", "x148 y365 w138 h29", "Use normal save").OnEvent("Click", (*) => UseInbox())
    g.Add("Button", "x296 y365 w95 h29", "Cancel").OnEvent("Click", (*) => Close())
    g.Add("Button", "x478 y365 w124 h29", "Refresh").OnEvent("Click", (*) => Load())
    g.OnEvent("Close", (*) => Close())
    g.OnEvent("Escape", (*) => Close())
    search.OnEvent("Change", (*) => Refresh())
    list.OnEvent("DoubleClick", (*) => Choose())
    ; Arrow Down from search enters the results; Tab uses native focus order.
    ; Enter confirms the highlighted choice without requiring mouse clicks.
    OnMessage(0x100, PickerKeyDown)
    choices := [], displayed := [], alive := true, loading := false
    g.Show("w617 h405")
    Theme.ApplyControls(g)
    search.Focus()
    Load()

    PickerKeyDown(wParam, lParam, msg, hwnd) {
        if !alive
            return
        if hwnd = search.Hwnd && wParam = 0x28 { ; VK_DOWN
            if list.GetCount() {
                list.Focus()
                if !list.GetNext()
                    list.Modify(1, "Select Focus Vis")
            }
            return 0
        }
        if (hwnd = list.Hwnd || hwnd = search.Hwnd) && wParam = 0x0D { ; VK_RETURN
            Choose()
            return 0
        }
    }

    Load() {
        if loading
            return
        loading := true
        try choices := UA_QA_LocalTemplates()
        catch as err {
            choices := []
            UA_Diag_Record("QuickAdd", "Read vault templates", err)
        }
        Refresh()
        status.Text := "Loading QuickAdd choices and existing vault templates..."
        UA_QA_Start("list", Map(), Loaded)
    }
    Loaded(result) {
        loading := false
        if !alive
            return
        if !result.Get("ok", false) {
            status.Text := "QuickAdd CLI unavailable: " result.Get("error", "No response")
            return
        }
        try {
            for choice in UA_QA_ParseChoices(result["stdout"])
                choices.Push(choice)
            status.Text := choices.Length " workflows/templates available."
            Refresh()
        } catch as err
            status.Text := "Could not list choices: " err.Message
    }
    Refresh() {
        displayed := []
        list.Delete()
        for choice in choices {
            if search.Value != "" && !InStr(StrLower(choice["name"] " "
                choice["type"] " " UA_QA_ChoiceTarget(choice)), StrLower(search.Value))
                continue
            displayed.Push(choice)
            list.Add("", choice["name"], choice["type"], UA_QA_ChoiceTarget(choice))
        }
        if displayed.Length
            list.Modify(1, "Select Focus Vis")
    }
    Choose() {
        selected := list.GetNext()
        if !selected || selected > displayed.Length {
            status.Text := "Choose a QuickAdd workflow first."
            return
        }
        choice := displayed[selected].Clone()
        if choice["currentNote"] = "required" {
            status.Text := "This workflow requires an active Obsidian note; use a vault-targeted QuickAdd choice."
            return
        }
        ; One standard payload. Named content remains available through
        ; value, body, title, app, window, folder and captured variables.
        choice["variable"] := "value"
        onChoose.Call(choice)
        Close()
    }
    UseInbox() {
        onChoose.Call(0)
        Close()
    }
    Close() {
        global UA_QA_PickerGui, UA_QA_PickerOwner
        alive := false
        OnMessage(0x100, PickerKeyDown, 0)
        UA_QA_PickerGui := 0
        UA_QA_PickerOwner := 0
        try g.Destroy()
    }
}

UA_QA_StartAction(*) {
    ; Reuse the detailed capture surface without forcing screenshot capture.
    UA_QuickCaptureInbox(false, true, true)
}
