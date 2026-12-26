; Quick Capture storage and destination settings. Native INI is shared with the
; standalone Inbox Viewer; no Obsidian plugin, network call or CLI is required.
UA_QC_ConfigPath() => UA_GetConfigPath("QuickCapture.ini")

UA_QC_DefaultSettings() => Map("mode", "local", "simpleMode", "local", "advancedMode", "local",
    "simpleSelected", "1", "simpleFiles", "1", "simpleCloseAfterSave", "1", "simpleRememberPosition", "1",
    "advancedSelected", "1", "advancedFiles", "1",
    "advancedClipboard", "0", "advancedScreenshot", "1",
    "localFolder", UA_GetInboxDir(), "vault", "", "inbox", "Inbox",
    "simpleInbox", "Inbox", "advancedInbox", "Inbox",
    "quickAddCli", "", "quickAddVault", "", "quickAddTemplates", "",
    "scratchWidth", "350", "scratchEdge", "auto", "scratchAutoHide", "1",
    "scratchHideDelay", "500", "scratchPinned", "0")

UA_QC_ReadSettings(validate := true) {
    settings := UA_QC_DefaultSettings()
    path := UA_QC_ConfigPath()
    if !FileExist(path)
        return settings
    settings["mode"] := IniRead(path, "Capture", "mode", "local")
    ; Existing [Capture] mode is the migration default for both interfaces.
    ; Separate settings live in dedicated sections from Phase 2 onward.
    settings["simpleMode"] := IniRead(path, "Simple", "mode", settings["mode"])
    settings["advancedMode"] := IniRead(path, "Advanced", "mode", settings["mode"])
    settings["simpleSelected"] := IniRead(path, "Simple", "includeSelected", "1")
    settings["simpleFiles"] := IniRead(path, "Simple", "includeFiles", "1")
    settings["simpleCloseAfterSave"] := IniRead(path, "Simple", "closeAfterSave", "1")
    settings["simpleRememberPosition"] := IniRead(path, "Simple", "rememberPosition", "1")
    settings["advancedSelected"] := IniRead(path, "Advanced", "includeSelected", "1")
    settings["advancedFiles"] := IniRead(path, "Advanced", "includeFiles", "1")
    settings["advancedClipboard"] := IniRead(path, "Advanced", "includeClipboard", "0")
    settings["advancedScreenshot"] := IniRead(path, "Advanced", "screenshotByDefault", "1")
    settings["localFolder"] := IniRead(path, "Capture", "localFolder", UA_GetInboxDir())
    settings["vault"] := IniRead(path, "Capture", "vault", "")
    settings["inbox"] := IniRead(path, "Capture", "inbox", "Inbox")
    ; Both modes inherit the legacy vault Inbox until explicitly configured.
    settings["simpleInbox"] := IniRead(path, "Simple", "inbox", settings["inbox"])
    settings["advancedInbox"] := IniRead(path, "Advanced", "inbox", settings["inbox"])
    settings["quickAddCli"] := IniRead(path, "QuickAdd", "cli", "")
    settings["quickAddVault"] := IniRead(path, "QuickAdd", "vault", "")
    settings["quickAddTemplates"] := IniRead(path, "QuickAdd", "templates", "")
    for field, iniKey in UA_QC_ScratchFields()
        settings[field] := IniRead(path, "Scratchpad", iniKey, settings[field])
    if validate
        UA_QC_ValidateSettings(settings)
    return settings
}

UA_QC_ScratchFields() => Map("scratchWidth", "width", "scratchEdge", "edge",
    "scratchAutoHide", "autoHide", "scratchHideDelay", "hideDelay", "scratchPinned", "pinned")

UA_QC_ValidateScratchSettings(settings) {
    defaults := UA_QC_DefaultSettings()
    for field in ["scratchAutoHide", "scratchPinned"] {
        settings[field] := String(settings.Get(field, defaults[field]))
        if settings[field] != "0" && settings[field] != "1"
            throw ValueError("Invalid Scratchpad option: " field)
    }
    for field, bounds in Map("scratchWidth", [200, 1000], "scratchHideDelay", [100, 5000]) {
        rawValue := Trim(String(settings.Get(field, defaults[field])))
        if !RegExMatch(rawValue, "^\d+$") || StrLen(rawValue) > 5
            throw ValueError("Scratchpad width and hide delay must be whole numbers.")
        numericValue := Integer(rawValue)
        if numericValue < bounds[1] || numericValue > bounds[2]
            throw ValueError((field = "scratchWidth" ? "Scratchpad width" : "Scratchpad hide delay")
                " must be between " bounds[1] " and " bounds[2] ".")
        settings[field] := String(numericValue)
    }
    settings["scratchEdge"] := StrLower(settings.Get("scratchEdge", "auto"))
    if !InStr("|auto|left|right|", "|" settings["scratchEdge"] "|")
        throw ValueError("Choose Auto, Left or Right for the Scratchpad edge.")
    return settings
}

; Runtime settings are isolated from unrelated capture/vault validation.
UA_QC_ReadScratchSettings() {
    scratchSettings := UA_QC_DefaultSettings()
    configPath := UA_QC_ConfigPath()
    for field, iniKey in UA_QC_ScratchFields()
        scratchSettings[field] := IniRead(configPath, "Scratchpad", iniKey, scratchSettings[field])
    try return UA_QC_ValidateScratchSettings(scratchSettings)
    catch
        return UA_QC_DefaultSettings()
}

UA_QC_InboxSubfolder(name) {
    name := Trim(StrReplace(name, "/", "\"), " `t\")
    if name = "" || InStr(name, ":") || InStr(name, '"') || InStr(name, "|")
        || InStr(name, "?") || InStr(name, "*") || InStr(name, "<") || InStr(name, ">")
        throw ValueError("Choose a relative vault folder, such as Inbox or 00_Inbox.")
    for segment in StrSplit(name, "\") {
        if segment = "" || segment = "." || segment = ".." || StrLower(segment) = ".obsidian"
            || RegExMatch(segment, "[. ]$")
            || RegExMatch(segment, "i)^(con|prn|aux|nul|com[1-9]|lpt[1-9])$")
            throw ValueError("Invalid Inbox folder segment: " segment)
    }
    return name
}

UA_QC_LocalFolder(path) {
    path := Trim(StrReplace(path, "/", "\"))
    if path = ""
        throw ValueError("Choose a folder for the Unified Assist Inbox.")
    ; Only absolute drive or UNC paths. Relative and traversal paths are unsafe
    ; for a configured write target, particularly when invoked from a shortcut.
    if !RegExMatch(path, "i)^[a-z]:\\") && !RegExMatch(path, "^\\\\[^\\]+\\[^\\]+(\\|$)")
        throw ValueError("Unified Assist Inbox must be an absolute folder path.")
    for segment in StrSplit(path, "\") {
        if segment = "." || segment = ".."
            || InStr(segment, ":") && !RegExMatch(segment, "i)^[a-z]:$")
            || InStr(segment, '"') || InStr(segment, "|") || InStr(segment, "?")
            || InStr(segment, "*") || InStr(segment, "<") || InStr(segment, ">")
            throw ValueError("Invalid Unified Assist Inbox path segment: " segment)
    }
    return RegExMatch(path, "i)^[a-z]:\\?$") ? path : RTrim(path, "\")
}

UA_QC_ValidateSettings(settings, validateVault := true) {
    if !(settings is Map)
        throw ValueError("Quick Capture settings must be a map.")
    if !InStr("|local|obsidian|", "|" settings.Get("mode", "") "|")
        throw ValueError("Quick Capture destination must be Local or Obsidian.")
    for field in ["simpleMode", "advancedMode"] {
        settings[field] := settings.Get(field, settings["mode"])
        if !InStr("|local|obsidian|", "|" settings[field] "|")
            throw ValueError("Invalid " field " destination.")
    }
    for field in ["simpleSelected", "simpleFiles", "simpleCloseAfterSave", "simpleRememberPosition", "advancedSelected",
        "advancedFiles", "advancedClipboard", "advancedScreenshot"] {
        settings[field] := String(settings.Get(field, UA_QC_DefaultSettings()[field]))
        if settings[field] != "0" && settings[field] != "1"
            throw ValueError("Invalid capture option: " field)
    }
    UA_QC_ValidateScratchSettings(settings)
    settings["inbox"] := UA_QC_InboxSubfolder(settings.Get("inbox", "Inbox"))
    settings["simpleInbox"] := UA_QC_InboxSubfolder(settings.Get("simpleInbox", settings["inbox"]))
    settings["advancedInbox"] := UA_QC_InboxSubfolder(settings.Get("advancedInbox", settings["inbox"]))
    settings["localFolder"] := UA_QC_LocalFolder(settings.Get("localFolder", UA_GetInboxDir()))
    cli := Trim(settings.Get("quickAddCli", ""))
    if cli != "" && !RegExMatch(cli, "i)\.com$")
        throw ValueError("Select the Obsidian.com CLI executable, not Obsidian.exe.")
    if settings.Get("quickAddTemplates", "") != ""
        settings["quickAddTemplates"] := UA_QC_InboxSubfolder(settings["quickAddTemplates"])
    if StrLen(settings.Get("quickAddVault", "")) > 200
        throw ValueError("QuickAdd vault selector is too long.")
    if validateVault && (settings["simpleMode"] = "obsidian" || settings["advancedMode"] = "obsidian") {
        vault := RTrim(Trim(settings.Get("vault", "")), "\")
        if vault = "" || !DirExist(vault) || !DirExist(vault "\.obsidian")
            throw ValueError("Choose an existing Obsidian vault containing a .obsidian folder.")
        settings["vault"] := vault
    }
    return settings
}

UA_QC_TargetDir(settings := unset, captureMode := "legacy") {
    if !IsSet(settings)
        settings := UA_QC_ReadSettings(false)
    ; Only the selected destination must be currently reachable. A temporarily
    ; offline Obsidian vault for Advanced Capture must not block Simple Capture
    ; saving to its configured local Inbox, or vice versa.
    UA_QC_ValidateSettings(settings, false)
    if captureMode = "quick" || captureMode = "simple" {
        destinationMode := settings["simpleMode"]
        vaultInbox := settings["simpleInbox"]
    } else if captureMode = "advanced" || captureMode = "detailed" {
        destinationMode := settings["advancedMode"]
        vaultInbox := settings["advancedInbox"]
    } else {
        destinationMode := settings["mode"]
        vaultInbox := settings["inbox"]
    }
    if destinationMode = "obsidian" {
        vaultRoot := RTrim(Trim(settings.Get("vault", "")), "\")
        if vaultRoot = "" || !DirExist(vaultRoot "\.obsidian")
            throw ValueError("The selected Obsidian vault is unavailable. No capture was redirected.")
        return vaultRoot "\" vaultInbox
    }
    return settings["localFolder"]
}

UA_QC_SaveSettings(settings) {
    ; Older callers may save capture preferences without Scratchpad fields.
    previousScratch := UA_QC_ReadScratchSettings()
    for field, iniKey in UA_QC_ScratchFields() {
        if !settings.Has(field)
            settings[field] := previousScratch[field]
    }
    if !settings.Has("simpleRememberPosition")
        settings["simpleRememberPosition"] := IniRead(UA_QC_ConfigPath(), "Simple", "rememberPosition", "1")
    settings := UA_QC_ValidateSettings(settings)
    path := UA_QC_ConfigPath(), temp := path ".tmp"
    try {
        if FileExist(temp)
            FileDelete(temp)
        ; Preserve the legacy field for older independent Inbox consumers.
        IniWrite(settings["simpleMode"], temp, "Capture", "mode")
        IniWrite(settings["simpleMode"], temp, "Simple", "mode")
        IniWrite(settings["advancedMode"], temp, "Advanced", "mode")
        IniWrite(settings["simpleInbox"], temp, "Simple", "inbox")
        IniWrite(settings["advancedInbox"], temp, "Advanced", "inbox")
        IniWrite(settings["simpleSelected"], temp, "Simple", "includeSelected")
        IniWrite(settings["simpleFiles"], temp, "Simple", "includeFiles")
        IniWrite(settings["simpleCloseAfterSave"], temp, "Simple", "closeAfterSave")
        IniWrite(settings["simpleRememberPosition"], temp, "Simple", "rememberPosition")
        IniWrite(settings["advancedSelected"], temp, "Advanced", "includeSelected")
        IniWrite(settings["advancedFiles"], temp, "Advanced", "includeFiles")
        IniWrite(settings["advancedClipboard"], temp, "Advanced", "includeClipboard")
        IniWrite(settings["advancedScreenshot"], temp, "Advanced", "screenshotByDefault")
        IniWrite(settings["localFolder"], temp, "Capture", "localFolder")
        IniWrite(settings.Get("vault", ""), temp, "Capture", "vault")
        ; Legacy readers continue to see the Simple Capture folder.
        IniWrite(settings["simpleInbox"], temp, "Capture", "inbox")
        IniWrite(settings.Get("quickAddCli", ""), temp, "QuickAdd", "cli")
        IniWrite(settings.Get("quickAddVault", ""), temp, "QuickAdd", "vault")
        IniWrite(settings.Get("quickAddTemplates", ""), temp, "QuickAdd", "templates")
        for field, iniKey in UA_QC_ScratchFields()
            IniWrite(settings[field], temp, "Scratchpad", iniKey)
        FileMove(temp, path, true)
    } catch as err {
        try FileDelete(temp)
        throw err
    }
}

UA_QC_CaptureId() {
    return "Capture-" FormatTime(, "yyyyMMdd-HHmmss") "-" Format("{:03}", A_MSec)
        . "-" Format("{:05}", Random(0, 99999))
}

UA_QC_NormalizeText(value) {
    return StrReplace(StrReplace(value, "`r`n", "`n"), "`r", "`n")
}

UA_QC_RenderMarkdown(capture, id, attachment := "") {
    when := capture["when"]
    content := "---`n"
        . "type: capture`n"
        . "created: " StrReplace(when, " ", "T") "`n"
        . "capture_id: " id "`n"
        . "---`n`n# Quick Capture`n`n"
    note := Trim(UA_QC_NormalizeText(capture.Get("note", "")))
    if note != ""
        content .= note "`n`n"
    selected := UA_QC_NormalizeText(capture.Get("selected", ""))
    if Trim(selected) != ""
        content .= "## Selected text`n`n" UA_MdIndentedBlock(selected) "`n"
    clipboardText := UA_QC_NormalizeText(capture.Get("clipboard", ""))
    if Trim(clipboardText) != ""
        content .= "## Clipboard text`n`n" UA_MdIndentedBlock(clipboardText) "`n"
    source := capture.Get("source", Map())
    paths := capture.Get("paths", [])
    if paths.Length {
        content .= "## Selected files`n`n"
        for path in paths
            content .= "- " StrReplace(path, "`n", " ") "`n"
        content .= "`n"
    }
    if attachment != ""
        content .= "## Screenshot`n`n![](_attachments/" attachment ")`n`n"
    content .= "## Source`n`n"
    content .= "- **Captured:** " when "`n"
    if source.Get("exe", "") != ""
        content .= "- **App:** " source["exe"] "`n"
    if source.Get("title", "") != ""
        content .= "- **Window:** " StrReplace(StrReplace(source["title"], "`r", " "), "`n", " ") "`n"
    if source.Get("folder", "") != ""
        content .= "- **Folder:** " source["folder"] "`n"
    return content
}

; Short QuickNote saves append to one shared Inbox without overwriting content.
UA_QC_AppendToInbox(capture) {
    ; Ctrl+S in QuickNote appends to one Inbox.md. Advanced captures and
    ; QuickAdd recovery backups continue to use individual files.
    folder := UA_QC_TargetDir(UA_QC_ReadSettings(false), "quick")
    DirCreate(folder)
    path := folder "\Inbox.md"
    body := Trim(UA_QC_NormalizeText(capture.Get("note", "")))
    selected := Trim(UA_QC_NormalizeText(capture.Get("selected", "")))
    clip := Trim(UA_QC_NormalizeText(capture.Get("clipboard", "")))
    paths := capture.Get("paths", [])
    if body = "" && selected = "" && clip = "" && !paths.Length
        throw Error("QuickNote is empty.")

    isTask := body != "" && !InStr(body, "`n") && StrLen(body) <= 160
        && selected = "" && clip = "" && !paths.Length
    ; Group by save time, not when the unsaved floating editor was opened.
    when := FormatTime(, "yyyy-MM-dd HH:mm:ss")
    if isTask {
        body := RegExReplace(body, "i)^[-*]\s*\[[ x]\]\s*", "")
        entry := "- [ ] " body "`n"
        kind := "task"
    } else {
        entry := "### Note - " SubStr(when, 12, 8) "`n`n"
        if body != ""
            entry .= body "`n`n"
        if selected != ""
            entry .= "**Selected text**`n`n" UA_MdIndentedBlock(selected) "`n`n"
        if clip != ""
            entry .= "**Clipboard text**`n`n" UA_MdIndentedBlock(clip) "`n`n"
        if paths.Length {
            entry .= "**Selected files**`n`n"
            for selectedPath in paths
                entry .= "- " StrReplace(selectedPath, "`n", " ") "`n"
            entry .= "`n"
        }
        entry .= "---`n"
        kind := "note"
    }

    date := SubStr(when, 1, 10)
    if !RegExMatch(date, "^\d{4}-\d{2}-\d{2}$")
        date := FormatTime(, "yyyy-MM-dd")
    old := FileExist(path) ? UA_QC_NormalizeText(FileRead(path, "UTF-8")) : ""
    lastDate := ""
    for line in StrSplit(old, "`n") {
        if RegExMatch(line, "^## (\d{4}-\d{2}-\d{2})\s*$", &match)
            lastDate := match[1]
    }
    prefix := ""
    if old != "" && SubStr(old, -1) != "`n"
        prefix := "`n"
    if lastDate != date
        prefix .= (old = "" ? "" : "`n") "## " date "`n`n"
    FileAppend(prefix entry "`n", path, "UTF-8-RAW")
    return Map("path", path, "kind", kind)
}

; Rich captures remain individual files with unique names and optional screenshots.
UA_QC_Store(capture, bitmap := 0, folder := "", captureMode := "legacy") {
    if folder = "" {
        currentSettings := UA_QC_ReadSettings(false)
        folder := UA_QC_TargetDir(currentSettings, captureMode)
    }
    DirCreate(folder)
    Loop 12 {
        id := UA_QC_CaptureId()
        final := folder "\" id ".md"
        if FileExist(final)
            continue
        screenshot := "", attachment := "", temp := final ".tmp"
        try {
            if bitmap {
                attachDir := folder "\_attachments"
                DirCreate(attachDir)
                attachment := id ".png"
                screenshot := attachDir "\" attachment
                if FileExist(screenshot)
                    continue
                result := Gdip_SaveBitmapToFile(bitmap, screenshot)
                if result != 0 || !FileExist(screenshot)
                    throw Error("Screenshot could not be encoded.")
            }
            FileAppend(UA_QC_RenderMarkdown(capture, id, attachment), temp, "UTF-8-RAW")
            ; False forbids overwriting another capture on filename collision.
            FileMove(temp, final, false)
            return final
        } catch as err {
            try FileDelete(temp)
            if screenshot != ""
                try FileDelete(screenshot)
            throw err
        }
    }
    throw Error("Could not reserve a unique Quick Capture filename.")
}

UA_QC_StorageDirs() {
    ; Index both mode-specific Obsidian folders even if one mode saves locally.
    ; Preserve the legacy Inbox and separately configured Unified Assist folder.
    dirs := [UA_GetInboxDir()]
    try {
        settings := UA_QC_ReadSettings(false)
        localFolder := UA_QC_LocalFolder(settings["localFolder"])
        if StrLower(localFolder) != StrLower(dirs[1])
            dirs.Push(localFolder)
        vault := RTrim(settings.Get("vault", ""), "\")
        if vault != "" && DirExist(vault "\.obsidian") {
            for inboxField in ["simpleInbox", "advancedInbox"] {
                try relativeFolder := UA_QC_InboxSubfolder(settings.Get(inboxField, settings["inbox"]))
                catch
                    continue
                target := vault "\" relativeFolder
                already := false
                for existingDir in dirs {
                    if StrLower(existingDir) = StrLower(target) {
                        already := true
                        break
                    }
                }
                if !already
                    dirs.Push(target)
            }
        }
    } catch as err
        UA_Diag_Record("Quick Capture Inbox", "Read destinations", err)
    return dirs
}
