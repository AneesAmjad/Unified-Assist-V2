; Shelf parks file/folder references and text. Duplicate to Cache copies files
; into the user's Documents\UnifiedAssist\ShelfCache directory.
global UA_Shelf_Options := Map("restoreOnStartup", true, "alwaysOnTop", false)
global UA_Shelf_RowMap := []
global UA_Shelf_List := 0
global UA_Shelf_Status := 0
global UA_Shelf_SavedItems := []
global UA_Shelf_LoadError := ""
global UA_Shelf_Search := 0
global UA_Shelf_TypeFilter := 0
global UA_Shelf_PinnedOnly := 0
global UA_Shelf_Restore := 0
global UA_Shelf_Topmost := 0
global UA_Shelf_TextGui := 0
global UA_Shelf_TextItem := 0
global UA_Shelf_TextValue := 0
global UA_Shelf_Drawers := ["Quick Drop"]
global UA_Shelf_SelectedDrawer := "All"
global UA_Shelf_DrawerButtons := []
global UA_Shelf_DrawerVisible := []
global UA_Shelf_DrawerOverflow := 0
global UA_Shelf_DrawerEdit := 0
global UA_Shelf_DrawerLastWidth := 780
global UA_Shelf_ShowMissing := 0

UA_Shelf_Init() {
    global UA_Shelf_Items, UA_Shelf_Gui, UA_Shelf_Visible
    static initialized := false
    if initialized
        return
    initialized := true
    UA_Shelf_Items := [], UA_Shelf_Gui := 0, UA_Shelf_Visible := false
    UA_Shelf_Load()
    OnMessage(0x004E, UA_Shelf_WM_NOTIFY) ; WM_NOTIFY
}

UA_Shelf_Toggle(*) {
    global UA_Shelf_Visible
    UA_Shelf_Visible ? UA_Shelf_Hide() : UA_Shelf_Show()
}

UA_Shelf_Show(*) {
    global UA_Shelf_Gui, UA_Shelf_Visible, UA_Shelf_ListHwnd, UA_Shelf_List, UA_Shelf_Status
    global UA_Shelf_BtnAdd, UA_Shelf_BtnDuplicate, UA_Shelf_BtnRemove, UA_Shelf_BtnPin
    global UA_Shelf_Search, UA_Shelf_PinnedOnly, UA_Shelf_Restore, UA_Shelf_Topmost, UA_Shelf_Options
    global UA_Shelf_DrawerButtons, UA_Shelf_DrawerOverflow, UA_Shelf_DrawerEdit, UA_Shelf_ShowMissing
    global UA_Shelf_TypeFilter
    if IsObject(UA_Shelf_Gui) && WinExist("ahk_id " UA_Shelf_Gui.Hwnd) {
        UA_Shelf_Status.Text := "Loading Shelf items..."
        UA_Shelf_Gui.Show()
        UA_Shelf_Visible := true
        SetTimer(UA_Shelf_Populate, -1)
        return
    }

    UA_Shelf_Gui := Gui("+Resize +MinSize720x380", "File Shelf")
    UA_Shelf_Gui.OnEvent("Close", UA_Shelf_GuiClose)
    UA_Shelf_Gui.OnEvent("Escape", UA_Shelf_GuiClose)
    UA_Shelf_Gui.OnEvent("Size", UA_Shelf_GuiSize)
    UA_Shelf_Gui.OnEvent("DropFiles", UA_Shelf_OnDrop)
    Theme.ApplyWindow(UA_Shelf_Gui)
    UA_Shelf_Gui.SetFont("s10", "Segoe UI")
    UA_Shelf_Gui.Add("Text", "x10 y16 w54", "Search")
    UA_Shelf_Search := UA_Shelf_Gui.Add("Edit", "x70 y10 w476 h28 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
    UA_Shelf_Search.OnEvent("Change", UA_Shelf_Populate)
    UA_Shelf_TypeFilter := UA_Shelf_Gui.Add("DropDownList", "x564 y10 w120", ["All", "File", "Folder", "Text"])
    UA_Shelf_TypeFilter.Choose(1)
    UA_Shelf_TypeFilter.OnEvent("Change", UA_Shelf_Populate)
    UA_Shelf_DrawerEdit := UA_Shelf_Gui.AddButton("x694 y10 w76 h27", "Drawers...")
    UA_Shelf_DrawerEdit.OnEvent("Click", UA_Shelf_ManageDrawers)
    UA_Shelf_Gui.AddText("x10 y82 w55", "DRAWERS")
    UA_Shelf_DrawerButtons := []
    Loop 8 {
        slot := A_Index
        button := UA_Shelf_Gui.AddButton("x10 y78 w110 h29 Hidden", "")
        button.OnEvent("Click", UA_Shelf_SelectDrawer.Bind(slot))
        UA_Shelf_DrawerButtons.Push(button)
    }
    UA_Shelf_DrawerOverflow := UA_Shelf_Gui.AddButton("x580 y78 w95 h29 Hidden", "More...")
    UA_Shelf_DrawerOverflow.OnEvent("Click", UA_Shelf_OverflowDrawers)
    UA_Shelf_RefreshDrawerOptions()
    UA_Shelf_PinnedOnly := UA_Shelf_Gui.Add("CheckBox", "x10 y46 w120", "Pinned only")
    UA_Shelf_PinnedOnly.OnEvent("Click", UA_Shelf_Populate)
    UA_Shelf_Restore := UA_Shelf_Gui.Add("CheckBox", "x145 y46 w180", "Restore on startup")
    UA_Shelf_Restore.Value := UA_Shelf_Options["restoreOnStartup"]
    UA_Shelf_Restore.OnEvent("Click", UA_Shelf_OptionsChanged)
    UA_Shelf_Topmost := UA_Shelf_Gui.Add("CheckBox", "x345 y46 w160", "Always on top")
    UA_Shelf_Topmost.Value := UA_Shelf_Options["alwaysOnTop"]
    UA_Shelf_Topmost.OnEvent("Click", UA_Shelf_OptionsChanged)
    UA_Shelf_ShowMissing := UA_Shelf_Gui.AddCheckBox("x525 y46 w195", "Show missing references")
    UA_Shelf_ShowMissing.OnEvent("Click", UA_Shelf_Populate)
    UA_Shelf_Gui.Opt(UA_Shelf_Options["alwaysOnTop"] ? "+AlwaysOnTop" : "-AlwaysOnTop")
    ; Keep row order under our control: pinned-first and filtered rows have a
    ; separate map back to the underlying items.
    UA_Shelf_List := UA_Shelf_Gui.Add("ListView", "x10 y118 w760 h302 Multi AltSubmit NoSortHdr", ["Pin", "Type", "Name / Text", "Location"])
    UA_Shelf_ListHwnd := UA_Shelf_List.Hwnd
    UA_Shelf_List.OnEvent("DoubleClick", UA_Shelf_ListDblClick)
    UA_Shelf_List.OnEvent("ContextMenu", UA_Shelf_ListContext)
    UA_Shelf_BtnAdd := UA_Shelf_Gui.Add("Button", "x10 y444 w90 h28", "Add...")
    UA_Shelf_BtnDuplicate := UA_Shelf_Gui.Add("Button", "x106 y444 w122 h28", "Duplicate to Cache")
    UA_Shelf_BtnPin := UA_Shelf_Gui.Add("Button", "x234 y444 w100 h28", "Pin / unpin")
    UA_Shelf_BtnRemove := UA_Shelf_Gui.Add("Button", "x340 y444 w92 h28", "Remove")
    UA_Shelf_Gui.AddButton("x440 y444 w128 h28", "Clean missing...").OnEvent("Click", UA_Shelf_CleanMissing)
    UA_Shelf_Gui.AddButton("x576 y444 w142 h28", "Clear drawer...").OnEvent("Click", UA_Shelf_ClearDrawer)
    UA_Shelf_Status := UA_Shelf_Gui.Add("Text", "x10 y484 w760 h22")
    UA_Shelf_BtnAdd.OnEvent("Click", UA_Shelf_AddMenu)
    UA_Shelf_BtnDuplicate.OnEvent("Click", UA_Shelf_DuplicateSelected)
    UA_Shelf_BtnRemove.OnEvent("Click", UA_Shelf_RemoveSelected)
    UA_Shelf_BtnPin.OnEvent("Click", UA_Shelf_PinSelected)
    UA_Shelf_Status.Text := "Loading Shelf items..."
    UA_Shelf_Gui.Show("w780 h520")
    Theme.ApplyControls(UA_Shelf_Gui)
    UA_Shelf_Visible := true
    SetTimer(UA_Shelf_Populate, -1)
}

UA_Shelf_Hide(*) {
    global UA_Shelf_Gui, UA_Shelf_Visible
    if IsObject(UA_Shelf_Gui)
        try UA_Shelf_Gui.Hide()
    UA_Shelf_Visible := false
}
UA_Shelf_GuiClose(*) => UA_Shelf_Hide()

UA_Shelf_GuiSize(GuiObj, MinMax, Width, Height) {
    global UA_Shelf_List, UA_Shelf_Status, UA_Shelf_Search, UA_Shelf_TypeFilter
    global UA_Shelf_BtnAdd, UA_Shelf_BtnDuplicate, UA_Shelf_BtnRemove, UA_Shelf_BtnPin, UA_Shelf_DrawerEdit
    if (MinMax = -1 || !IsObject(UA_Shelf_List))
        return
    listH := Max(120, Height - 214), buttonY := Height - 76, statusY := Height - 36
    UA_Shelf_Search.Move(,, Max(200, Width - 304))
    UA_Shelf_TypeFilter.Move(Width - 216, 10)
    UA_Shelf_DrawerEdit.Move(Width - 86, 10)
    UA_Shelf_RefreshDrawerOptions(Width)
    UA_Shelf_List.Move(,, Width - 20, listH)
    for button in [UA_Shelf_BtnAdd, UA_Shelf_BtnDuplicate, UA_Shelf_BtnPin, UA_Shelf_BtnRemove]
        button.Move(, buttonY)
    UA_Shelf_Status.Move(, statusY, Max(300, Width - 20))
}

UA_Shelf_Populate(*) {
    global UA_Shelf_Items, UA_Shelf_List, UA_Shelf_RowMap, UA_Shelf_Search, UA_Shelf_PinnedOnly
    global UA_Shelf_SelectedDrawer, UA_Shelf_ShowMissing, UA_Shelf_TypeFilter
    if !IsObject(UA_Shelf_List)
        return
    selected := UA_Shelf_GetSelectedItems()
    query := IsObject(UA_Shelf_Search) ? Trim(UA_Shelf_Search.Value) : ""
    pinnedOnly := IsObject(UA_Shelf_PinnedOnly) && UA_Shelf_PinnedOnly.Value
    typeFilter := IsObject(UA_Shelf_TypeFilter) ? UA_Shelf_TypeFilter.Text : "All"
    UA_Shelf_List.Opt("-Redraw")
    try {
        UA_Shelf_List.Delete(), UA_Shelf_RowMap := []
        for pinned in [true, false] {
            for index, item in UA_Shelf_Items {
                if item.pinned != pinned || (pinnedOnly && !item.pinned)
                    continue
                drawer := HasProp(item, "drawer") ? item.drawer : "Quick Drop"
                if UA_Shelf_SelectedDrawer != "All" && drawer != UA_Shelf_SelectedDrawer
                    continue
                if typeFilter != "All" && item.type != StrLower(typeFilter)
                    continue
                missing := item.type != "text" && !FileExist(item.value)
                if missing && IsObject(UA_Shelf_ShowMissing) && !UA_Shelf_ShowMissing.Value
                    continue
                name := UA_Shelf_ItemName(item)
                if query != "" && !InStr(StrLower(name " " item.value " " item.type), StrLower(query), true)
                    continue
                dir := ""
                if item.type != "text"
                    SplitPath(item.value, , &dir)
                kind := item.type = "text" ? "" : (!FileExist(item.value) ? "⚠" : (InStr(FileExist(item.value), "D") ? "📁" : "📄"))
                row := UA_Shelf_List.Add("", item.pinned ? "Pin" : "", kind, name, dir)
                UA_Shelf_RowMap.Push(index)
                for previous in selected
                    if previous = item {
                        UA_Shelf_List.Modify(row, "Select")
                        break
                    }
            }
        }
    } finally UA_Shelf_List.Opt("+Redraw")
    UA_Shelf_List.ModifyCol(1, 45), UA_Shelf_List.ModifyCol(2, "Center 50"), UA_Shelf_List.ModifyCol(3, 260), UA_Shelf_List.ModifyCol(4, 380)
    UA_Shelf_UpdateStatus()
}

UA_Shelf_ItemName(item) {
    if item.type = "text" {
        preview := Trim(RegExReplace(item.value, "\s+", " "))
        return StrLen(preview) > 100 ? SubStr(preview, 1, 100) "..." : preview
    }
    if item.label != ""
        return item.label
    SplitPath(item.value, &name)
    return name != "" ? name : item.value
}

UA_Shelf_UpdateStatus(Text := "") {
    global UA_Shelf_Items, UA_Shelf_Status, UA_Shelf_RowMap, UA_Shelf_LoadError
    if IsObject(UA_Shelf_Status)
        UA_Shelf_Status.Text := Text != "" ? Text : (UA_Shelf_LoadError != "" ? "Saved Shelf could not be loaded: " UA_Shelf_LoadError : UA_Shelf_RowMap.Length " of " UA_Shelf_Items.Length " item(s). Ctrl+drag Shelf text into editors as plain text.")
}

UA_Shelf_AddPath(ShelfPath, SaveNow := true) {
    global UA_Shelf_Items
    ShelfPath := Trim(ShelfPath, " `t`r`n`"")
    if !FileExist(ShelfPath)
        return false
    for item in UA_Shelf_Items
        if item.type != "text" && StrLower(item.value) = StrLower(ShelfPath)
            return false
    UA_Shelf_Items.Push({type: InStr(FileExist(ShelfPath), "D") ? "folder" : "file", value: ShelfPath, label: "", pinned: false, drawer: "Quick Drop"})
    if SaveNow
        UA_Shelf_Save(), UA_Shelf_Populate()
    return true
}

UA_Shelf_AddText(TextValue, SaveNow := true) {
    global UA_Shelf_Items
    if Trim(TextValue) = ""
        return false
    for item in UA_Shelf_Items
        if item.type = "text" && item.value == TextValue
            return false
    UA_Shelf_Items.Push({type: "text", value: TextValue, label: "", pinned: false, drawer: "Quick Drop"})
    if SaveNow
        UA_Shelf_Save(), UA_Shelf_Populate()
    return true
}

UA_Shelf_AddMenu(*) {
    addMenu := Menu()
    addMenu.Add("Files...", UA_Shelf_AddFiles)
    addMenu.Add("Folder...", UA_Shelf_AddFolder)
    addMenu.Add("Text...", (*) => UA_Shelf_EditText())
    addMenu.Show()
}

UA_Shelf_AddFolder(*) {
    folder := FileSelect("D",, "Add folder to Shelf")
    if folder != ""
        UA_Shelf_AddPath(folder)
}

UA_Shelf_AddFiles(*) {
    shelfSelections := FileSelect("M3",, "Add files to Shelf", "All files (*.*)")
    if !IsObject(shelfSelections)
        return
    for shelfPath in shelfSelections
        UA_Shelf_AddPath(shelfPath, false)
    UA_Shelf_Save(), UA_Shelf_Populate()
}

UA_Shelf_AddFromExplorer(*) {
    shelfFiles := UA_getSelectedFiles()
    if shelfFiles = ""
        return UA_Shelf_AddFiles()
    Loop Parse, shelfFiles, "`n", "`r"
        UA_Shelf_AddPath(A_LoopField, false)
    UA_Shelf_Save(), UA_Shelf_Populate()
}

UA_Shelf_AddFromClipboard(*) {
    UA_Shelf_AddClipboardText(A_Clipboard)
}

UA_Shelf_AddClipboardText(ClipboardText) {
    if Trim(ClipboardText) = ""
        return UA_Shelf_UpdateStatus("Clipboard contains no text or file paths.")
    paths := [], allPaths := true
    Loop Parse, ClipboardText, "`n", "`r" {
        path := Trim(A_LoopField, " `t`"")
        if path = ""
            continue
        if !FileExist(path)
            allPaths := false
        paths.Push(path)
    }
    added := 0
    if allPaths && paths.Length {
        for path in paths
            added += UA_Shelf_AddPath(path, false) ? 1 : 0
    } else
        added := UA_Shelf_AddText(ClipboardText, false) ? 1 : 0
    UA_Shelf_Save(), UA_Shelf_Populate()
    UA_Shelf_UpdateStatus(added ? "Added " added " item(s) from clipboard." : "That item is already on Shelf.")
    return added
}

UA_Shelf_OnDrop(GuiObj, Ctrl, DroppedFiles, X, Y, *) {
    added := 0
    for shelfPath in DroppedFiles
        added += UA_Shelf_AddPath(shelfPath, false) ? 1 : 0
    UA_Shelf_Save(), UA_Shelf_Populate(), UA_Shelf_UpdateStatus("Added " added " dropped reference(s).")
}

UA_Shelf_GetSelectedRows() {
    global UA_Shelf_List
    rows := [], row := 0
    if IsObject(UA_Shelf_List)
        while row := UA_Shelf_List.GetNext(row)
            rows.Push(row)
    return rows
}

UA_Shelf_GetSelectedPaths() {
    paths := []
    for item in UA_Shelf_GetSelectedItems()
        if item.type != "text" && FileExist(item.value)
            paths.Push(item.value)
    return paths
}

UA_Shelf_GetSelectedItems() {
    global UA_Shelf_Items, UA_Shelf_RowMap
    items := []
    for row in UA_Shelf_GetSelectedRows()
        if row <= UA_Shelf_RowMap.Length && UA_Shelf_RowMap[row] <= UA_Shelf_Items.Length
            items.Push(UA_Shelf_Items[UA_Shelf_RowMap[row]])
    return items
}

UA_Shelf_PinSelected(*) {
    items := UA_Shelf_GetSelectedItems()
    pin := false
    for item in items
        if !item.pinned
            pin := true
    for item in items
        item.pinned := pin
    UA_Shelf_Save(), UA_Shelf_Populate()
}

UA_Shelf_OptionsChanged(*) {
    global UA_Shelf_Options, UA_Shelf_Restore, UA_Shelf_Topmost, UA_Shelf_Gui, UA_Shelf_Items, UA_Shelf_SavedItems
    UA_Shelf_Options["restoreOnStartup"] := !!UA_Shelf_Restore.Value
    UA_Shelf_Options["alwaysOnTop"] := !!UA_Shelf_Topmost.Value
    if UA_Shelf_Options["restoreOnStartup"] && !UA_Shelf_Items.Length && UA_Shelf_SavedItems.Length {
        UA_Shelf_Items := UA_Shelf_SavedItems.Clone()
        UA_Shelf_Populate()
    }
    UA_Shelf_Gui.Opt(UA_Shelf_Options["alwaysOnTop"] ? "+AlwaysOnTop" : "-AlwaysOnTop")
    UA_Shelf_Save(false)
}


; Virtual drawers organize Shelf references; they never move source files.
UA_Shelf_HasDrawer(drawers, name) {
    for value in drawers
        if StrLower(value) = StrLower(name)
            return true
    return false
}

UA_Shelf_RefreshDrawerOptions(width := 0) {
    global UA_Shelf_DrawerButtons, UA_Shelf_DrawerVisible, UA_Shelf_DrawerOverflow
    global UA_Shelf_Drawers, UA_Shelf_SelectedDrawer, UA_Shelf_DrawerLastWidth
    if width <= 0
        width := UA_Shelf_DrawerLastWidth
    else
        UA_Shelf_DrawerLastWidth := width
    if !UA_Shelf_DrawerButtons.Length
        return
    names := ["All"]
    for drawer in UA_Shelf_Drawers
        names.Push(drawer)
    UA_Shelf_DrawerVisible := names
    ; Show a row of direct-access drawer buttons, with overflow only when
    ; necessary. The button pool is reused across changes and resizes.
    left := 72, usable := Max(110, width - left - 110)
    slots := Max(1, Min(UA_Shelf_DrawerButtons.Length, Floor(usable / 116)))
    shown := Min(slots, names.Length)
    for index, button in UA_Shelf_DrawerButtons {
        if index <= shown {
            label := names[index]
            button.Text := (label = UA_Shelf_SelectedDrawer ? "● " : "") StrLengthClamp(label, 13)
            button.Move(left + (index - 1) * 116, 78, 110, 29)
            button.Visible := true
        } else
            button.Visible := false
    }
    if names.Length > shown {
        UA_Shelf_DrawerOverflow.Move(left + shown * 116, 78, 92, 29)
        UA_Shelf_DrawerOverflow.Visible := true
    } else
        UA_Shelf_DrawerOverflow.Visible := false
}

UA_Shelf_SetDrawer(name, *) {
    global UA_Shelf_SelectedDrawer
    UA_Shelf_SelectedDrawer := name
    UA_Shelf_RefreshDrawerOptions()
    UA_Shelf_Populate()
}

UA_Shelf_SelectDrawer(slot, *) {
    global UA_Shelf_DrawerVisible
    if slot <= UA_Shelf_DrawerVisible.Length
        UA_Shelf_SetDrawer(UA_Shelf_DrawerVisible[slot])
}

UA_Shelf_OverflowDrawers(*) {
    global UA_Shelf_DrawerVisible, UA_Shelf_DrawerButtons
    ; The visible slot count is derived from displayed button visibility.
    shown := 0
    for button in UA_Shelf_DrawerButtons
        if button.Visible
            shown++
    drawerOverflowMenu := Menu()
    for index, name in UA_Shelf_DrawerVisible
        if index > shown
            drawerOverflowMenu.Add(name, UA_Shelf_SetDrawer.Bind(name))
    drawerOverflowMenu.Show()
}

UA_Shelf_MoveSelectedToDrawer(name, *) {
    global UA_Shelf_Items
    changed := false
    for item in UA_Shelf_GetSelectedItems() {
        item.drawer := name
        changed := true
    }
    if changed
        UA_Shelf_Save(), UA_Shelf_Populate()
}

UA_Shelf_ManageDrawers(*) {
    global UA_Shelf_Drawers, UA_Shelf_SelectedDrawer, UA_Shelf_Items
    response := InputBox("Enter a command: Create, Rename, or Remove", "Manage Shelf drawers", "w370 h130", "Create")
    if response.Result != "OK"
        return
    operation := StrLower(Trim(response.Value))
    if !InStr("|create|rename|remove|", "|" operation "|")
        return
    if operation = "create" {
        next := InputBox("Drawer name", "New Shelf drawer", "w360 h120")
        if next.Result != "OK"
            return
        name := Trim(next.Value)
        if name = "" || UA_Shelf_HasDrawer(UA_Shelf_Drawers, name)
            return
        UA_Shelf_Drawers.Push(name)
    } else {
        old := InputBox("Exact drawer name (Quick Drop cannot be renamed/deleted)", "Shelf drawer", "w390 h120")
        if old.Result != "OK"
            return
        name := Trim(old.Value)
        if StrLower(name) = "quick drop" || !UA_Shelf_HasDrawer(UA_Shelf_Drawers, name)
            return
        if operation = "rename" {
            entered := InputBox("New name for " name, "Rename drawer", "w390 h120", name)
            if entered.Result != "OK" || Trim(entered.Value) = ""
                return
            newName := Trim(entered.Value)
            if newName != name && UA_Shelf_HasDrawer(UA_Shelf_Drawers, newName)
                return
            for i, drawer in UA_Shelf_Drawers
                if StrLower(drawer) = StrLower(name) {
                    UA_Shelf_Drawers[i] := newName
                    break
                }
            for item in UA_Shelf_Items
                if HasProp(item, "drawer") && StrLower(item.drawer) = StrLower(name)
                    item.drawer := newName
            if UA_Shelf_SelectedDrawer = name
                UA_Shelf_SelectedDrawer := newName
        } else {
            if MsgBox("Move this drawer's entries to Quick Drop and remove the drawer? Source files are untouched.", "Remove Shelf drawer", "YesNo Icon?") != "Yes"
                return
            for i, drawer in UA_Shelf_Drawers
                if StrLower(drawer) = StrLower(name) {
                    UA_Shelf_Drawers.RemoveAt(i)
                    break
                }
            for item in UA_Shelf_Items
                if HasProp(item, "drawer") && StrLower(item.drawer) = StrLower(name)
                    item.drawer := "Quick Drop"
            if UA_Shelf_SelectedDrawer = name
                UA_Shelf_SelectedDrawer := "All"
        }
    }
    UA_Shelf_Save()
    UA_Shelf_RefreshDrawerOptions()
    UA_Shelf_Populate()
}

; Explicit cleanup only: a missing drive or cloud mount must never cause an
; irreversible silent purge of the user's saved references.
UA_Shelf_CleanMissing(*) {
    global UA_Shelf_Items
    missing := 0, pinned := 0
    for item in UA_Shelf_Items
        if item.type != "text" && !FileExist(item.value) {
            missing++
            if item.pinned
                pinned++
        }
    if !missing {
        UA_Shelf_UpdateStatus("No missing file or folder references.")
        return
    }
    message := "Remove " missing " missing Shelf reference(s)? Original files are never deleted."
        . (pinned ? "`n" pinned " pinned references will be retained." : "")
        . "`nCheck disconnected drives or OneDrive availability first."
    if MsgBox(message, "Clean Shelf references", "YesNo Icon?") != "Yes"
        return
    before := UA_Shelf_Items.Clone(), removed := 0
    index := UA_Shelf_Items.Length
    while index >= 1 {
        item := UA_Shelf_Items[index]
        if item.type != "text" && !item.pinned && !FileExist(item.value) {
            UA_Shelf_Items.RemoveAt(index)
            removed++
        }
        index--
    }
    if !removed
        return
    if !UA_Shelf_Save() {
        UA_Shelf_Items := before
        UA_Shelf_Populate()
        UA_Shelf_UpdateStatus("Shelf could not save cleaned references.")
        return
    }
    UA_Shelf_Populate()
    UA_Shelf_UpdateStatus("Removed " removed " stale references; no source files were changed.")
}

UA_Shelf_SetFileClipboard(ShelfPaths, Cut := false) {
    if !IsObject(ShelfPaths) || !ShelfPaths.Length
        return false
    chars := 1
    for shelfPath in ShelfPaths
        chars += StrLen(shelfPath) + 1
    hDrop := DllCall("GlobalAlloc", "UInt", 0x42, "UPtr", 20 + chars * 2, "UPtr")
    if !hDrop
        return false
    ptr := DllCall("GlobalLock", "Ptr", hDrop, "UPtr")
    if !ptr {
        DllCall("GlobalFree", "Ptr", hDrop)
        return false
    }
    NumPut("UInt", 20, ptr), NumPut("UInt", 1, ptr, 16)
    offset := 20
    for shelfPath in ShelfPaths {
        StrPut(shelfPath, ptr + offset, "UTF-16")
        offset += (StrLen(shelfPath) + 1) * 2
    }
    NumPut("UShort", 0, ptr + offset), DllCall("GlobalUnlock", "Ptr", hDrop)
    opened := false
    loop 10 {
        if DllCall("OpenClipboard", "Ptr", A_ScriptHwnd) {
            opened := true
            break
        }
        Sleep(20)
    }
    if !opened {
        DllCall("GlobalFree", "Ptr", hDrop)
        return false
    }
    try {
        DllCall("EmptyClipboard")
        if !DllCall("SetClipboardData", "UInt", 0x0F, "Ptr", hDrop, "Ptr") {
            DllCall("GlobalFree", "Ptr", hDrop)
            return false
        }
        ; Clipboard owns hDrop after SetClipboardData succeeds.
        dropEffectFormat := DllCall("RegisterClipboardFormat", "Str", "Preferred DropEffect", "UInt")
        hEffect := DllCall("GlobalAlloc", "UInt", 0x42, "UPtr", 4, "UPtr")
        if !hEffect
            return false
        pEffect := DllCall("GlobalLock", "Ptr", hEffect, "UPtr")
        if !pEffect {
            DllCall("GlobalFree", "Ptr", hEffect)
            return false
        }
        NumPut("UInt", Cut ? 2 : 1, pEffect), DllCall("GlobalUnlock", "Ptr", hEffect)
        if !DllCall("SetClipboardData", "UInt", dropEffectFormat, "Ptr", hEffect, "Ptr") {
            DllCall("GlobalFree", "Ptr", hEffect)
            return false
        }
        return true
    } finally DllCall("CloseClipboard")
}

UA_Shelf_CopySelected(*) {
    items := UA_Shelf_GetSelectedItems(), hasText := false
    for item in items
        if item.type = "text"
            hasText := true
    if hasText {
        values := []
        for item in items
            values.Push(item.value)
        A_Clipboard := UA_Shelf_Join(values)
        return UA_Shelf_UpdateStatus("Copied " items.Length " item(s) as text.")
    }
    paths := UA_Shelf_GetSelectedPaths()
    if UA_Shelf_SetFileClipboard(paths)
        UA_Shelf_UpdateStatus("Copied " paths.Length " reference(s). Paste into Explorer or another app.")
    else if paths.Length
        UA_Shelf_UpdateStatus("Clipboard is unavailable. Try Copy again.")
}

UA_Shelf_CutSelected(*) {
    items := UA_Shelf_GetSelectedItems(), hasText := false, hasFiles := false
    if !items.Length
        return
    for item in items {
        if item.type = "text"
            hasText := true
        else
            hasFiles := true
    }
    if hasText && hasFiles
        return UA_Shelf_UpdateStatus("Select files or text separately to cut.")
    if hasText {
        UA_Shelf_CopySelected()
        UA_Shelf_RemoveSelected()
        return UA_Shelf_UpdateStatus("Text cut from Shelf and copied to clipboard.")
    }
    paths := UA_Shelf_GetSelectedPaths(), rows := UA_Shelf_GetSelectedRows()
    if paths.Length != items.Length
        return UA_Shelf_UpdateStatus("Some files are missing. Select existing files to cut.")
    if UA_Shelf_SetFileClipboard(paths, true) {
        UA_Shelf_RemoveRows(rows)
        UA_Shelf_UpdateStatus("Cut " paths.Length " item(s). Paste to move the originals.")
    } else
        UA_Shelf_UpdateStatus("Clipboard is unavailable. No items were removed; try Cut again.")
}

UA_Shelf_RemoveRows(Rows) {
    global UA_Shelf_Items, UA_Shelf_RowMap, UA_Shelf_List
    indices := Map()
    for row in Rows
        if row >= 1 && row <= UA_Shelf_RowMap.Length
            indices[UA_Shelf_RowMap[row]] := true
    ; After deletion, old raw indices could refer to entirely different items.
    if IsObject(UA_Shelf_List)
        UA_Shelf_List.Modify(0, "-Select")
    ; Display order is pinned-first, so raw indices are not necessarily sorted.
    index := UA_Shelf_Items.Length
    while index >= 1 {
        if indices.Has(index)
            UA_Shelf_Items.RemoveAt(index)
        index--
    }
    UA_Shelf_Save(), UA_Shelf_Populate()
}
UA_Shelf_RemoveSelected(*) => UA_Shelf_RemoveRows(UA_Shelf_GetSelectedRows())

UA_Shelf_ClearDrawer(*) {
    global UA_Shelf_SelectedDrawer, UA_Shelf_Drawers, UA_Shelf_Items
    drawer := UA_Shelf_SelectedDrawer
    if drawer = "All" {
        UA_Shelf_UpdateStatus("Select a specific drawer to clear. Use Clear Shelf for all items.")
        return false
    }
    if !UA_Shelf_HasDrawer(UA_Shelf_Drawers, drawer)
        return false
    count := 0
    for item in UA_Shelf_Items {
        if (HasProp(item, "drawer") ? item.drawer : "Quick Drop") = drawer
            count++
    }
    if !count {
        UA_Shelf_UpdateStatus("This drawer is already empty.")
        return false
    }
    if MsgBox("Remove " count " reference(s) from '" drawer "'? Pinned entries and text in this drawer are included.`n`nSource files will never be deleted.",
        "Clear Shelf drawer", "YesNo Icon?") != "Yes"
        return false
    originalItems := UA_Shelf_Items.Clone()
    index := UA_Shelf_Items.Length
    while index >= 1 {
        if (HasProp(UA_Shelf_Items[index], "drawer")
            ? UA_Shelf_Items[index].drawer : "Quick Drop") = drawer
            UA_Shelf_Items.RemoveAt(index)
        index--
    }
    if !UA_Shelf_Save() {
        UA_Shelf_Items := originalItems
        UA_Shelf_Populate()
        UA_Shelf_UpdateStatus("Could not save the cleared drawer. Its entries were restored.")
        return false
    }
    UA_Shelf_Populate()
    UA_Shelf_UpdateStatus("Cleared " count " reference(s) from " drawer ". Source files untouched.")
    return true
}

UA_Shelf_ClearAll(*) {
    global UA_Shelf_Items
    if UA_Shelf_Items.Length && MsgBox("Remove every item from Shelf, including pinned items and saved text?`n`nOriginal files will not be deleted.", "File Shelf", "YesNo Icon?") = "Yes" {
        UA_Shelf_Items := []
        UA_Shelf_Save(), UA_Shelf_Populate()
    }
}

UA_Shelf_DuplicateSelected(*) {
    paths := UA_Shelf_GetSelectedPaths()
    if !paths.Length
        return UA_Shelf_UpdateStatus("Select existing files or folders to duplicate.")
    root := UA_Shelf_GetCacheDir("Files"), DirCreate(root), made := 0
    batch := UA_FileUndo_Begin("Shelf", "Duplicate to Cache")
    for source in paths {
        SplitPath(source, &name)
        dest := UA_Shelf_UniquePath(root "\" name)
        try {
            InStr(FileExist(source), "D") ? DirCopy(source, dest) : FileCopy(source, dest)
            UA_Shelf_AddPath(dest, false), made++
            UA_FileUndo_Record(batch, "copy", source, dest, InStr(FileExist(source), "D") != 0)
        }
    }
    UA_FileUndo_Commit(batch)
    UA_Shelf_Save(), UA_Shelf_Populate(), UA_Shelf_UpdateStatus("Created " made " independent duplicate(s) in " root)
}

UA_Shelf_UniquePath(SourcePath) {
    if !FileExist(SourcePath)
        return SourcePath
    SplitPath(SourcePath, &name, &dir, &ext, &stem)
    Loop {
        candidate := dir "\" stem " (" A_Index ")" (ext = "" ? "" : "." ext)
        if !FileExist(candidate)
            return candidate
    }
}

UA_Shelf_OpenItem(Row) {
    global UA_Shelf_Items, UA_Shelf_RowMap
    if Row < 1 || Row > UA_Shelf_RowMap.Length
        return
    item := UA_Shelf_Items[UA_Shelf_RowMap[Row]]
    if item.type = "text"
        return UA_Shelf_EditText(item)
    itemPath := item.value
    if FileExist(itemPath)
        Run(InStr(FileExist(itemPath), "D") ? 'explorer.exe "' itemPath '"' : 'explorer.exe /select,"' itemPath '"')
    else
        UA_Shelf_UpdateStatus("This file or folder no longer exists: " itemPath)
}
UA_Shelf_ListDblClick(Ctrl, Row, *) => Row ? UA_Shelf_OpenItem(Row) : 0

UA_Shelf_ListContext(Ctrl, Row, IsRightClick, X, Y, *) {
    global UA_Shelf_Items, UA_Shelf_RowMap, UA_Shelf_Drawers
    shelfContextMenu := Menu()
    if Row > 0 && Row <= UA_Shelf_RowMap.Length {
        item := UA_Shelf_Items[UA_Shelf_RowMap[Row]]
        shelfContextMenu.Add(item.type = "text" ? "Edit text..." : "Open in Explorer", (*) => UA_Shelf_OpenItem(Row))
        shelfContextMenu.Add("Pin / unpin selection", UA_Shelf_PinSelected)
    }
    shelfContextMenu.Add("Copy", UA_Shelf_CopySelected), shelfContextMenu.Add("Cut", UA_Shelf_CutSelected)
    shelfContextMenu.Add("Paste into Shelf", UA_Shelf_AddFromClipboard), shelfContextMenu.Add()
    shelfContextMenu.Add("Add text...", (*) => UA_Shelf_EditText())
    shelfContextMenu.Add("Duplicate to Cache", UA_Shelf_DuplicateSelected)
    moveMenu := Menu()
    for drawer in UA_Shelf_Drawers
        moveMenu.Add(drawer, UA_Shelf_MoveSelectedToDrawer.Bind(drawer))
    shelfContextMenu.Add("Move to drawer", moveMenu)
    shelfContextMenu.Add("Clean missing references...", UA_Shelf_CleanMissing)
    shelfContextMenu.Add("Remove from Shelf", UA_Shelf_RemoveSelected)
    shelfContextMenu.Add("Reload saved Shelf", UA_Shelf_ReloadSaved)
    shelfContextMenu.Add("Clear current drawer...", UA_Shelf_ClearDrawer)
    shelfContextMenu.Add("Clear Shelf...", UA_Shelf_ClearAll), shelfContextMenu.Show()
}

UA_Shelf_SelectAll(*) {
    global UA_Shelf_List
    if IsObject(UA_Shelf_List)
        UA_Shelf_List.Modify(0, "Select")
}

; Start outside WM_NOTIFY so the native drag loop can process GUI messages.
UA_Shelf_WM_NOTIFY(WParam, LParam, Msg, Hwnd) {
    global UA_Shelf_ListHwnd
    if !UA_Shelf_ListHwnd || NumGet(LParam, 0, "Ptr") != UA_Shelf_ListHwnd
        return
    if NumGet(LParam, A_PtrSize * 2, "Int") != -109 ; LVN_BEGINDRAG
        return
    ; NMLISTVIEW.iItem is zero-based. Include the actual dragged row even
    ; when dragging starts before the ListView finishes its selection update.
    row := NumGet(LParam, A_PtrSize = 8 ? 24 : 12, "Int") + 1
    if row > 0 {
        global UA_Shelf_List
        UA_Shelf_List.Modify(row, "Select")
    }
    SetTimer(UA_Shelf_DragSelected, -1)
}

UA_Shelf_DragSelected(*) {
    global UA_Shelf_Gui
    if !GetKeyState("LButton", "P")
        return
    items := UA_Shelf_GetSelectedItems()
    data := 0, initialized := false
    try {
        DllCall("ole32\OleInitialize", "Ptr", 0, "HRESULT")
        initialized := true
        ; Ctrl+drag offers plain text only. Default keeps the existing
        ; virtual-file behavior for Explorer and file-capable drop targets.
        textOnly := GetKeyState("Ctrl", "P") && items.Length && items[1].type = "text"
        data := UA_Shelf_CreateDragData(items, textOnly)
        if !data
            return UA_Shelf_UpdateStatus("Select existing files or text to drag.")
        effect := 0
        result := DllCall("shell32\SHDoDragDrop", "Ptr", UA_Shelf_Gui.Hwnd, "Ptr", data, "Ptr", 0, "UInt", textOnly ? 1 : 7, "UInt*", &effect, "HRESULT")
        if result = 0x40100 && effect { ; DRAGDROP_S_DROP
            UA_Shelf_FinishDrag(items, effect)
            UA_Shelf_UpdateStatus("Dropped " items.Length " item(s).")
        } else if textOnly && UA_QuickNote_AcceptShelfText(items)
            UA_Shelf_UpdateStatus("Dropped text into QuickNote.")
    } catch as err
        UA_Shelf_UpdateStatus("Drag could not start: " err.Message)
    finally {
        if data
            ObjRelease(data)
        if initialized
            DllCall("ole32\OleUninitialize")
    }
}

UA_Shelf_FinishDrag(Items, Effect) {
    global UA_Shelf_Items
    if !(Effect & 2) { ; A copy or link leaves the parked items available.
        UA_Shelf_Populate()
        return
    }
    index := UA_Shelf_Items.Length
    while index >= 1 {
        for dragged in Items
            if dragged = UA_Shelf_Items[index] && (dragged.type = "text" || !FileExist(dragged.value)) {
                UA_Shelf_Items.RemoveAt(index)
                break
            }
        index--
    }
    global UA_Shelf_List
    UA_Shelf_List.Modify(0, "-Select")
    UA_Shelf_Save(), UA_Shelf_Populate()
}

UA_Shelf_GetDataDir() => A_MyDocuments "\UnifiedAssist"
UA_Shelf_GetSavePath() => UA_Shelf_GetDataDir() "\Shelf.json"
UA_Shelf_GetCacheDir(Subdir := "Files") => UA_Shelf_GetDataDir() "\ShelfCache\" Subdir

; Preserve previously duplicated files before the old temporary cache is
; cleared by Windows. Original parked files outside that cache stay references.
UA_Shelf_MigrateCachedPath(Path, Migrated) {
    legacyRoot := A_Temp "\UnifiedAssistShelf\"
    if StrLower(SubStr(Path, 1, StrLen(legacyRoot))) != StrLower(legacyRoot) || !FileExist(Path)
        return Path
    if Migrated.Has(StrLower(Path))
        return Migrated[StrLower(Path)]
    try {
        cachePath := UA_Shelf_GetCacheDir("Files") "\" SubStr(Path, StrLen(legacyRoot) + 1)
        SplitPath(cachePath,, &parentDir)
        DirCreate(parentDir)
        cachePath := UA_Shelf_UniquePath(cachePath)
        InStr(FileExist(Path), "D") ? DirCopy(Path, cachePath) : FileCopy(Path, cachePath)
        Migrated[StrLower(Path)] := cachePath
        return cachePath
    } catch
        return Path
}
UA_Shelf_Save(SaveItems := true) {
    global UA_Shelf_Items, UA_Shelf_Options, UA_Shelf_SavedItems, UA_Shelf_LoadError, UA_Shelf_Drawers
    if UA_Shelf_LoadError != "" {
        UA_Shelf_UpdateStatus("Shelf was not saved because its data could not be loaded. Fix Shelf.json, then choose Reload saved Shelf.")
        return false
    }
    savePath := UA_Shelf_GetSavePath()
    temp := savePath ".tmp"
    try {
        SplitPath(savePath,, &dir)
        DirCreate(dir)
        entries := []
        for item in (SaveItems ? UA_Shelf_Items : UA_Shelf_SavedItems)
            entries.Push(Map("type", item.type, "value", item.value, "label",
                item.type = "text" ? "" : item.label, "pinned", item.pinned,
                "drawer", HasProp(item, "drawer") ? item.drawer : "Quick Drop"))
        data := Map("version", 3, "settings", UA_Shelf_Options, "drawers", UA_Shelf_Drawers, "items", entries)
        if FileExist(temp)
            FileDelete(temp)
        FileAppend(Json.stringify(data), temp, "UTF-8")
        FileMove(temp, savePath, true)
        if SaveItems
            UA_Shelf_SavedItems := UA_Shelf_Items.Clone()
        UA_Shelf_ScheduleBubble()
        return true
    } catch as err {
        try FileDelete(temp)
        UA_Shelf_UpdateStatus("Shelf could not be saved: " err.Message)
        return false
    }
}

; Shelf confirms adds through the drop toast and the duck reactions
; first; the Shelf bubble reveal is deferred until the toast is gone so
; the confirmation and the expanded preview never compete. A burst of
; saves (multi-file drop, editor changes) consolidates into one reveal.
UA_Shelf_ScheduleBubble() {
    SetTimer(UA_Shelf_BubbleReveal, 0)
    SetTimer(UA_Shelf_BubbleReveal, -2000)
}

UA_Shelf_BubbleReveal() {
    if UA_ModuleEnabled("Floater") && UA_ModuleEnabled("Shelf")
        UA_FB_ProviderChanged("shelf")
}

UA_Shelf_RevealBubbleNow() {
    ; An explicit Floater drop is a user-visible event. The save path
    ; schedules the generic delayed provider refresh; replace that delay
    ; with one immediate publish (and never display a duplicate toast).
    SetTimer(UA_Shelf_BubbleReveal, 0)
    UA_Shelf_BubbleReveal()
}

UA_Shelf_Load(Startup := true) {
    global UA_Shelf_Items, UA_Shelf_Options, UA_Shelf_SavedItems, UA_Shelf_LoadError, UA_Shelf_Drawers
    savePath := UA_Shelf_GetSavePath()
    if !FileExist(savePath)
        return
    try {
        parsed := Json.parse(FileRead(savePath, "UTF-8"), false, true)
        options := Map("restoreOnStartup", true, "alwaysOnTop", false)
        drawers := ["Quick Drop"]
        if parsed is Array
            entries := parsed ; Original Shelf.json stored a plain array.
        else if parsed is Map && (parsed.Get("version", 0) = 2 || parsed.Get("version", 0) = 3)
            && parsed.Get("items", 0) is Array {
            entries := parsed["items"]
            settings := parsed.Get("settings", Map())
            if settings is Map
                for key in options
                    options[key] := !!settings.Get(key, options[key])
            if parsed.Get("version", 0) = 3 && parsed.Get("drawers", 0) is Array {
                for drawerName in parsed["drawers"]
                    if drawerName is String && Trim(drawerName) != ""
                        && !UA_Shelf_HasDrawer(drawers, Trim(drawerName))
                        drawers.Push(Trim(drawerName))
            }
        } else
            throw ValueError("Unsupported Shelf data format.")
        restored := [], migrated := Map()
        for entry in entries {
            if !(entry is Map)
                continue
            shelfItemType := entry.Get("type", ""), shelfItemValue := entry.Get("value", "")
            if (shelfItemType = "file" || shelfItemType = "folder") && shelfItemValue != ""
                shelfItemValue := UA_Shelf_MigrateCachedPath(shelfItemValue, migrated)
            if (shelfItemType = "file" || shelfItemType = "folder" || shelfItemType = "text") && shelfItemValue != ""
                restored.Push({type: shelfItemType, value: shelfItemValue,
                        label: shelfItemType = "text" ? "" : entry.Get("label", ""),
                        pinned: !!entry.Get("pinned", false),
                        drawer: UA_Shelf_HasDrawer(drawers, entry.Get("drawer", "Quick Drop"))
                            ? entry.Get("drawer", "Quick Drop") : "Quick Drop"})
        }
        UA_Shelf_Items := !Startup || options["restoreOnStartup"] ? restored : []
        UA_Shelf_SavedItems := restored.Clone(), UA_Shelf_Options := options
        UA_Shelf_Drawers := drawers, UA_Shelf_LoadError := ""
        if migrated.Count
            UA_Shelf_Save(false)
        return true
    } catch as err {
        UA_Shelf_LoadError := err.Message
        UA_Shelf_UpdateStatus("Saved Shelf could not be loaded: " err.Message)
        return false
    }
}

UA_Shelf_ReloadSaved(*) {
    global UA_Shelf_Restore, UA_Shelf_Topmost, UA_Shelf_Options, UA_Shelf_Gui, UA_Shelf_List
    if UA_Shelf_Load(false) {
        UA_Shelf_List.Modify(0, "-Select")
        UA_Shelf_Restore.Value := UA_Shelf_Options["restoreOnStartup"]
        UA_Shelf_Topmost.Value := UA_Shelf_Options["alwaysOnTop"]
        UA_Shelf_Gui.Opt(UA_Shelf_Options["alwaysOnTop"] ? "+AlwaysOnTop" : "-AlwaysOnTop")
        UA_Shelf_Populate()
    }
}

UA_Shelf_Join(values) {
    joined := ""
    for index, value in values
        joined .= (index > 1 ? "`r`n`r`n" : "") value
    return joined
}

UA_Shelf_EditText(Item := 0) {
    global UA_Shelf_TextGui, UA_Shelf_TextItem, UA_Shelf_TextValue, UA_Shelf_Gui
    if IsObject(UA_Shelf_TextGui)
        UA_Shelf_TextGui.Destroy()
    UA_Shelf_TextItem := Item
    g := UA_Shelf_TextGui := Gui(IsObject(UA_Shelf_Gui) ? "+Owner" UA_Shelf_Gui.Hwnd : "", IsObject(Item) ? "Edit Shelf text" : "Add Shelf text")
    Theme.ApplyWindow(g)
    g.Add("Text", "xm w570", "Text")
    UA_Shelf_TextValue := g.Add("Edit", "xm y+6 w570 h260 WantTab c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"), IsObject(Item) ? Item.value : "")
    g.Add("Button", "xm y+14 w110 Default", "Save").OnEvent("Click", UA_Shelf_SaveText)
    g.Add("Button", "x+10 w110", "Cancel").OnEvent("Click", UA_Shelf_CloseText)
    g.OnEvent("Close", UA_Shelf_CloseText)
    g.OnEvent("Escape", UA_Shelf_CloseText)
    Theme.ApplyControls(g)
    g.Show()
    UA_Shelf_TextValue.Focus()
}

UA_Shelf_CloseText(*) {
    global UA_Shelf_TextGui
    if IsObject(UA_Shelf_TextGui)
        UA_Shelf_TextGui.Destroy()
    UA_Shelf_TextGui := 0
}

UA_Shelf_SaveText(*) {
    global UA_Shelf_Items, UA_Shelf_TextItem, UA_Shelf_TextValue
    value := UA_Shelf_TextValue.Value
    if Trim(value) = ""
        return
    if IsObject(UA_Shelf_TextItem) {
        found := false
        for item in UA_Shelf_Items
            if item = UA_Shelf_TextItem {
                item.value := value, item.label := "", found := true
                break
            }
        if !found
            return UA_Shelf_UpdateStatus("That item has already been removed from Shelf.")
    } else
        UA_Shelf_AddText(value, false)
    if UA_Shelf_Save() {
        UA_Shelf_Populate()
        UA_Shelf_CloseText()
    }
}

UA_Shelf_ListFocused() {
    global UA_Shelf_Gui, UA_Shelf_ListHwnd
    return IsObject(UA_Shelf_Gui) && WinActive("ahk_id " UA_Shelf_Gui.Hwnd) && DllCall("GetFocus", "Ptr") = UA_Shelf_ListHwnd
}

UA_Shelf_FocusSearch(*) {
    global UA_Shelf_Search
    UA_Shelf_Search.Focus()
}

#HotIf UA_ModuleEnabled("Shelf") && UA_Shelf_ListFocused()
^c::UA_Shelf_CopySelected()
^x::UA_Shelf_CutSelected()
^v::UA_Shelf_AddFromClipboard()
^d::UA_Shelf_DuplicateSelected()
^a::UA_Shelf_SelectAll()
Delete::UA_Shelf_RemoveSelected()
#HotIf

#HotIf UA_ModuleEnabled("Shelf") && WinActive("File Shelf ahk_class AutoHotkeyGUI")
^f::UA_Shelf_FocusSearch()
#HotIf
