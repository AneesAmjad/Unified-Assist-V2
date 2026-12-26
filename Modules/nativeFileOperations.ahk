; Native filesystem links and explicit Robocopy transfers.
; No elevation of the main application and no shell interpolation of paths.

global UA_FL_Sources := []
global UA_FT_Active := false

UA_FL_Attributes(path) {
    return DllCall("Kernel32\GetFileAttributesW", "wstr", path, "uint")
}

UA_FL_Path(path) {
    path := Trim(path, " " Chr(34))
    if !RegExMatch(path, "i)^[a-z]:\\") || InStr(path, Chr(34)) || InStr(SubStr(path, 3), ":") || RegExMatch(path, "[*?<>|\x00-\x1F]")
        throw Error("Choose an absolute local drive path.")
    buf := Buffer(65536, 0)
    len := DllCall("Kernel32\GetFullPathNameW", "wstr", path, "uint", 32768, "ptr", buf, "ptr", 0, "uint")
    if !len || len >= 32768
        throw Error("Invalid path: " path)
    result := RTrim(StrGet(buf, len, "UTF-16"), "\")
    if StrLen(result) <= 2
        throw Error("Drive roots are not supported by this operation.")
    return result
}

; Do not traverse a reparse point in any ancestor of an operation.
UA_FL_PlainPath(path, allowMissing := false) {
    path := UA_FL_Path(path)
    current := path
    while StrLen(current) > 2 {
        attr := UA_FL_Attributes(current)
        if attr = 0xFFFFFFFF {
            if !allowMissing || current != path
                throw Error("Path is missing or inaccessible: " current)
        } else if attr & 0x400
            throw Error("Reparse point in path: " current)
        SplitPath(current, , &parent)
        current := RTrim(parent, "\")
    }
    return path
}

UA_FL_Overlap(first, second) {
    a := StrLower(RTrim(first, "\") "\")
    b := StrLower(RTrim(second, "\") "\")
    return InStr(a, b) = 1 || InStr(b, a) = 1
}

UA_FL_OpenHandle(path, access := 0, reparse := true) {
    flags := 0x02000000 | (reparse ? 0x00200000 : 0)
    handle := DllCall("Kernel32\CreateFileW", "wstr", path, "uint", access,
        "uint", 7, "ptr", 0, "uint", 3, "uint", flags, "ptr", 0, "ptr")
    if handle = -1
        throw OSError()
    return handle
}

UA_FL_FinalPath(path) {
    handle := UA_FL_OpenHandle(path, 0, false)
    try {
        buf := Buffer(65536, 0)
        len := DllCall("Kernel32\GetFinalPathNameByHandleW", "ptr", handle, "ptr", buf,
            "uint", 32768, "uint", 1, "uint")
        if !len || len >= 32768
            throw Error("Cannot determine the actual volume/path: " path)
        return StrGet(buf, len, "UTF-16")
    } finally DllCall("Kernel32\CloseHandle", "ptr", handle)
}

UA_FL_HardCount(path) {
    handle := UA_FL_OpenHandle(path)
    try {
        info := Buffer(52, 0)
        if !DllCall("Kernel32\GetFileInformationByHandle", "ptr", handle, "ptr", info)
            throw OSError()
        return NumGet(info, 40, "uint")
    } finally DllCall("Kernel32\CloseHandle", "ptr", handle)
}

UA_FL_Info(path) {
    attr := UA_FL_Attributes(path)
    if attr = 0xFFFFFFFF
        throw Error("Path is missing or inaccessible: " path)
    if !(attr & 0x400) {
        if attr & 0x10
            return {kind: "Directory", target: "", count: 0, tag: 0, dir: true}
        count := UA_FL_HardCount(path)
        return {kind: count > 1 ? "Hard link" : "File", target: "", count: count, tag: 0, dir: false}
    }
    handle := UA_FL_OpenHandle(path)
    try {
        buf := Buffer(16384, 0), bytes := 0
        if !DllCall("Kernel32\DeviceIoControl", "ptr", handle, "uint", 0x900A8,
            "ptr", 0, "uint", 0, "ptr", buf, "uint", buf.Size, "uint*", &bytes, "ptr", 0)
            throw OSError()
        tag := NumGet(buf, 0, "uint")
        if tag != 0xA0000003 && tag != 0xA000000C
            return {kind: "Other reparse point", target: "", count: 0, tag: tag, dir: !!(attr & 0x10)}
        base := tag = 0xA0000003 ? 16 : 20
        offset := NumGet(buf, 12, "ushort"), size := NumGet(buf, 14, "ushort")
        if !size
            offset := NumGet(buf, 8, "ushort"), size := NumGet(buf, 10, "ushort")
        if base + offset + size > bytes || Mod(size, 2) || Mod(offset, 2)
            throw Error("Invalid reparse data.")
        subOffset := NumGet(buf, 8, "ushort"), subSize := NumGet(buf, 10, "ushort")
        if base + subOffset + subSize > bytes || Mod(subSize, 2)
            throw Error("Invalid substitute path.")
        substitute := subSize ? StrGet(buf.Ptr + base + subOffset, subSize // 2, "UTF-16") : ""
        target := size ? StrGet(buf.Ptr + base + offset, size // 2, "UTF-16") : ""
        if SubStr(target, 1, 4) = "\??\"
            target := SubStr(target, 5)
        return {kind: tag = 0xA0000003 ? "Junction / mount point" : "Symbolic link",
            target: target, substitute: substitute, count: 0, tag: tag, dir: !!(attr & 0x10)}
    } finally DllCall("Kernel32\CloseHandle", "ptr", handle)
}

UA_FL_Junction(source, dest) {
    substitute := "\??\" source
    subBytes := StrLen(substitute) * 2, printBytes := StrLen(source) * 2
    dataBytes := 8 + subBytes + 2 + printBytes + 2
    if dataBytes + 8 > 16384
        throw Error("Junction target is too long.")
    data := Buffer(dataBytes + 8, 0)
    NumPut("uint", 0xA0000003, "ushort", dataBytes, "ushort", 0, data, 0)
    NumPut("ushort", 0, "ushort", subBytes, "ushort", subBytes + 2, "ushort", printBytes, data, 8)
    StrPut(substitute, data.Ptr + 16, StrLen(substitute) + 1, "UTF-16")
    StrPut(source, data.Ptr + 16 + subBytes + 2, StrLen(source) + 1, "UTF-16")
    if !DllCall("Kernel32\CreateDirectoryW", "wstr", dest, "ptr", 0)
        throw OSError()
    handle := 0
    try {
        handle := UA_FL_OpenHandle(dest, 0x40000000)
        bytes := 0
        if !DllCall("Kernel32\DeviceIoControl", "ptr", handle, "uint", 0x900A4,
            "ptr", data, "uint", data.Size, "ptr", 0, "uint", 0, "uint*", &bytes, "ptr", 0)
            throw OSError()
    } catch as err {
        if handle
            DllCall("Kernel32\CloseHandle", "ptr", handle), handle := 0
        ; Nonrecursive cleanup only; never remove a target tree.
        DllCall("Kernel32\RemoveDirectoryW", "wstr", dest)
        throw err
    } finally {
        if handle
            DllCall("Kernel32\CloseHandle", "ptr", handle)
    }
}

UA_FL_Pick(sourceHwnd := 0, paths := 0) {
    global UA_FL_Sources
    selected := IsObject(paths) ? paths : GetSelectedFilesUniversal(sourceHwnd)
    if !selected.Length {
        MsgBox("Select files or folders first.", "Pick Link Source", 48)
        return
    }
    next := []
    try {
        for path in selected
            next.Push(UA_FL_PlainPath(path))
        UA_FL_Sources := next
        TrayTip("Unified Assist", "Picked " next.Length " link source(s). Open the destination and use Paste as Link.")
    } catch as err
        MsgBox(err.Message, "Pick Link Source", 48)
}

UA_FL_Paste(destination := "") {
    global UA_FL_Sources
    if !UA_FL_Sources.Length {
        MsgBox("Use Pick Link Source first.", "Paste as Link", 48)
        return
    }
    if destination = ""
        destination := DirSelect("", 0, "Select the destination folder")
    if destination = ""
        return
    sources := UA_FL_Sources.Clone()
    try {
        destination := UA_FL_PlainPath(destination)
        if !DirExist(destination)
            throw Error("Destination must be an existing folder.")
        allFiles := true, allFolders := true
        for source in sources {
            source := UA_FL_PlainPath(source)
            if DirExist(source)
                allFiles := false
            else
                allFolders := false
        }
        choices := ["Symbolic link"]
        if allFiles
            choices.Push("Hard link")
        if allFolders
            choices.Push("Directory junction")
        ui := Gui(, "Paste as Link")
        Theme.ApplyWindow(ui)
        ui.SetFont("s9", "Segoe UI")
        ui.Add("Text", "w460", sources.Length " source(s) into " destination)
        linkTypeCtrl := ui.Add("DropDownList", "w460 Choose1", choices)
        ui.Add("Text", "w460", "Hard links share file data. Symbolic links may require Developer Mode or permission. Links do not create independent backups.")
        ui.Add("Button", "w130 Default", "Create links").OnEvent("Click", Apply)
        ui.Add("Button", "x+10 w100", "Cancel").OnEvent("Click", (*) => ui.Destroy())
        ui.Show()
        Theme.ApplyControls(ui)
    } catch as err
        MsgBox(err.Message, "Paste as Link", 48)
    Apply(*) {
        plans := [], seen := Map(), made := 0
        try {
            kind := linkTypeCtrl.Text
            UA_FL_PlainPath(destination)
            for source in sources {
                source := UA_FL_PlainPath(source)
                SplitPath(source, &name)
                dest := destination "\" name
                key := StrLower(dest)
                if seen.Has(key) || UA_FL_Attributes(dest) != 0xFFFFFFFF
                    throw Error("Name conflict: " dest)
                if DirExist(source) && UA_FL_Overlap(UA_FL_FinalPath(source), UA_FL_FinalPath(destination) "\" name)
                    throw Error("A link cannot be created inside its own target.")
                if kind = "Hard link" && (DirExist(source) || StrLower(SubStr(source, 1, 2)) != StrLower(SubStr(dest, 1, 2)))
                    throw Error("Hard links require files on the same drive.")
                if kind = "Directory junction" && !DirExist(source)
                    throw Error("Junctions require directories.")
                seen[key] := true
                plans.Push({source: source, dest: dest})
            }
            if MsgBox("Create " plans.Length " " kind "(s) in " destination "?", "Paste as Link", "YesNo") != "Yes"
                return
            for plan in plans {
                UA_FL_PlainPath(plan.source)
                UA_FL_PlainPath(destination)
                if UA_FL_Attributes(plan.dest) != 0xFFFFFFFF
                    throw Error("Destination appeared: " plan.dest)
                if kind = "Hard link" {
                    if !DllCall("Kernel32\CreateHardLinkW", "wstr", plan.dest, "wstr", plan.source, "ptr", 0)
                        throw OSError()
                } else if kind = "Directory junction"
                    UA_FL_Junction(plan.source, plan.dest)
                else {
                    flags := (DirExist(plan.source) ? 1 : 0) | 2
                    if !DllCall("Kernel32\CreateSymbolicLinkW", "wstr", plan.dest, "wstr", plan.source, "uint", flags, "uchar")
                        throw OSError()
                }
                made++
            }
            ui.Destroy()
            TrayTip("Unified Assist", "Created " made " link(s).")
        } catch as err {
            UA_Diag_Record("Folder Management", "Create links", err)
            MsgBox("Created " made " link(s) before stopping." Chr(10) err.Message, "Paste as Link", 48)
        }
    }
}

UA_FL_Inspect(sourceHwnd := 0, paths := 0) {
    selected := IsObject(paths) ? paths : GetSelectedFilesUniversal(sourceHwnd)
    if !selected.Length {
        MsgBox("Select a file or folder first.", "Inspect Links", 48)
        return
    }
    lines := []
    for path in selected {
        try {
            info := UA_FL_Info(path)
            line := path Chr(10) info.kind
            if info.target != "" {
                line .= " -> " info.target
                if RegExMatch(info.target, "i)^[a-z]:\\") && !FileExist(info.target)
                    line .= " (target missing or inaccessible)"
            }
            if info.count
                line .= " | Names: " info.count
            if info.tag = 0xA000000C || UA_FL_IsJunction(info) {
                try UA_FL_Resolve(path)
                catch
                    line .= " | Target unavailable"
            }
            lines.Push(line)
        } catch as err
            lines.Push(path Chr(10) err.Message)
    }
    ui := Gui(, "Inspect Links")
    Theme.ApplyWindow(ui)
    ui.SetFont("s9", "Segoe UI")
    ui.Add("Edit", "w680 r14 ReadOnly -Wrap", UA_UnpackJoin(lines))
    ui.Add("Button", "w120", "Copy report").OnEvent("Click", (*) => (A_Clipboard := UA_UnpackJoin(lines)))
    if selected.Length = 1 {
        ui.Add("Button", "x+10 w120", "Remove link...").OnEvent("Click", RemoveLink)
        ui.Add("Button", "xm w120", "Open target").OnEvent("Click", (*) => UA_FL_TargetAction(selected[1], false))
        ui.Add("Button", "x+10 w120", "Copy target").OnEvent("Click", (*) => UA_FL_TargetAction(selected[1], true))
        ui.Add("Button", "x+10 w120", "Find hard links").OnEvent("Click", (*) => UA_FL_ShowHardLinks(selected[1]))
        ui.Add("Button", "x+10 w120", "Repair link...").OnEvent("Click", (*) => UA_FL_Repair(selected[1]))
    }
    ui.Add("Button", "x+10 w100", "Close").OnEvent("Click", (*) => ui.Destroy())
    ui.Show()
    Theme.ApplyControls(ui)
    RemoveLink(*) {
        try {
            path := UA_FL_Path(selected[1])
            SplitPath(path, , &parent)
            ; Never follow an ancestor link or delete an unknown reparse tag.
            UA_FL_PlainPath(parent)
            info := UA_FL_Info(path)
            isJunction := UA_FL_IsJunction(info)
            if info.tag != 0xA000000C && !isJunction
                throw Error("Only symbolic links and ordinary junctions can be removed here.")
            if MsgBox("Remove only this link/name?" Chr(10) path Chr(10) info.kind
                . Chr(10) "This is not a Recycle Bin operation.", "Remove Link", "YesNo") != "Yes"
                return
            UA_FL_PlainPath(parent)
            current := UA_FL_Info(path)
            if !UA_FL_SameLink(current, info)
                throw Error("The link changed after confirmation.")
            api := current.dir ? "Kernel32\RemoveDirectoryW" : "Kernel32\DeleteFileW"
            if !DllCall(api, "wstr", path)
                throw OSError()
            ui.Destroy()
            TrayTip("Unified Assist", "Link name removed.")
        } catch as err {
            UA_Diag_Record("Folder Management", "Remove link", err)
            MsgBox(err.Message, "Remove Link", 48)
        }
    }
}

; Explicit transfer only. Existing normal Explorer copy/move remains unchanged.
; Refuse reparse points rather than following them, including in destination.
UA_FT_Scan(root, destination := false, capture := false) {
    snapshot := Map()
    pending := [root]
    while pending.Length {
        folder := pending.Pop()
        UA_FL_PlainPath(folder)
        findData := Buffer(592, 0)
        handle := DllCall("Kernel32\FindFirstFileW", "wstr", folder "\*", "ptr", findData, "ptr")
        if handle = -1 {
            if A_LastError = 2
                continue
            throw OSError()
        }
        try {
            loop {
                name := StrGet(findData.Ptr + 44, "UTF-16")
                if name != "." && name != ".." {
                    path := folder "\" name
                    attr := NumGet(findData, 0, "uint")
                    if capture
                        snapshot[path] := attr ":" NumGet(findData, 20, "int64") ":" NumGet(findData, 28, "uint") ":" NumGet(findData, 32, "uint")
                    if attr & 0x400
                        throw Error("Reparse point: " path)
                    if attr & 0x10
                        pending.Push(path)
                    else if destination && UA_FL_HardCount(path) > 1
                        throw Error("Destination contains a hard-linked file: " path)
                }
                if !DllCall("Kernel32\FindNextFileW", "ptr", handle, "ptr", findData) {
                    if A_LastError != 18
                        throw OSError()
                    break
                }
            }
        } finally DllCall("Kernel32\FindClose", "ptr", handle)
    }
    return snapshot
}

UA_FT_Validate(source, dest, modeIndex := 1) {
    source := UA_FL_PlainPath(source), dest := UA_FL_PlainPath(dest)
    if !DirExist(source) || !DirExist(dest)
        throw Error("Choose two existing folders.")
    sourceFinal := UA_FL_FinalPath(source), destFinal := UA_FL_FinalPath(dest)
    if UA_FL_Overlap(sourceFinal, destFinal)
        throw Error("Source and destination must not overlap.")
    ; Logs must never be part of a tree being copied or purged.
    logs := UA_GetConfigPath("TransferLogs")
    SplitPath(logs, , &logParent)
    logFinal := DirExist(logs) ? UA_FL_FinalPath(logs) : UA_FL_FinalPath(logParent) "\TransferLogs"
    if UA_FL_Overlap(sourceFinal, logFinal) || UA_FL_Overlap(destFinal, logFinal)
        throw Error("Source/destination overlaps the Unified Assist transfer log folder.")
    sourceSnapshot := UA_FT_Scan(source, false, modeIndex >= 3)
    destSnapshot := UA_FT_Scan(dest, true, modeIndex >= 3)
    if modeIndex = 3 && destSnapshot.Count
        throw Error("Move requires an empty destination to avoid overwriting files.")
    return {source: source, dest: dest, sourceFinal: sourceFinal, destFinal: destFinal,
        sourceSnapshot: sourceSnapshot, destSnapshot: destSnapshot}
}

UA_FT_SnapshotMatches(first, second) {
    if !IsObject(first) || first.sourceFinal != second.sourceFinal || first.destFinal != second.destFinal
        return false
    for pair in [[first.sourceSnapshot, second.sourceSnapshot], [first.destSnapshot, second.destSnapshot]] {
        if pair[1].Count != pair[2].Count
            return false
        for entryPath, stamp in pair[1]
            if !pair[2].Has(entryPath) || pair[2][entryPath] != stamp
                return false
    }
    return true
}

UA_FT_Quote(path) => Chr(34) path Chr(34)

UA_FT_Modes() => ["Copy missing files only", "Copy new and changed files", "Move files (keep source folders)", "Mirror source to destination"]

UA_FT_LogPath() {
    folder := UA_GetConfigPath("TransferLogs")
    DirCreate(folder)
    logPath := folder "\transfer-" FormatTime(, "yyyyMMdd-HHmmss") "-" Random(100000, 999999) ".log"
    if FileExist(logPath)
        throw Error("Log name collision; retry.")
    return logPath
}

UA_FT_Command(plan, modeIndex, logPath, isPreview := false, threadCount := 8, fileRules := "", folderRules := "", uaRestartable := true) {
    if !(modeIndex >= 1 && modeIndex <= 4) || !RegExMatch(String(threadCount), "^\d{1,3}$") || threadCount < 1 || threadCount > 128
        throw Error("Invalid transfer mode or thread count.")
    if !(uaRestartable = 0 || uaRestartable = 1)
        throw Error("Invalid restartable transfer setting.")
    command := UA_FT_Quote(A_WinDir "\System32\robocopy.exe") " " UA_FT_Quote(plan.source) " " UA_FT_Quote(plan.dest)
        . " /E /COPY:DAT /DCOPY:DAT /R:2 /W:1 /MT:" threadCount (uaRestartable ? " /Z" : "") " /XJ /SL /NP /BYTES /UNILOG:" UA_FT_Quote(logPath)
    if modeIndex = 1
        command .= " /XC /XN /XO"
    else if modeIndex = 3
        command .= " /MOV"
    else if modeIndex = 4
        command .= " /PURGE"
    for ruleSet in [{flag: " /XF", value: fileRules}, {flag: " /XD", value: folderRules}] {
        rules := []
        for rawRule in StrSplit(ruleSet.value, ";") {
            rule := Trim(rawRule)
            if rule = ""
                continue
            ; Only base-name patterns, never absolute paths, switches or shell syntax.
            if RegExMatch(rule, '[\\/:<>|"^&\x00-\x1F]') || rule = "." || rule = ".." || SubStr(rule, -1) = "\"
                throw Error("Invalid exclusion pattern: " rule)
            rules.Push(rule)
        }
        if rules.Length {
            command .= ruleSet.flag
            for rule in rules
                command .= " " UA_FT_Quote(rule)
        }
    }
    if isPreview
        command .= " /L"
    return command
}

UA_FT_LoadPresets() {
    cfg := UA_GetConfigPath("TransferPresets.json")
    result := Map()
    result.CaseSense := false
    if !FileExist(cfg)
        return result
    parsed := Json.parse(FileRead(cfg, "UTF-8"), false, true)
    if !(parsed is Map)
        throw Error("Invalid transfer preset file.")
    for presetName, entry in parsed {
        if !RegExMatch(presetName, "^[a-zA-Z0-9 _.-]{1,60}$") || presetName = "Custom" || !(entry is Map)
            throw Error("Invalid transfer preset.")
        modeIndex := entry["mode"], threadCount := entry.Get("threads", 8)
        plan := {source: UA_FL_Path(entry["source"]), dest: UA_FL_Path(entry["dest"])}
        UA_FT_Command(plan, modeIndex, "preview.log", true, threadCount, entry.Get("files", ""), entry.Get("folders", ""), entry.Get("restartable", true))
        result[presetName] := entry
    }
    return result
}

UA_FT_Open(sourceHwnd := 0, paths := 0, presetName := "") {
    selected := IsObject(paths) ? paths : GetSelectedFilesUniversal(sourceHwnd)
    initial := selected.Length = 1 && DirExist(selected[1]) ? selected[1] : ""
    ui := Gui(, "Advanced File Transfer")
    Theme.ApplyWindow(ui)
    ui.SetFont("s9", "Segoe UI")
    ui.Add("Text", "w460", "Saved transfer preset")
    presets := Map(), presetsOk := true
    try presets := UA_FT_LoadPresets()
    catch as err {
        presetsOk := false
        UA_Diag_Record("Folder Management", "Read transfer presets", err)
    }
    presetChoices := ["Custom"]
    for savedName in presets
        presetChoices.Push(savedName)
    presetCtrl := ui.Add("DropDownList", "w250 Choose1", presetChoices)
    savePresetBtn := ui.Add("Button", "x+8 w90", "Save preset")
    deletePresetBtn := ui.Add("Button", "x+8 w90", "Delete")
    savePresetBtn.Enabled := presetsOk
    deletePresetBtn.Enabled := false
    ui.Add("Text", "xm w460", "Source folder")
    src := ui.Add("Edit", "w370", initial)
    ui.Add("Button", "x+8 w80", "Browse").OnEvent("Click", (*) => Pick(src))
    ui.Add("Text", "xm w460", "Destination folder")
    dst := ui.Add("Edit", "w370")
    ui.Add("Button", "x+8 w80", "Browse").OnEvent("Click", (*) => Pick(dst))
    ui.Add("Text", "xm w460", "Operation")
    mode := ui.Add("DropDownList", "w460 Choose1", UA_FT_Modes())
    ui.Add("Text", "w460", "Parallel threads (1–128)")
    threadsCtrl := ui.Add("Edit", "w100 Number", "8")
    uaFastBtn := ui.Add("Button", "x+8 w200", "Optimize for small files")
    uaRestartCtrl := ui.Add("CheckBox", "xm w460 Checked", "Restart interrupted files (slower in some workloads)")
    ui.Add("Text", "w460 r2", "Small-file optimization uses 32 threads and disables per-file restart. Reduce threads for HDDs or slow drives.")
    ui.Add("Text", "w460", "Exclude files (semicolon-separated name patterns)")
    excludeFilesCtrl := ui.Add("Edit", "w460", "")
    ui.Add("Text", "w460", "Exclude folders (semicolon-separated name patterns)")
    excludeDirsCtrl := ui.Add("Edit", "w460", "")
    ui.Add("Text", "w460 r3", "Move removes source files. Mirror deletes destination extras. Both require an explicit destructive-operation confirmation.")
    scheduleBtn := ui.Add("Button", "w170", "Schedule safe copy...")
    status := ui.Add("Text", "w460 r3", "Choose folders and preview. Linked trees and hard-linked destination files are refused.")
    preview := ui.Add("Button", "w110 Default", "Preview")
    view := ui.Add("Button", "x+8 w105 Disabled", "Open log")
    start := ui.Add("Button", "x+8 w110 Disabled", "Start transfer")
    cancel := ui.Add("Button", "x+8 w100 Disabled", "Cancel job")
    uaHistoryBtn := ui.Add("Button", "xm w140", "Transfer history...")
    uaHistoryBtn.OnEvent("Click", (*) => UA_FT_ShowHistory())
    uaLiveLog := ui.Add("Edit", "xm w460 r6 ReadOnly -Wrap HScroll", "")
    uaLogTick := 0, uaLogSize := -1
    job := 0, logPath := "", approved := "", jobPreview := false, started := 0, cancelled := false, approvedPlan := 0, lease := 0
    preview.OnEvent("Click", (*) => Begin(true))
    start.OnEvent("Click", (*) => Begin(false))
    view.OnEvent("Click", (*) => Run(UA_FT_Quote(A_WinDir "\System32\notepad.exe") " " UA_FT_Quote(logPath)))
    cancel.OnEvent("Click", (*) => CancelJob())
    for ctrl in [src, dst, mode, threadsCtrl, excludeFilesCtrl, excludeDirsCtrl]
        ctrl.OnEvent("Change", (*) => Invalidate())
    uaRestartCtrl.OnEvent("Click", (*) => Invalidate())
    uaFastBtn.OnEvent("Click", (*) => OptimizeSmallFiles())
    presetCtrl.OnEvent("Change", (*) => LoadPreset())
    savePresetBtn.OnEvent("Click", (*) => StorePreset())
    deletePresetBtn.OnEvent("Click", (*) => DeletePreset())
    scheduleBtn.OnEvent("Click", (*) => ScheduleCopy())
    if presetName != "" {
        if !presets.Has(presetName) {
            ui.Destroy()
            MsgBox("This saved transfer preset is unavailable.", "Advanced File Transfer", 48)
            return
        }
        presetCtrl.Choose(presetName)
        LoadPreset()
    }
    ui.OnEvent("Close", (*) => CloseUi())
    ui.OnEvent("Escape", (*) => CloseUi())
    ui.Show()
    Theme.ApplyControls(ui)

    Pick(ctrl) {
        if IsObject(job)
            return
        chosen := DirSelect("", 0, "Choose folder")
        if chosen != "" {
            ctrl.Value := chosen
            Invalidate()
        }
    }
    OptimizeSmallFiles() {
        if IsObject(job)
            return
        threadsCtrl.Value := "32"
        uaRestartCtrl.Value := 0
        Invalidate()
    }
    Invalidate() {
        approved := "", approvedPlan := 0
        start.Enabled := false
        scheduleBtn.Enabled := mode.Value <= 2 && !IsObject(job)
    }
    LoadPreset() {
        deletePresetBtn.Enabled := presetsOk && presets.Has(presetCtrl.Text)
        if !presets.Has(presetCtrl.Text)
            return
        entry := presets[presetCtrl.Text]
        src.Value := entry["source"], dst.Value := entry["dest"], mode.Choose(entry["mode"])
        threadsCtrl.Value := entry.Get("threads", 8)
        uaRestartCtrl.Value := entry.Get("restartable", true) ? 1 : 0
        excludeFilesCtrl.Value := entry.Get("files", "")
        excludeDirsCtrl.Value := entry.Get("folders", "")
        Invalidate()
    }
    StorePreset() {
        try {
            reply := InputBox("Name this transfer preset (letters, numbers, spaces, _ . -).", "Save preset", "w430 h150",
                presets.Has(presetCtrl.Text) ? presetCtrl.Text : "")
            if reply.Result != "OK"
                return
            savedName := Trim(reply.Value)
            if !RegExMatch(savedName, "^[a-zA-Z0-9 _.-]{1,60}$") || savedName = "Custom"
                throw Error("Invalid preset name.")
            plan := {source: UA_FL_Path(src.Value), dest: UA_FL_Path(dst.Value)}
            UA_FT_Command(plan, mode.Value, "preview.log", true, threadsCtrl.Value, excludeFilesCtrl.Value, excludeDirsCtrl.Value, uaRestartCtrl.Value)
            fresh := UA_FT_LoadPresets()
            if fresh.Has(savedName) && MsgBox("Replace preset " savedName "?", "Save preset", "YesNo") != "Yes"
                return
            fresh[savedName] := Map("source", plan.source, "dest", plan.dest, "mode", mode.Value,
                "threads", Integer(threadsCtrl.Value), "files", excludeFilesCtrl.Value, "folders", excludeDirsCtrl.Value, "restartable", uaRestartCtrl.Value)
            UA_Config_Write(UA_GetConfigPath("TransferPresets.json"), fresh)
            UA_FT_ActionPresets(true)
            presets := fresh
            RefreshPresets(savedName)
        } catch as err
            MsgBox(err.Message, "Save preset", 48)
    }
    DeletePreset() {
        savedName := presetCtrl.Text
        if !presets.Has(savedName) || MsgBox("Delete preset " savedName "? Existing scheduled tasks are unchanged.", "Delete preset", "YesNo") != "Yes"
            return
        try {
            fresh := UA_FT_LoadPresets()
            if fresh.Has(savedName)
                fresh.Delete(savedName)
            UA_Config_Write(UA_GetConfigPath("TransferPresets.json"), fresh)
            UA_FT_ActionPresets(true)
            presets := fresh
            RefreshPresets("Custom")
        } catch as err
            MsgBox(err.Message, "Delete preset", 48)
    }
    RefreshPresets(savedName) {
        names := ["Custom"]
        for entryName in presets
            names.Push(entryName)
        presetCtrl.Delete()
        presetCtrl.Add(names)
        presetCtrl.Choose(savedName)
        deletePresetBtn.Enabled := presets.Has(savedName)
    }
    ScheduleCopy() {
        try {
            if mode.Value > 2
                throw Error("Move and mirror cannot be scheduled.")
            plan := UA_FT_Validate(src.Value, dst.Value, mode.Value)
            UA_FT_Schedule(plan, mode.Value, threadsCtrl.Value, excludeFilesCtrl.Value, excludeDirsCtrl.Value, uaRestartCtrl.Value)
        } catch as err
            MsgBox(err.Message, "Schedule transfer", 48)
    }
    Begin(isPreview) {
        global UA_FT_Active
        if IsObject(job)
            return
        if UA_FT_Active {
            MsgBox("Another transfer or preview is active.", "Advanced File Transfer", 48)
            return
        }
        lease := UA_Diag_ExclusiveAcquire("file-operations")
        if !IsObject(lease) {
            MsgBox("Another file operation is active.", "Advanced File Transfer", 48)
            return
        }
        UA_FT_Active := true
        try {
            plan := UA_FT_Validate(src.Value, dst.Value, mode.Value)
            signature := plan.source Chr(10) plan.dest Chr(10) mode.Value Chr(10) threadsCtrl.Value Chr(10) excludeFilesCtrl.Value Chr(10) excludeDirsCtrl.Value Chr(10) uaRestartCtrl.Value
            if !isPreview {
                if approved != signature
                    throw Error("Preview these exact settings first.")
                if mode.Value >= 3 {
                    if !UA_FT_SnapshotMatches(approvedPlan, plan)
                        throw Error("A tree changed after preview. Preview again.")
                    word := mode.Value = 3 ? "MOVE" : "MIRROR"
                    warning := mode.Value = 3 ? "Source files will be deleted after transfer." : "Destination extras will be permanently deleted."
                    answer := InputBox(warning Chr(10) "Source: " plan.source Chr(10) "Destination: " plan.dest Chr(10)
                        "Review the preview log. Type " word " to confirm.", "Destructive transfer", "w570 h220")
                    if answer.Result != "OK" || !(answer.Value == word) {
                        UA_FT_Active := false
                        UA_Diag_ExclusiveRelease("file-operations", lease)
                        return
                    }
                } else if MsgBox("Copy to " plan.dest " using " mode.Text "? Review the preview log first.", "Advanced File Transfer", "YesNo") != "Yes" {
                    UA_FT_Active := false
                    UA_Diag_ExclusiveRelease("file-operations", lease)
                    return
                }
                ; Revalidate after confirmation; the preview is not a filesystem lock.
                plan := UA_FT_Validate(plan.source, plan.dest, mode.Value)
                if mode.Value >= 3 && !UA_FT_SnapshotMatches(approvedPlan, plan)
                    throw Error("A tree changed after confirmation. Preview again.")
            }
            logPath := UA_FT_LogPath()
            command := UA_FT_Command(plan, mode.Value, logPath, isPreview, threadsCtrl.Value, excludeFilesCtrl.Value, excludeDirsCtrl.Value, uaRestartCtrl.Value)
            approved := "", jobPreview := isPreview, cancelled := false
            job := ComObject("WScript.Shell").Exec(command)
            started := A_TickCount
            uaLogTick := 0, uaLogSize := -1
            uaLiveLog.Value := ""
            for ctrl in [src, dst, mode, threadsCtrl, uaFastBtn, uaRestartCtrl, excludeFilesCtrl, excludeDirsCtrl, presetCtrl, savePresetBtn, deletePresetBtn, scheduleBtn, preview, start, view]
                ctrl.Enabled := false
            cancel.Enabled := true
            SetTimer(Poll, 300)
            status.Text := isPreview ? "Generating read-only preview..." : "Transferring..."
            ; Signature stays tied to the actual launched settings.
            if isPreview
                approved := signature, approvedPlan := plan
        } catch as err {
            if !IsObject(job) {
                UA_FT_Active := false
                UA_Diag_ExclusiveRelease("file-operations", lease)
            }
            Invalidate()
            UA_Diag_Record("Folder Management", "Advanced transfer", err)
            MsgBox(err.Message, "Advanced File Transfer", 48)
        }
    }
    Poll() {
        global UA_FT_Active
        if !IsObject(job)
            return
        if job.Status = 0 {
            status.Text := (jobPreview ? "Preview running" : "Transfer running") " — " Round((A_TickCount - started) / 1000) " seconds"
            view.Enabled := !!FileExist(logPath)
            UpdateLiveLog()
            return
        }
        SetTimer(Poll, 0)
        UpdateLiveLog(true)
        code := job.ExitCode
        job := 0
        UA_FT_Active := false
        UA_Diag_ExclusiveRelease("file-operations", lease)
        for ctrl in [src, dst, mode, threadsCtrl, uaFastBtn, uaRestartCtrl, excludeFilesCtrl, excludeDirsCtrl, presetCtrl, preview]
            ctrl.Enabled := true
        savePresetBtn.Enabled := presetsOk
        deletePresetBtn.Enabled := presetsOk && presets.Has(presetCtrl.Text)
        scheduleBtn.Enabled := mode.Value <= 2
        cancel.Enabled := false
        view.Enabled := !!FileExist(logPath)
        if cancelled || code >= 8 || code < 0 || !FileExist(logPath)
            approved := "", approvedPlan := 0
        start.Enabled := jobPreview && approved != ""
        status.Text := cancelled ? "Cancelled. Any completed copies remain." :
            (code >= 8 || code < 0 || !FileExist(logPath) ? "Failed or incomplete; inspect the log. Exit code: " code :
            (jobPreview ? "Preview complete. Review the log before starting. Exit code: " code :  "Transfer finished. Review log; exit code: " code))
    }
    UpdateLiveLog(uaForce := false) {
        if !FileExist(logPath) || (!uaForce && A_TickCount - uaLogTick < 1000)
            return
        uaLogTick := A_TickCount
        try {
            uaSize := FileGetSize(logPath)
            if uaSize = uaLogSize && !uaForce
                return
            uaLogSize := uaSize
            uaLiveLog.Value := UA_FT_LogTail(logPath)
            ; EM_SETSEL/EM_SCROLLCARET keep the latest log lines visible.
            SendMessage(0xB1, -1, -1, uaLiveLog.Hwnd)
            SendMessage(0xB7, 0, 0, uaLiveLog.Hwnd)
        }
    }
    CancelJob() {
        if IsObject(job) && MsgBox("Stop this Robocopy process? Completed copies will remain.", "Advanced File Transfer", "YesNo") = "Yes" {
            cancelled := true
            try job.Terminate()
            catch as err
                MsgBox(err.Message, "Advanced File Transfer", 48)
        }
    }
    CloseUi() {
        if IsObject(job) {
            MsgBox("Cancel the running job or wait for it to finish before closing.", "Advanced File Transfer", 48)
            return
        }
        SetTimer(Poll, 0)
        ui.Destroy()
    }
}

; Schedule a snapshot of a non-destructive transfer through the existing scheduler.
UA_FT_Schedule(plan, modeIndex, threadCount, fileRules, folderRules, uaRestartable := true) {
    if modeIndex > 2 || !UA_ModuleEnabled("Automation")
        throw Error("Only safe copy modes can be scheduled; enable Automation first.")
    step := UA_Auto_ModuleStep(modeIndex = 1 ? "transfer_missing" : "transfer_changed",
        plan.source, plan.dest, Map("threads", threadCount, "files", fileRules, "folders", folderRules, "restartable", uaRestartable))
    schedGui := Gui(, "Schedule file transfer")
    Theme.ApplyWindow(schedGui)
    schedGui.Add("Text", "w470", plan.source Chr(10) "→ " plan.dest Chr(10) UA_FT_Modes()[modeIndex])
    schedGui.Add("Text", "w470", "Task name")
    taskLabel := schedGui.Add("Edit", "w470", "File transfer")
    schedGui.Add("Text", "w470", "Repeat")
    repeatCtrl := schedGui.Add("DropDownList", "w470 Choose2", ["Once", "Daily", "Interval"])
    schedGui.Add("Text", "w470", "Start time (local)")
    dateCtrl := schedGui.Add("DateTime", "w240 Choose" DateAdd(A_Now, 5, "Minutes"), "yyyy-MM-dd HH:mm:ss")
    schedGui.Add("Text", "w470", "Interval minutes (only for Interval)")
    intervalCtrl := schedGui.Add("Edit", "w100 Number", "60")
    schedGui.Add("Text", "w470 r2", "Runs only while logged on. Saved paths and options are fixed; changed-file mode may overwrite files.")
    schedGui.Add("Button", "w150 Default", "Create schedule").OnEvent("Click", CreateTask)
    schedGui.Add("Button", "x+10 w100", "Cancel").OnEvent("Click", (*) => schedGui.Destroy())
    schedGui.Show()
    Theme.ApplyControls(schedGui)
    CreateTask(*) {
        try {
            if MsgBox("Schedule this copy with the fixed source and destination?", "Schedule transfer", "YesNo") != "Yes"
                return
            UA_Auto_TaskCreate(taskLabel.Value, "", "", "", repeatCtrl.Text, dateCtrl.Value, intervalCtrl.Value, 0, "", [step])
            schedGui.Destroy()
            TrayTip("Unified Assist", "Transfer scheduled in Automation.")
        } catch as err
            MsgBox(err.Message, "Schedule transfer", 48)
    }
}

UA_FT_RunScheduled(request, step) {
    global UA_FT_Active
    if UA_FT_Active || !UA_Auto_ModuleAlive(request) {
        UA_Auto_ModuleFinish(request, 3)
        return
    }
    lease := UA_Diag_ExclusiveAcquire("file-operations")
    if !IsObject(lease) {
        UA_Auto_ModuleFinish(request, 3)
        return
    }
    UA_FT_Active := true
    try {
        modeIndex := step["action"] = "transfer_missing" ? 1 : 2
        plan := UA_FT_Validate(step["target"], step["args"], modeIndex)
        opts := step["transferOptions"]
        logPath := UA_FT_LogPath()
        command := UA_FT_Command(plan, modeIndex, logPath, false, opts["threads"], opts["files"], opts["folders"], opts.Get("restartable", true))
        if !UA_Auto_ModuleAlive(request)
            throw Error("Scheduled transfer was cancelled.")
        transferJob := ComObject("WScript.Shell").Exec(command)
        SetTimer(PollScheduled, 300)
    } catch as err {
        UA_FT_Active := false
        UA_Diag_ExclusiveRelease("file-operations", lease)
        UA_Diag_Record("Folder Management", "Scheduled transfer", err)
        UA_Auto_ModuleFinish(request, 1)
    }
    PollScheduled() {
        global UA_FT_Active
        if transferJob.Status = 0 {
            if !UA_Auto_ModuleAlive(request)
                try transferJob.Terminate()
            return
        }
        SetTimer(PollScheduled, 0)
        UA_FT_Active := false
        UA_Diag_ExclusiveRelease("file-operations", lease)
        code := transferJob.ExitCode
        ok := UA_Auto_ModuleAlive(request) && code >= 0 && code < 8 && FileExist(logPath)
        UA_Diag_Record("Folder Management", "Scheduled transfer result", "Exit code " code "; log: " logPath)
        UA_Auto_ModuleFinish(request, ok ? 0 : 1)
    }
}


UA_FL_IsJunction(info) {
    ; A drive-letter substitute path identifies an ordinary directory junction,
    ; not a volume mount point (which must never be renamed or removed here).
    return info.tag = 0xA0000003 && SubStr(info.substitute, 1, 4) = "\??\" && RegExMatch(SubStr(info.substitute, 5), "i)^[a-z]:\\")
}

UA_FL_SameLink(current, original) {
    return current.tag = original.tag && current.dir = original.dir
        && current.target == original.target && current.substitute == original.substitute
}

UA_FL_Resolve(path) {
    handle := UA_FL_OpenHandle(path, 0, false)
    try {
        buf := Buffer(65536, 0)
        len := DllCall("Kernel32\GetFinalPathNameByHandleW", "ptr", handle, "ptr", buf,
            "uint", 32768, "uint", 0, "uint")
        if !len || len >= 32768
            throw OSError()
        resolved := StrGet(buf, len, "UTF-16")
        if SubStr(resolved, 1, 8) = "\\?\UNC\"
            return "\\" SubStr(resolved, 9)
        if SubStr(resolved, 1, 4) = "\\?\"
            return SubStr(resolved, 5)
        return resolved
    } finally DllCall("Kernel32\CloseHandle", "ptr", handle)
}

UA_FL_TargetAction(path, copyOnly) {
    try {
        info := UA_FL_Info(path)
        if info.tag != 0xA000000C && !UA_FL_IsJunction(info)
            throw Error("Choose a symbolic link or directory junction.")
        if copyOnly {
            try resolved := UA_FL_Resolve(path)
            catch
                resolved := info.target
            A_Clipboard := resolved
            TrayTip("Unified Assist", "Copied link target.")
        } else {
            resolved := UA_FL_Resolve(path)
            if !FileExist(resolved)
                throw Error("Target is unavailable.")
            explorer := UA_FT_Quote(A_WinDir "\explorer.exe")
            if DirExist(resolved)
                Run(explorer " " UA_FT_Quote(resolved))
            else
                Run(explorer " /select," UA_FT_Quote(resolved))
        }
    } catch as err
        MsgBox(err.Message, "Link target", 48)
}

UA_FL_HardNames(path) {
    path := UA_FL_PlainPath(path)
    if DirExist(path)
        throw Error("Choose a file, not a directory.")
    rootBuf := Buffer(65536, 0)
    if !DllCall("Kernel32\GetVolumePathNameW", "wstr", path, "ptr", rootBuf, "uint", 32768)
        throw OSError()
    rootPath := RTrim(StrGet(rootBuf, "UTF-16"), "\")
    nameBuf := Buffer(65536, 0), capacity := 32768
    handle := DllCall("Kernel32\FindFirstFileNameW", "wstr", path, "uint", 0, "uint*", &capacity, "ptr", nameBuf, "ptr")
    if handle = -1
        throw OSError()
    names := []
    try {
        loop {
            names.Push(rootPath StrGet(nameBuf, "UTF-16"))
            capacity := 32768
            if !DllCall("Kernel32\FindNextFileNameW", "ptr", handle, "uint*", &capacity, "ptr", nameBuf) {
                if A_LastError != 38
                    throw OSError()
                break
            }
        }
    } finally DllCall("Kernel32\FindClose", "ptr", handle)
    return names
}

UA_FL_ShowHardLinks(path) {
    try {
        names := UA_FL_HardNames(path)
        namesGui := Gui(, "Hard-link names")
        Theme.ApplyWindow(namesGui)
        namesGui.Add("Text", "w640", names.Length " name(s) for the same file data")
        namesGui.Add("Edit", "w640 r13 ReadOnly -Wrap", UA_UnpackJoin(names))
        namesGui.Add("Button", "w130", "Copy all paths").OnEvent("Click", (*) => (A_Clipboard := UA_UnpackJoin(names)))
        namesGui.Add("Button", "x+10 w100", "Close").OnEvent("Click", (*) => namesGui.Destroy())
        namesGui.Show()
        Theme.ApplyControls(namesGui)
    } catch as err
        MsgBox(err.Message, "Find hard links", 48)
}

UA_FL_Repair(path) {
    try {
        path := UA_FL_Path(path)
        SplitPath(path, , &parent)
        UA_FL_PlainPath(parent)
        original := UA_FL_Info(path)
        if original.tag != 0xA000000C && !UA_FL_IsJunction(original)
            throw Error("Only symbolic links and ordinary junctions can be repaired.")
        ; Require an unavailable target. Do not replace a functioning link.
        existing := ""
        try existing := UA_FL_Resolve(path)
        if existing != ""
            throw Error("This link has an accessible target. Repair is only for unavailable targets.")
        replacement := original.dir ? DirSelect("", 0, "Choose replacement directory") : FileSelect(1, , "Choose replacement file")
        if replacement = ""
            return
        replacement := UA_FL_PlainPath(replacement)
        if !!DirExist(replacement) != original.dir
            throw Error("Replacement target must have the same file/folder type.")
        if original.dir && UA_FL_Overlap(UA_FL_FinalPath(replacement), UA_FL_FinalPath(parent) "\" SubStr(path, StrLen(parent) + 2))
            throw Error("Replacement would create a recursive link.")
        if MsgBox("Repair " path Chr(10) "New target: " replacement, "Repair link", "YesNo") != "Yes"
            return
        UA_FL_PlainPath(parent)
        UA_FL_PlainPath(replacement)
        if !!DirExist(replacement) != original.dir
            throw Error("Replacement type changed after confirmation.")
        if !UA_FL_SameLink(UA_FL_Info(path), original)
            throw Error("Link changed after confirmation.")
        existing := ""
        try existing := UA_FL_Resolve(path)
        if existing != ""
            throw Error("The original target is accessible now; repair cancelled.")
        backup := parent "\.UA-link-repair-" A_Now "-" Random(100000,999999)
        ; Move the link itself to a unique sibling, never the target.
        if !DllCall("Kernel32\MoveFileW", "wstr", path, "wstr", backup)
            throw OSError()
        try {
            if original.tag = 0xA0000003
                UA_FL_Junction(replacement, path)
            else if !DllCall("Kernel32\CreateSymbolicLinkW", "wstr", path, "wstr", replacement, "uint", (original.dir ? 1 : 0) | 2, "uchar")
                throw OSError()
        } catch as err {
            if !DllCall("Kernel32\MoveFileW", "wstr", backup, "wstr", path)
                throw Error(err.Message Chr(10) "Original link retained at " backup)
            throw err
        }
        ; Leave the backup if anything unexpected changed; never recurse.
        if !UA_FL_SameLink(UA_FL_Info(backup), original)
            throw Error("New link created; original backup changed and was retained: " backup)
        api := original.dir ? "Kernel32\RemoveDirectoryW" : "Kernel32\DeleteFileW"
        if !DllCall(api, "wstr", backup)
            throw Error("New link created; original backup retained: " backup)
        TrayTip("Unified Assist", "Link repaired.")
    } catch as err {
        UA_Diag_Record("Folder Management", "Repair link", err)
        MsgBox(err.Message, "Repair link", 48)
    }
}


UA_FT_IsPresetAction(actionKey) => SubStr(actionKey, 1, 16) = "transfer_preset_"

UA_FT_ActionPresets(refresh := false) {
    static cached := 0
    if !IsObject(cached) || refresh {
        cached := Map()
        try {
            for presetName, entry in UA_FT_LoadPresets() {
                ; Same collision-free UTF-16 key encoding as text cleanup.
                key := "transfer_preset_" SubStr(UA_TC_PresetActionKey(presetName), StrLen("text_cleanup_clip_") + 1)
                cached[key] := presetName
            }
        } catch as err
            UA_Diag_Record("Folder Management", "Load transfer preset actions", err)
    }
    return cached
}

UA_FT_AppendPresetActions(actionList) {
    for actionKey, presetName in UA_FT_ActionPresets() {
        UA_MM_MapActions("Folder Management", actionKey)
        actionList.Push({key: actionKey, name: "Transfer: " presetName, shortcut: "", context: "global"})
    }
}

UA_FT_OpenPresetAction(actionKey) {
    if !UA_ModuleEnabled("Folder Management")
        return false
    presets := UA_FT_ActionPresets()
    if !presets.Has(actionKey) {
        MsgBox("This transfer preset is no longer available.", "Advanced File Transfer", 48)
        return false
    }
    UA_FT_Open(0, [], presets[actionKey])
    return true
}


; Robocopy /UNILOG uses UTF-16LE. Only read a bounded tail even on huge
; transfers; don't infer progress or speed from locale-dependent log lines.
UA_FT_LogTail(uaLogPath, uaMaxBytes := 16384) {
    uaLogFile := FileOpen(uaLogPath, "r", "UTF-16")
    try {
        uaLogLength := uaLogFile.Length
        uaStartAt := Max(2, uaLogLength - uaMaxBytes)
        uaStartAt -= Mod(uaStartAt, 2)
        uaLogFile.Pos := uaStartAt
        uaText := uaLogFile.Read()
        if uaStartAt > 2 {
            uaLineStart := InStr(uaText, Chr(10))
            if uaLineStart
                uaText := SubStr(uaText, uaLineStart + 1)
        }
        return uaText
    } finally uaLogFile.Close()
}

UA_FT_ShowHistory(*) {
    uaHistoryGui := Gui("+Resize +MinSize560x380", "Transfer history")
    Theme.ApplyWindow(uaHistoryGui)
    uaHistoryGui.SetFont("s9", "Segoe UI")
    uaHistoryList := uaHistoryGui.Add("ListView", "x12 y12 w720 h180 -Multi", ["Modified","Log","Bytes","Path"])
    uaHistoryList.ModifyCol(1, 150), uaHistoryList.ModifyCol(2, 320)
    uaHistoryList.ModifyCol(3, "110 Float"), uaHistoryList.ModifyCol(4, 0)
    uaHistoryText := uaHistoryGui.Add("Edit", "x12 y202 w720 h250 ReadOnly -Wrap HScroll", "")
    uaRefreshBtn := uaHistoryGui.Add("Button", "x12 y462 w100 h28", "Refresh")
    uaOpenBtn := uaHistoryGui.Add("Button", "x+8 w130 h28", "Open full log")
    uaCopyBtn := uaHistoryGui.Add("Button", "x+8 w120 h28", "Copy log path")
    uaHistoryList.OnEvent("ItemSelect", ShowHistoryItem)
    uaRefreshBtn.OnEvent("Click", (*) => LoadHistory())
    uaOpenBtn.OnEvent("Click", (*) => OpenHistory())
    uaCopyBtn.OnEvent("Click", (*) => CopyHistoryPath())
    uaHistoryGui.OnEvent("Size", ResizeHistory)
    LoadHistory()
    uaHistoryGui.Show("w744 h502")
    Theme.ApplyControls(uaHistoryGui)

    LoadHistory() {
        uaHistoryList.Delete()
        uaHistoryText.Value := ""
        uaLogsDir := UA_GetConfigPath("TransferLogs")
        Loop Files, uaLogsDir "\transfer-*.log", "F" {
            if UA_FL_Attributes(A_LoopFileFullPath) & 0x400
                continue
            uaHistoryList.Add(, FormatTime(A_LoopFileTimeModified, "yyyy-MM-dd HH:mm:ss"),
                A_LoopFileName, A_LoopFileSize, A_LoopFileFullPath)
        }
        uaHistoryList.ModifyCol(1, "SortDesc")
    }
    ShowHistoryItem(uaCtrl, uaRowNo, uaSelected) {
        if !uaSelected
            return
        try uaHistoryText.Value := UA_FT_LogTail(UA_FL_PlainPath(uaCtrl.GetText(uaRowNo, 4)), 65536)
        catch as uaErr
            uaHistoryText.Value := uaErr.Message
    }
    SelectedLog() {
        uaRowNo := uaHistoryList.GetNext()
        return uaRowNo ? UA_FL_PlainPath(uaHistoryList.GetText(uaRowNo, 4)) : ""
    }
    OpenHistory() {
        try {
            uaSelectedLog := SelectedLog()
            if uaSelectedLog != ""
                Run(UA_FT_Quote(A_WinDir "\System32\notepad.exe") " " UA_FT_Quote(uaSelectedLog))
        } catch as uaErr
            MsgBox(uaErr.Message, "Transfer history", 48)
    }
    CopyHistoryPath() {
        try {
            uaSelectedLog := SelectedLog()
            if uaSelectedLog != ""
                A_Clipboard := uaSelectedLog
        }
    }
    ResizeHistory(uaGui, uaMinMax, uaWidth, uaHeight) {
        if uaMinMax = -1
            return
        uaTopHeight := Max(100, Round((uaHeight - 54) * 0.4))
        uaHistoryList.Move(12, 12, uaWidth - 24, uaTopHeight)
        uaHistoryText.Move(12, 22 + uaTopHeight, uaWidth - 24, Max(50, uaHeight - uaTopHeight - 64))
        uaRefreshBtn.Move(12, uaHeight - 38), uaOpenBtn.Move(120, uaHeight - 38), uaCopyBtn.Move(258, uaHeight - 38)
    }
}
