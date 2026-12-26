#Requires AutoHotkey v2.0
#SingleInstance Force
#Warn
SetWorkingDir A_ScriptDir

; Unified Inbox Viewer - v2 card browser for Unified Assist Markdown inboxes.
; Keep the search edit and result controls alive while the view updates.

global IV_Entries := []
global IV_FilteredEntries := []
global IV_ActiveTag := "All"
global IV_Query := ""
global IV_DateMode := "All"
global IV_Page := 1
global IV_MainGui := 0
global IV_DateMenuGui := 0
global IV_SearchControl := 0
global IV_CountControl := 0
global IV_DateControl := 0
global IV_Cards := [], IV_CardEntries := [], IV_Empty := 0, IV_Pager := []

if A_LineFile = A_ScriptFullPath
    IV_Show()

IV_Show(*) {
    global IV_MainGui, IV_SearchControl, IV_CountControl, IV_DateControl

    if IV_MainGui {
        IV_LoadEntries()
        IV_RefreshCards()
        IV_MainGui.Show()
        return
    }

    MonitorGetWorkArea(, &workLeft, &workTop, &workRight, &workBottom)
    scale := A_ScreenDPI / 96
    compact := 1020 * scale > workRight - workLeft || 522 * scale > workBottom - workTop
    IV_MainGui := Gui(compact ? "-DPIScale" : "", "Unified Inbox Viewer")
    IV_MainGui.BackColor := "14161A"
    IV_MainGui.MarginX := 0
    IV_MainGui.MarginY := 0
    IV_MainGui.SetFont("s30 cF4F4F5", "Segoe UI Semibold")
    IV_MainGui.Add("Text", "x28 y22 w600 h44", "Inbox")
    IV_MainGui.SetFont("s9 c9DA3AE", "Segoe UI")
    IV_CountControl := IV_MainGui.Add("Text", "x30 y70 w800 h22", "Loading...")

    IV_MainGui.SetFont("s10 cF4F4F5", "Segoe UI")
    IV_SearchControl := IV_MainGui.Add("Edit", "x28 y104 w620 h34 -E0x200 Background1D2127 cF4F4F5", IV_Query)
    IV_SearchControl.OnEvent("Change", IV_OnSearchChange)

    IV_MainGui.SetFont("s9 cD6DAE0", "Segoe UI")
    IV_DateControl := IV_MainGui.Add("Text", "x668 y104 w150 h34 Center Border Background1D2127 cD6DAE0", IV_DateLabel() "  v")
    IV_DateControl.OnEvent("Click", IV_ShowDateMenu)

    IV_MainGui.SetFont("s9 cD6DAE0", "Segoe UI Semibold")
    IV_AddChip("All", 28, 153, 56)
    IV_AddChip("Sticky Note", 90, 153, 104)
    IV_AddChip("Capture", 200, 153, 76)
    IV_AddChip("Screenshot", 282, 153, 98)
    IV_AddChip("Clipboard", 386, 153, 88)
    IV_AddChip("Files", 480, 153, 62)

    IV_MainGui.SetFont("s9 c7F8793", "Segoe UI")
    IV_MainGui.Add("Text", "x28 y190 w940 h1 Background2A3038")
    IV_MainGui.OnEvent("Close", (*) => ExitApp())
    IV_MainGui.OnEvent("Escape", (*) => IV_MainGui.Hide())
    IV_CreateCards()
    IV_MainGui.Show("Hide w1000 h480")
    IV_ApplyDarkChrome()
    IV_MainGui.Show()
    IV_SearchControl.Focus()
    SetTimer(IV_InitialLoad, -1)
}

IV_InitialLoad() {
    IV_LoadEntries()
    IV_RefreshCards()
}

IV_ApplyDarkChrome() {
    global IV_MainGui, IV_SearchControl, IV_DateControl
    ; Attribute 20 is DWMWA_USE_IMMERSIVE_DARK_MODE on current Windows builds.
    darkMode := 1
    result := DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", IV_MainGui.Hwnd, "Int", 20, "Int*", darkMode, "Int", 4)
    if result != 0
        DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", IV_MainGui.Hwnd, "Int", 19, "Int*", darkMode, "Int", 4)
    ; Keep the native edit/combo controls dark, including the dropdown popup.
    DllCall("uxtheme\SetWindowTheme", "Ptr", IV_SearchControl.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)
    DllCall("uxtheme\SetWindowTheme", "Ptr", IV_DateControl.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)
}

IV_DateLabel() {
    global IV_DateMode
    return IV_DateMode = "All" ? "All dates" : IV_DateMode
}

IV_AddChip(tag, x, y, width) {
    global IV_MainGui, IV_ActiveTag
    color := tag = IV_ActiveTag ? "7CC3FF" : "D6DAE0"
    chip := IV_MainGui.Add("Text", "x" x " y" y " w" width " h26 Center Border c" color " Background20252B", tag)
    chip.OnEvent("Click", IV_SetTag.Bind(tag))
}

IV_InboxDirectories() {
    ; The standalone viewer cannot include the shared storage module, so
    ; discover both configured vault Inbox folders from the same INI file.
    dirs := [A_MyDocuments "\UnifiedAssist\Inbox"]
    settingsPath := A_MyDocuments "\UnifiedAssist\QuickCapture.ini"
    if !FileExist(settingsPath)
        return dirs
    try {
        localInboxPath := IniRead(settingsPath, "Capture", "localFolder", dirs[1])
        localInboxPath := Trim(StrReplace(localInboxPath, "/", "\"))
        if (RegExMatch(localInboxPath, "i)^[a-z]:\\")
            || RegExMatch(localInboxPath, "^\\\\[^\\]+\\[^\\]+(\\|$)"))
            && !RegExMatch(localInboxPath, "(^|\\)\.\.?($|\\)") {
            if StrLower(localInboxPath) != StrLower(dirs[1])
                dirs.Push(localInboxPath)
        }
        vaultPath := RTrim(IniRead(settingsPath, "Capture", "vault", ""), "\")
        if vaultPath != "" && DirExist(vaultPath "\.obsidian") {
            legacyInbox := IniRead(settingsPath, "Capture", "inbox", "Inbox")
            for sectionName in ["Simple", "Advanced"] {
                relativeInbox := StrReplace(IniRead(settingsPath, sectionName, "inbox", legacyInbox), "/", "\")
                relativeInbox := Trim(relativeInbox, " \")
                if relativeInbox = "" || InStr(relativeInbox, ":")
                    || RegExMatch(relativeInbox, "(^|\\)\.\.?($|\\)")
                    || RegExMatch(relativeInbox, "i)(^|\\)\.obsidian($|\\)")
                    || RegExMatch(relativeInbox, '[<>:"|?*]')
                    continue
                targetPath := vaultPath "\" relativeInbox
                known := false
                for existingPath in dirs {
                    if StrLower(existingPath) = StrLower(targetPath) {
                        known := true
                        break
                    }
                }
                if !known
                    dirs.Push(targetPath)
            }
        }
    }
    return dirs
}

IV_LoadEntries() {
    global IV_Entries
    IV_Entries := []
    fileList := ""
    for inboxDir in IV_InboxDirectories() {
        if !DirExist(inboxDir)
            continue
        Loop Files, inboxDir "\*.md", "F" {
            name := A_LoopFileName
            if StrLower(name) = "inbox.md"
                || RegExMatch(name, "^Inbox-\d{4}-\d{2}-\d{2}\.md$")
                || RegExMatch(name, "^Capture-\d{8}-\d{6}-\d{3}-\d{5}\.md$")
                fileList .= A_LoopFileFullPath "`n"
        }
    }
    if fileList = ""
        return
    fileList := Sort(fileList, "R")
    for filePath in StrSplit(fileList, "`n", "`r") {
        if filePath = ""
            continue
        try content := FileRead(filePath, "UTF-8")
        catch
            continue
        content := StrReplace(StrReplace(content, "`r`n", "`n"), "`r", "`n")
        SplitPath filePath, &fileName
        if StrLower(fileName) = "inbox.md" {
            modifiedTime := FileGetTime(filePath, "M")
            when := SubStr(modifiedTime, 1, 4) "-" SubStr(modifiedTime, 5, 2) "-"
                . SubStr(modifiedTime, 7, 2) " " SubStr(modifiedTime, 9, 2) ":"
                . SubStr(modifiedTime, 11, 2)
            IV_Entries.Push({source: "Inbox", when: when, title: "Inbox.md",
                preview: IV_Preview(content), content: content,
                tags: IV_DetectTags(content, "Inbox"), path: filePath})
            continue
        }
        if RegExMatch(fileName, "^Capture-(\d{4})(\d{2})(\d{2})-(\d{2})(\d{2})(\d{2})-", &captureDate) {
            when := captureDate[1] "-" captureDate[2] "-" captureDate[3] " " captureDate[4] ":" captureDate[5] ":" captureDate[6]
            if RegExMatch(content, "m)^created:\s*(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})", &created)
                when := StrReplace(created[1], "T", " ")
            cleanBlock := RegExReplace(content, "s)^---`n.*?`n---`n*", "")
            IV_Entries.Push({source: "Capture", when: when, title: "Quick Capture - " when,
                preview: IV_Preview(cleanBlock), content: cleanBlock,
                tags: IV_DetectTags(cleanBlock, "Capture"), path: filePath})
            continue
        }
        fileDate := RegExMatch(fileName, "Inbox-(\d{4}-\d{2}-\d{2})", &dateMatch) ? dateMatch[1] : ""
        blocks := IV_SplitEntries(content)
        Loop blocks.Length {
            block := Trim(blocks[blocks.Length - A_Index + 1], "`n `t")
            if RegExMatch(block, "m)^## ([^`n]+)", &titleMatch) {
                title := titleMatch[1]
                source := InStr(title, "Sticky Note -") = 1 ? "Sticky Note" : "Capture"
                when := RegExMatch(title, " - (.+)$", &whenMatch) ? whenMatch[1] : fileDate
            } else if RegExMatch(block, "m)^\[([^\]]+)\]", &legacyMatch) {
                when := legacyMatch[1]
                title := "Capture - " when
                source := "Capture"
            } else
                continue
            if source = "Sticky Note" && RegExMatch(block, "m)^- \*\*Updated:\*\* (.+)$", &updatedMatch)
                when := updatedMatch[1]
            cleanBlock := RegExReplace(block, "m)^<!--.*?-->`n?", "")
            IV_Entries.Push({source: source, when: when, title: title,
                preview: IV_Preview(cleanBlock), content: cleanBlock,
                tags: IV_DetectTags(cleanBlock, source), path: filePath})
        }
    }
}

IV_SplitEntries(content) {
    blocks := []
    collecting := false
    current := ""
    for line in StrSplit(content, "`n") {
        if line = "---" || RegExMatch(line, "^-{10,}$") {
            if collecting && Trim(current, "`n `t") != ""
                blocks.Push(current)
            collecting := true
            current := ""
            continue
        }
        if collecting
            current .= line "`n"
    }
    if collecting && Trim(current, "`n `t") != ""
        blocks.Push(current)
    return blocks
}

IV_DetectTags(block, source) {
    tags := source
    if InStr(block, "**Screenshot:**") || InStr(block, "## Screenshot") || RegExMatch(block, "m)^Screenshot:")
        tags .= "|Screenshot"
    if InStr(block, "### Clipboard Text") || InStr(block, "## Clipboard text") || RegExMatch(block, "m)^Clipboard Text")
        tags .= "|Clipboard"
    if InStr(block, "### Selected Paths") || InStr(block, "## Selected files") || RegExMatch(block, "m)^Selected Paths")
        tags .= "|Files"
    position := 1
    while position := RegExMatch(block, "(?<!\w)#([A-Za-z][\w-]*)", &tagMatch, position) {
        userTag := "#" tagMatch[1]
        if !InStr("|" tags "|", "|" userTag "|")
            tags .= "|" userTag
        position += StrLen(tagMatch[0])
    }
    return tags
}

IV_Preview(block) {
    for line in StrSplit(block, "`n", "`r") {
        line := Trim(line, " `t")
        if line = ""
            continue
        if RegExMatch(line, "^(#{1,3} |<!--|- \*\*(Created|Updated|Window|App|Explorer Path|Screenshot):|\[.+\]|Window:|App:|Captured Text:|Typed Note:|Clipboard Text|Selected Paths|Screenshot:)")
            continue
        line := RegExReplace(line, "^[-*] ", "")
        return StrLen(line) > 112 ? SubStr(line, 1, 109) "..." : line
    }
    return "No text preview"
}

IV_RefreshCards(*) {
    global IV_MainGui, IV_Entries, IV_FilteredEntries, IV_ActiveTag, IV_Query, IV_DateMode, IV_Page, IV_CountControl
    IV_FilteredEntries := []
    query := StrLower(IV_Query)
    for index, entry in IV_Entries {
        if !IV_MatchesDate(entry.when, IV_DateMode)
            continue
        if IV_ActiveTag != "All" && !InStr("|" entry.tags "|", "|" IV_ActiveTag "|")
            continue
        searchText := StrLower(entry.source " " entry.when " " entry.title " " entry.preview " " entry.content " " entry.tags)
        if query != "" && !InStr(searchText, query)
            continue
        IV_FilteredEntries.Push(index)
    }
    IV_CountControl.Text := IV_FilteredEntries.Length " cards  •  " IV_ActiveTag " filter"
    IV_RenderCards()
}

IV_CreateCards() {
    global IV_MainGui, IV_Cards, IV_Empty, IV_Pager
    IV_MainGui.SetFont("s9 cE4E7EB", "Segoe UI")
    Loop 6 {
        x := 28 + Mod(A_Index - 1, 3) * 320
        y := 204 + Floor((A_Index - 1) / 3) * 116
        card := IV_MainGui.AddText("x" x " y" y " w304 h108 Background20252B Hidden")
        IV_RoundControl(card, 16)
        card.OnEvent("Click", IV_OpenCard.Bind(A_Index))
        IV_Cards.Push(card)
    }
    IV_Empty := IV_MainGui.AddText("x28 y250 w944 h70 Center Hidden", "No matching inbox cards`nTry a different search or filter.")
    IV_Pager := [
        IV_MainGui.AddText("x410 y440 w36 h28 Center Background20252B c7CC3FF Hidden", "←"),
        IV_MainGui.AddText("x446 y440 w108 h28 Center Hidden"),
        IV_MainGui.AddText("x554 y440 w36 h28 Center Background20252B c7CC3FF Hidden", "→")
    ]
    IV_Pager[1].OnEvent("Click", IV_PreviousPage)
    IV_Pager[3].OnEvent("Click", IV_NextPage)
}

IV_OpenCard(slot, *) {
    if IV_CardEntries.Has(slot)
        IV_OpenDetail(IV_CardEntries[slot])
}

IV_RenderCards() {
    global IV_Cards, IV_CardEntries, IV_Empty, IV_Pager, IV_Entries, IV_FilteredEntries, IV_Page
    total := IV_FilteredEntries.Length
    pageCount := Max(1, Ceil(total / 6))
    IV_Page := Min(IV_Page, pageCount)
    first := (IV_Page - 1) * 6
    IV_CardEntries := []
    for slot, card in IV_Cards {
        if first + slot > total {
            card.Visible := false
            continue
        }
        entryIndex := IV_FilteredEntries[first + slot]
        IV_CardEntries.Push(entryIndex)
        entry := IV_Entries[entryIndex]
        titleText := IV_IndentText(IV_LimitLines(IV_WrapText(IV_CardTitle(entry.content, entry.source), 30), 2), "  ")
        descriptionText := IV_IndentText(IV_LimitLines(IV_WrapText(IV_CardDescription(entry.content), 30), 2), "  ")
        metadataText := IV_IndentText(IV_LimitLines(IV_WrapText(IV_ShortWhen(entry.when) "  •  " entry.source, 30), 1), "  ")
        badgesText := IV_IndentText(IV_LimitLines(IV_WrapText(IV_BadgeText(entry.tags), 30), 1), "  ")
        cardText := titleText "`n" descriptionText "`n" metadataText "`n" badgesText
        card.Text := cardText
        card.Visible := true
    }
    IV_Empty.Visible := total = 0
    IV_Pager[2].Text := "Page " IV_Page " of " pageCount
    for control in IV_Pager
        control.Visible := pageCount > 1
}

IV_WrapText(text, maxChars := 28) {
    output := ""
    for sourceLine in StrSplit(text, "`n", "`r") {
        words := StrSplit(Trim(sourceLine), A_Space)
        line := ""
        for word in words {
            if word = ""
                continue
            if line != "" && StrLen(line) + StrLen(word) + 1 > maxChars {
                output .= (output = "" ? "" : "`n") line
                line := ""
            }
            line .= (line = "" ? "" : A_Space) word
        }
        if line != ""
            output .= (output = "" ? "" : "`n") line
    }
    return output = "" ? " " : output
}

IV_IndentText(text, indent) {
    output := ""
    for line in StrSplit(text, "`n", "`r")
        output .= (output = "" ? "" : "`n") indent line
    return output
}

IV_LimitLines(text, maxLines) {
    lines := StrSplit(text, "`n", "`r")
    output := ""
    Loop Min(lines.Length, maxLines)
        output .= (output = "" ? "" : "`n") lines[A_Index]
    if lines.Length > maxLines
        output := RTrim(output, ". ") "…"
    return output
}

IV_RoundControl(control, radius := 12) {
    rect := Buffer(16)
    if !DllCall("user32\GetClientRect", "Ptr", control.Hwnd, "Ptr", rect)
        return
    width := NumGet(rect, 8, "Int"), height := NumGet(rect, 12, "Int")
    region := DllCall("gdi32\CreateRoundRectRgn", "Int", 0, "Int", 0, "Int", width + 1, "Int", height + 1, "Int", radius, "Int", radius, "Ptr")
    DllCall("user32\SetWindowRgn", "Ptr", control.Hwnd, "Ptr", region, "Int", 1)
}

IV_OnMainSize(guiObj, minMax, width, height) {
    if minMax = -1
        return
    ; Debounce live resizing so the grid follows the window without excessive redraws.
    SetTimer(IV_RefreshCards, -40)
}

IV_MatchesDate(when, mode) {
    if mode = "All"
        return true
    if !RegExMatch(SubStr(when, 1, 10), "^(\d{4})-(\d{2})-(\d{2})$", &match)
        return false
    dateKey := match[1] match[2] match[3]
    today := FormatTime(, "yyyyMMdd")
    if mode = "Today"
        return dateKey = today
    try daysAgo := DateDiff(today, dateKey, "Days")
    catch
        return false
    if mode = "Yesterday"
        return daysAgo = 1
    if mode = "This Week"
        return daysAgo >= 0 && daysAgo < 7
    return mode = "This Month" ? SubStr(dateKey, 1, 6) = SubStr(today, 1, 6) : true
}

IV_OpenDetail(entryIndex, *) {
    global IV_Entries
    entry := IV_Entries[entryIndex]
    detail := Gui("+Owner" IV_MainGui.Hwnd " +Resize", "Inbox Card")
    detail.BackColor := "14161A"
    detail.MarginX := 24
    detail.MarginY := 20
    detail.SetFont("s9 cAAB0B9", "Segoe UI Semibold")
    detail.Add("Text", "w650 h22", StrReplace(entry.tags, "|", "  •  "))
    detail.SetFont("s17 cF4F4F5", "Segoe UI Semibold")
    detail.Add("Text", "w650 h48", entry.title)
    detail.SetFont("s9 c9DA3AE", "Segoe UI")
    detail.Add("Text", "w650 h22", entry.when)
    detail.Add("Edit", "w650 h390 ReadOnly +VScroll -E0x200 cE6E8EC Background20252B", IV_FormatMarkdown(entry.content))
    editButton := detail.Add("Button", "x24 y540 w150 h30", "Edit Markdown")
    folderButton := detail.Add("Button", "x184 y540 w180 h30", "Open file location")
    editButton.OnEvent("Click", IV_EditMarkdown.Bind(entryIndex))
    folderButton.OnEvent("Click", IV_OpenFileLocation.Bind(entryIndex))
    detail.OnEvent("Close", (*) => detail.Destroy())
    detail.Show("w700 h590")
}

IV_EditMarkdown(entryIndex, *) {
    global IV_Entries
    filePath := IV_Entries[entryIndex].path
    if FileExist(filePath)
        Run('"' filePath '"')
}

IV_OpenFileLocation(entryIndex, *) {
    global IV_Entries
    filePath := IV_Entries[entryIndex].path
    if FileExist(filePath)
        Run('explorer.exe /select,"' filePath '"')
}

IV_FormatMarkdown(content) {
    output := ""
    for line in StrSplit(content, "`n", "`r") {
        line := Trim(line, " `t")
        if RegExMatch(line, "^<!--")
            continue
        if RegExMatch(line, "^## ")
            continue
        if RegExMatch(line, "^### (.+)$", &section)
            output .= "`n" section[1] "`n"
        else
            output .= RegExReplace(line, "\*\*", "") "`n"
    }
    return Trim(output, "`n")
}

IV_Description(block, maxLines := 3, skipLines := 0) {
    output := ""
    meaningful := 0
    for line in StrSplit(block, "`n", "`r") {
        line := Trim(line, " `t")
        if line = "" || RegExMatch(line, "^(#{1,3} |<!--|- \*\*(Created|Updated|Window|App|Explorer Path|Screenshot):|\[.+\]|Window:|App:|Captured Text:|Typed Note:|Clipboard Text|Selected Paths|Screenshot:)")
            continue
        meaningful++
        if meaningful <= skipLines
            continue
        output .= (output = "" ? "" : "`n") RegExReplace(RegExReplace(line, "^[-*] ", ""), "\*\*", "")
        if StrSplit(output, "`n").Length >= maxLines
            break
    }
    return output = "" ? "No text preview" : output
}

IV_CardTitle(block, fallback) => IV_Description(block, 1) = "No text preview" ? fallback : IV_Description(block, 1)
IV_CardDescription(block) => IV_Description(block, 3, 1) = "No text preview" ? "Open card to view the full capture." : IV_Description(block, 3, 1)
IV_ShortWhen(when) => SubStr(when, 1, 16)

IV_BadgeText(tags) {
    parts := StrSplit(tags, "|")
    output := ""
    Loop parts.Length - 1
        output .= (output = "" ? "" : "  •  ") parts[A_Index + 1]
    return output
}

IV_SetTag(tag, *) {
    global IV_ActiveTag, IV_Page
    IV_ActiveTag := tag
    IV_Page := 1
    IV_RefreshCards()
}

IV_OnSearchChange(control, *) {
    global IV_Query, IV_Page
    IV_Query := control.Value
    IV_Page := 1
    SetTimer(IV_RefreshCards, -60)
}

IV_ShowDateMenu(*) {
    global IV_DateMenuGui, IV_MainGui, IV_DateControl
    if IV_DateMenuGui
        IV_DateMenuGui.Destroy()
    IV_DateMenuGui := Gui("+Owner" IV_MainGui.Hwnd " +ToolWindow -Caption", "Inbox date filter")
    IV_DateMenuGui.BackColor := "1D2127"
    IV_DateMenuGui.MarginX := 0
    IV_DateMenuGui.MarginY := 0
    IV_DateMenuGui.SetFont("s9 cD6DAE0", "Segoe UI")
    modes := ["All", "Today", "Yesterday", "This Week", "This Month"]
    for index, mode in modes {
        label := mode = "All" ? "All dates" : mode
        option := IV_DateMenuGui.Add("Text", "x0 y" ((index - 1) * 30) " w150 h30 Center Background1D2127 cD6DAE0", label)
        option.OnEvent("Click", IV_SelectDate.Bind(mode))
    }
    WinGetPos(&dateX, &dateY, &dateWidth, &dateHeight, "ahk_id " IV_DateControl.Hwnd)
    IV_DateMenuGui.Show("x" dateX " y" (dateY + dateHeight) " w" dateWidth " h150")
}

IV_SelectDate(mode, *) {
    global IV_DateMode, IV_DateMenuGui, IV_DateControl, IV_Page
    IV_DateMode := mode
    IV_Page := 1
    if IV_DateMenuGui
        IV_DateMenuGui.Destroy()
    IV_DateMenuGui := 0
    IV_DateControl.Text := IV_DateLabel() "  v"
    IV_RefreshCards()
}

IV_PreviousPage(*) {
    global IV_Page
    if IV_Page > 1 {
        IV_Page--
        IV_RefreshCards()
    }
}

IV_NextPage(*) {
    global IV_Page, IV_FilteredEntries
    if IV_Page < Max(1, Ceil(IV_FilteredEntries.Length / 6)) {
        IV_Page++
        IV_RefreshCards()
    }
}

#HotIf IV_MainGui && WinActive("ahk_id " IV_MainGui.Hwnd)
^f::IV_SearchControl.Focus()
Enter::IV_InitialLoad()
F5::IV_Show()
#HotIf
