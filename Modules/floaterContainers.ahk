; Content and persistence adapter. The dock and bubble renderer own no files.
class UA_BC_State {
    static Restored := false
    static ActiveId := 0
    static RestoreError := ""
}

UA_BC_Find(id) {
    global UA_FB_Bubbles
    for bubble in UA_FB_Bubbles
        if bubble["id"] = id
            return bubble
    return 0
}

UA_BC_CollapsedState() => UA_FB_Setting("collapsedState")

UA_BC_NewKey() {
    static sequence := 0
    sequence++
    return "drop-" A_NowUTC "-" A_TickCount "-" sequence
}

UA_BC_MenuEvent(id, g, control, *) {
    ; Capture row and modifier state before the native context event returns.
    SetTimer(UA_BC_Menu.Bind(id, IsObject(control) ? control.Hwnd : 0, GetKeyState("Shift", "P")), -1)
}

; File dialogs and nested Windows shell menus must run *after* the Floater's
; native menu has closed. Running them from Menu.Show callbacks races GUI
; dismissal and can swallow the action.
UA_BC_DeferAction(action, *) => SetTimer(UA_BC_RunDeferred.Bind(action), -15)

UA_BC_RunDeferred(action) {
    try action.Call()
    catch as err {
        UA_Diag_Record("Floater bubbles", "Bubble context action", err)
        MsgBox("Could not complete the file action.`n" err.Message, "Floater file actions", 48)
    }
}

UA_BC_RevealFile(path) {
    if !FileExist(path)
        throw Error("The selected file or folder no longer exists: " path)
    Run('explorer.exe /select,"' path '"')
}

UA_BC_RenameSelected(path) {
    global UA_FB_Bubbles
    if !FileExist(path)
        throw Error("The selected file or folder no longer exists: " path)
    SplitPath(path, &name, &parent)
    reply := InputBox("New name for the selected file or folder", "Rename selected item", "w420 h135", name)
    if reply.Result != "OK"
        return
    next := Trim(reply.Value)
    if next = "" || next = "." || next = ".." || RegExMatch(next, '[<>:"/\\|?*\x00-\x1F]') || SubStr(next, -1) = "."
        throw ValueError("Enter a valid Windows file or folder name.")
    if next = name
        return
    destination := parent "\" next
    if FileExist(destination)
        throw Error("A file or folder with that name already exists.")
    isDir := DirExist(path)
    if isDir
        DirMove(path, destination)
    else
        FileMove(path, destination)
    batch := UA_FileUndo_Begin("Floater", "Rename selected item")
    UA_FileUndo_Record(batch, "move", path, destination, isDir)
    UA_FileUndo_Commit(batch)
    ; Keep this already-open bubble usable after the rename.
    for bubble in UA_FB_Bubbles
        for entry in bubble["items"]
            if StrLower(entry["path"]) = StrLower(path) {
                entry["path"] := destination
                entry["label"] := next
            }
    UA_FB_RenderChanged()
}

UA_BC_SelectPreview(id) {
    global UA_FB_Bubbles
    changed := false
    for other in UA_FB_Bubbles {
        if other["id"] = id
            continue
        if other.Get("hoverPreview", false) || other["state"] = "peek"
            || (other["state"] = "expanded" && !other["pinned"] && !other.Get("heldOpen", false)) {
            UA_BC_Collapse(other)
            changed := true
        }
    }
    return changed
}

UA_BC_Expand(id, temporary := false) {
    bubble := UA_BC_Find(id)
    if !IsObject(bubble)
        return
    changed := temporary ? UA_BC_SelectPreview(id) : false
    alreadyVisible := bubble["state"] = "expanded" && bubble["visible"] && IsObject(bubble["ctrl"])
        && DllCall("IsWindowVisible", "Ptr", bubble["ctrl"]["gui"].Hwnd)
    if temporary && bubble.Get("hoverPreview", false) && alreadyVisible {
        bubble["activity"] := A_TickCount
        if changed {
            UA_FB_RefreshVisibility()
            UA_FB_RenderChanged()
        }
        return
    }
    if temporary && !bubble.Get("hoverPreview", false) && bubble["state"] != "expanded"
        bubble["returnState"] := bubble["state"]
    if temporary && bubble["state"] = "expanded" && !bubble.Get("hoverPreview", false) {
        if bubble["visible"] && IsObject(bubble["ctrl"])
            && DllCall("IsWindowVisible", "Ptr", bubble["ctrl"]["gui"].Hwnd) {
            if changed {
                UA_FB_RefreshVisibility()
                UA_FB_RenderChanged()
            }
            return
        }
        temporary := false ; reveal a held popup hidden behind the visible-slot limit
    }
    UA_BC_State.ActiveId := id
    bubble["hoverPreview"] := temporary
    bubble["heldOpen"] := !temporary
    bubble["state"] := "expanded"
    bubble["activity"] := A_TickCount
    bubble["collapsedAt"] := 0
    UA_FB_RefreshVisibility()
    UA_FB_RenderChanged()
    UA_FB_EnsureTimer()
}

UA_BC_Collapse(bubble) {
    if UA_BC_State.ActiveId = bubble["id"]
        UA_BC_State.ActiveId := 0
    bubble["state"] := bubble.Get("returnState", UA_BC_CollapsedState())
    bubble["hoverPreview"] := false
    bubble["heldOpen"] := false
    bubble["activity"] := A_TickCount
    bubble["collapsedAt"] := A_TickCount
}

UA_BC_ClosePreview(id) {
    bubble := UA_BC_Find(id)
    if !IsObject(bubble) || !bubble.Get("hoverPreview", false)
        return
    MouseGetPos(, , &hwnd, &child, 2)
    if UA_Dock_EntryAt(child ? child : hwnd).Get("bubbleId", 0) = id
        || (IsObject(hovered := UA_FB_BubbleAt(hwnd)) && hovered["id"] = id)
        || UA_Drag_InProgress() || UA_CT_IsHovering(id)
        return
    UA_BC_Collapse(bubble)
    UA_FB_RenderChanged()
}

UA_BC_Drop(id, paths, text := "") {
    Critical
    bubble := UA_BC_Find(id)
    if !IsObject(bubble)
        return false
    UA_BC_Append(bubble, paths, text)
    bubble["frozen"] := true
    bubble["state"] := "expanded"
    bubble["hoverPreview"] := false
    bubble["heldOpen"] := true
    bubble["activity"] := A_TickCount
    if bubble["pinned"]
        UA_BC_SavePinned()
    UA_FB_RefreshVisibility()
    UA_FB_RenderChanged()
    return true
}

UA_BC_Append(bubble, paths, text := "") {
    seen := Map()
    for item in bubble["items"]
        if item["path"] != ""
            seen[StrLower(item["path"])] := true
    additions := []
    for path in paths {
        if !FileExist(path) || seen.Has(StrLower(path))
            continue
        SplitPath(path, &name)
        additions.Push(Map("label", name, "path", path))
        seen[StrLower(path)] := true
    }
    for item in UA_FB_NormalizeItems(additions)
        bubble["items"].Push(item)
    existing := UA_BC_Text(bubble)
    if text != "" {
        bubble["fullText"] := existing (existing != "" ? "`r`n`r`n" : "") text
        bubble["text"] := StrLengthClamp(bubble["fullText"], 500)
    } else if existing != ""
        bubble["fullText"] := existing
    bubble["kind"] := bubble["items"].Length
        ? (bubble.Get("fullText", "") != "" ? "mixed" : "files") : "text"
    bubble["selected"] := Map()
}

UA_BC_Snapshot(bubble) {
    state := bubble.Get("hoverPreview", false) ? bubble.Get("returnState", "icon") : bubble["state"]
    if state = "peek"
        state := "bubble"
    return Map("title", bubble["title"], "items", UA_Item_Clone(bubble["items"]),
        "kind", bubble["kind"], "text", bubble["text"], "fullText", bubble.Get("fullText", ""),
        "storageKey", bubble.Get("storageKey", "container-" bubble["id"]),
        "state", state, "collapsedState", bubble.Get("returnState", UA_BC_CollapsedState()))
}

UA_BC_SavePinned(path := "") {
    global UA_FB_Bubbles, UA_Floater_Initialized
    if path = "" && (!IsSet(UA_Floater_Initialized) || !UA_Floater_Initialized)
        return false
    if path = "" && UA_BC_State.RestoreError != "" {
        ; Never overwrite a saved collection file that failed to load.
        UA_Floater_ShowDropFeedback("Saved collections could not load; existing data was preserved.", false)
        return false
    }
    snapshots := []
    for bubble in UA_FB_Bubbles
        if bubble["pinned"]
            snapshots.Push(UA_BC_Snapshot(bubble))
    try {
        UA_Config_Write(path != "" ? path : UA_GetConfigPath("FloaterContainers.json"),
            Map("version", 1, "containers", snapshots))
        return true
    } catch as err {
        UA_Diag_Record("Floater containers", "Save pinned content", err)
        UA_Floater_ShowDropFeedback("Pinned collections could not be saved.", false)
        return false
    }
}

UA_BC_RestorePinned(path := "") {
    if UA_BC_State.Restored || !UA_FB_Setting("restoreContainers")
        return
    UA_BC_State.Restored := true
    UA_BC_State.RestoreError := ""
    if path = ""
        path := UA_GetConfigPath("FloaterContainers.json")
    if !FileExist(path)
        return
    try {
        saved := Json.parse(FileRead(path, "UTF-8"), false, true)
        if !(saved is Map) || saved.Get("version", 0) != 1 || !(saved.Get("containers", 0) is Array)
            throw ValueError("Invalid saved Floater containers.")
        for spec in saved["containers"] {
            if !(spec is Map) || !(spec.Get("items", 0) is Array)
                continue
            spec["groupKey"] := spec.Get("storageKey", "restored-" A_Index)
            spec["initialState"] := spec.Get("state", "icon")
            bubble := UA_FB_MergeOrCreate("container", spec)
            bubble["storageKey"] := spec["groupKey"]
            collapsed := spec.Get("collapsedState", UA_BC_CollapsedState())
            bubble["returnState"] := collapsed = "bubble" ? "bubble" : "icon"
            bubble["pinned"] := true
            bubble["frozen"] := true
        }
        UA_FB_RefreshVisibility()
        UA_FB_RenderChanged()
    } catch as err {
        UA_BC_State.RestoreError := err.Message
        UA_Diag_Record("Floater containers", "Restore pinned content", err)
    }
}

UA_BC_SaveToShelf(id, keepCopy := false, *) {
    global UA_Shelf_Items, UA_Shelf_LoadError
    bubble := UA_BC_Find(id)
    if !IsObject(bubble) || !UA_ModuleEnabled("Shelf")
        return
    if UA_Shelf_LoadError != "" {
        MsgBox("Shelf could not load its saved contents. Reload Shelf before saving this collection.", "Save collection")
        return
    }
    before := UA_Shelf_Items.Clone()
    try {
        for item in bubble["items"] {
            path := item["path"]
            if !FileExist(path)
                continue
            if keepCopy {
                root := UA_Shelf_GetCacheDir("Files")
                DirCreate(root)
                SplitPath(path, &name)
                dest := UA_Shelf_UniquePath(root "\" name)
                InStr(FileExist(path), "D") ? DirCopy(path, dest) : FileCopy(path, dest)
                path := dest
            }
            UA_Shelf_AddPath(path, false)
        }
        for item in bubble["items"]
            if item["path"] = "" && item.Get("text", "") != ""
                UA_Shelf_AddText(item["text"], false)
        if bubble.Get("fullText", "") != ""
            UA_Shelf_AddText(bubble["fullText"], false)
        if !UA_Shelf_Save()
            throw Error("Shelf could not save this collection.")
        UA_Shelf_Populate()
    } catch as err {
        UA_Shelf_Items := before
        UA_Shelf_Populate()
        UA_Diag_Record("Floater containers", "Save collection to Shelf", err)
        MsgBox(err.Message, "Save collection")
    }
}

UA_BC_Move(id, mx, my) {
    bubble := UA_BC_Find(id)
    if !IsObject(bubble)
        return
    bubble["floating"] := true
    bubble["heldOpen"] := true
    UA_BC_State.ActiveId := id
    bubble["position"] := Map("x", mx, "y", my)
    bubble["state"] := "expanded"
    bubble["hoverPreview"] := false
    bubble["ignoreClickUntil"] := A_TickCount + 350
    bubble["activity"] := A_TickCount
    UA_FB_RefreshVisibility()
    UA_FB_RenderChanged()
}

UA_BC_Menu(id, control := 0, extended := false) {
    bubble := UA_BC_Find(id)
    if !IsObject(bubble)
        return
    controlHwnd := IsObject(control) ? control.Hwnd : control
    index := controlHwnd ? UA_FB_RowSlot(bubble, controlHwnd) : 0
    if index
        UA_FB_SelectRow(bubble, bubble["scroll"] + index)
    paths := UA_BC_SelectedPaths(bubble)
    if extended && paths.Length && (!controlHwnd || index) {
        UA_BC_DeferAction(UA_Files_ShowShellMenu.Bind(paths, A_ScriptHwnd, true))
        return
    }
    containerMenu := Menu()
    ; A large text item or an unusually long Unicode filename may exceed
    ; the bounded preview; expose its complete source without truncation.
    if index {
        entryIndex := bubble["scroll"] + index
        if entryIndex <= bubble["items"].Length {
            entry := bubble["items"][entryIndex]
            full := entry["path"] != "" ? entry["path"]
                : (entry.Get("text", "") != "" ? entry["text"] : entry["label"])
            containerMenu.Add("View full item...", UA_BC_DeferAction.Bind(UA_FB_OpenText.Bind(full)))
            containerMenu.Add()
        }
    }
    if paths.Length {
        containerMenu.Add("Open", UA_BC_DeferAction.Bind(UA_FB_OpenItem.Bind(Map("path", paths[1]))))
        containerMenu.Add("Reveal in Explorer", UA_BC_DeferAction.Bind(UA_BC_RevealFile.Bind(paths[1])))
        containerMenu.Add("Copy files", UA_BC_DeferAction.Bind(UA_Shelf_SetFileClipboard.Bind(paths, false)))
        containerMenu.Add("Windows file menu…", UA_BC_DeferAction.Bind(UA_Files_ShowShellMenu.Bind(paths, A_ScriptHwnd, true)))
        if paths.Length = 1
            containerMenu.Add("Rename selected file…", UA_BC_DeferAction.Bind(UA_BC_RenameSelected.Bind(paths[1])))
        UA_Files_AddTools(containerMenu, paths, UA_BC_DeferAction)
        containerMenu.Add()
    }
    if bubble.Get("fullText", "") != "" {
        containerMenu.Add("Copy text", UA_BC_DeferAction.Bind(UA_BC_CopyText.Bind(id)))
    }
    containerMenu.Add(bubble["pinned"] ? "Unpin" : "Pin", UA_BC_DeferAction.Bind(UA_FB_TogglePin.Bind(id)))
    containerMenu.Add("Rename bubble…", UA_BC_DeferAction.Bind(UA_BC_Rename.Bind(id)))
    containerMenu.Add("Icon only", UA_BC_DeferAction.Bind(UA_BC_SetMode.Bind(id, "icon")))
    containerMenu.Add("Compact title", UA_BC_DeferAction.Bind(UA_BC_SetMode.Bind(id, "bubble")))
    containerMenu.Add("Expand", UA_BC_DeferAction.Bind(UA_BC_Expand.Bind(id)))
    containerMenu.Add("Save to Shelf", UA_BC_DeferAction.Bind(UA_BC_SaveToShelf.Bind(id, false)))
    containerMenu.Add("Keep independent copies in Shelf", UA_BC_DeferAction.Bind(UA_BC_SaveToShelf.Bind(id, true)))
    containerMenu.Add()
    containerMenu.Add("Dismiss bubble", UA_BC_DeferAction.Bind(UA_FB_Remove.Bind(id)))
    bubble["menuOpen"] := true
    menuWasOpen := UA_Floater_MenuState.Open
    UA_Floater_MenuState.Open := true
    try containerMenu.Show()
    finally {
        UA_Floater_MenuState.Open := menuWasOpen
        bubble["menuOpen"] := false
        bubble["activity"] := A_TickCount
    }
}

UA_BC_SelectedPaths(bubble) {
    paths := []
    for index, item in bubble["items"]
        if (!bubble["selected"].Count || bubble["selected"].Has(index)) && FileExist(item["path"])
            paths.Push(item["path"])
    return paths
}

UA_BC_CopyText(id, *) {
    if IsObject(bubble := UA_BC_Find(id))
        A_Clipboard := UA_BC_Text(bubble)
}

UA_BC_Text(bubble) => bubble.Get("fullText", "") != "" ? bubble["fullText"] : bubble.Get("text", "")

UA_BC_Rename(id) {
    bubble := UA_BC_Find(id)
    if !IsObject(bubble)
        return
    reply := InputBox("Collection name", "Rename container", "w360 h130", bubble["title"])
    if reply.Result = "OK" && Trim(reply.Value) != "" {
        bubble["title"] := Trim(reply.Value)
        bubble["frozen"] := true
        if bubble["pinned"]
            UA_BC_SavePinned()
        UA_FB_RenderChanged()
    }
}

UA_BC_SetMode(id, state) {
    if !IsObject(bubble := UA_BC_Find(id))
        return
    bubble["returnState"] := state
    bubble["floating"] := false
    UA_BC_Collapse(bubble)
    if bubble["pinned"]
        UA_BC_SavePinned()
    UA_FB_RenderChanged()
}
