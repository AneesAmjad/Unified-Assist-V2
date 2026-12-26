; ColumnViewTest.ahk
; Finder-like Column View for Windows Explorer (AutoHotkey v2)
#Requires AutoHotkey v2.0+
#SingleInstance Force

; ------------------------------------------------------------------------------
; GLOBAL STATE
; ------------------------------------------------------------------------------
global MaxCols        := 64
global NumGuiCols     := 15

global ColPath        := []
global ColSelection   := []
global ColEntries     := []

global ViewOffset        := 0
global VisibleCols       := 3
global TotalActiveCols   := 1
global FocusedLogicalCol := 1

global ShowHiddenFiles    := false
global gIgnoreSelectEvent := false

global FileClipItems := []
global FileClipMode  := ""

global GlobalSortMode := "Name"
global GlobalSortAscending := true

; Preview state
global PreviewVisible     := false
global PreviewWidth       := 250
global PreviewHeaderCtrl  := ""
global PreviewPaneCtrl    := ""
global PreviewImgCtrl     := ""
global PreviewTextCtrl    := ""
global PreviewInfoCtrl    := ""

; Layout metrics
global UiPad           := 8
global PathBarY        := 8
global PathBarH        := 24
global ToolbarY        := 38
global ToolbarH        := 26
global HeaderY         := 70
global HeaderH         := 20
global ListY           := 90
global InspectorH      := 54
global ScrollH         := 18
global ColGap          := 6
global DefaultColW     := 220
global MinColW         := 140
global BaseVisibleCols := 3
global colInnerW       := 220

global ColSlotWidth := []
global GuiColWidth  := []
global LastGuiW     := 1020
global LastGuiH     := 620

; Drag-resize state
global ResizeActive      := false
global ResizeStartX      := 0
global ResizeSplitIdx    := 0
global ResizeLeftStartW  := 0
global ResizeRightStartW := 0

; Theme — RGB hex for Gui, BGR ints for GDI
global ThemeGuiBgHex   := "202020"
global ThemePanelBgHex := "2B2B2B"
global ThemeSplitHex   := "6A6A6A"

global ThemeWinBgBgr   := 0x202020
global ThemePanelBgBgr := 0x2B2B2B
global ThemeListBgBgr  := 0x2B2B2B
global ThemeTextBgr    := 0xE4E4E4
global ThemeMutedBgr   := 0xB6B6B6
global ThemeSplitBgr   := 0x6A6A6A

global BrushWinBg   := 0
global BrushPanelBg := 0
global BrushListBg  := 0
global BrushSplitBg := 0
global CtrlRole     := Map()

; Control object arrays for direct access (v2 style)
global PaneCtrl   := []
global HeaderCtrl := []
global ListCtrl   := []
global SplitCtrl  := []

Loop MaxCols {
    ColPath.Push("")
    ColSelection.Push(0)
    ColEntries.Push([])
}
Loop NumGuiCols {
    ColSlotWidth.Push(DefaultColW)
    GuiColWidth.Push(DefaultColW)
}

; ------------------------------------------------------------------------------
; GUI CREATION
; ------------------------------------------------------------------------------
global MyGui := Gui("+Resize +MinSize820x500", "Column View")
MyGui.MarginX := 0
MyGui.MarginY := 0
MyGui.BackColor := ThemeGuiBgHex
MyGui.SetFont("s10", "Segoe UI")

global PathBarCtrl := MyGui.Add("Edit", "x8 y8 w804 h24 -VScroll -E0x200")
PathBarCtrl.OnEvent("Focus",     OnPathBarFocus)
PathBarCtrl.OnEvent("LoseFocus", OnPathBarLoseFocus)
CtrlRole[PathBarCtrl.Hwnd] := "path"

Loop NumGuiCols {
    MyGui.SetFont("s9", "Segoe UI")
    p := MyGui.Add("Text", "x0 y0 w200 h300 Hidden +0x100 Background" ThemePanelBgHex)
    PaneCtrl.Push(p)
    CtrlRole[p.Hwnd] := "pane"

    h := MyGui.Add("Text", "x0 y0 w200 h20 Hidden +0x200")
    HeaderCtrl.Push(h)
    CtrlRole[h.Hwnd] := "header"

    MyGui.SetFont("s10", "Segoe UI")
    lb := MyGui.Add("ListBox", "x0 y0 w200 h300 AltSubmit Hidden -E0x200 -Border +Multi")
    lb.OnEvent("Change",      OnSelectCol)
    lb.OnEvent("DoubleClick", OnSelectColDbl)
    ListCtrl.Push(lb)
    CtrlRole[lb.Hwnd] := "list"
}

Loop NumGuiCols - 1 {
    s := MyGui.Add("Text", "x0 y0 w6 h300 Hidden +0x100 Background" ThemeSplitHex)
    s.OnEvent("Click", StartResize)
    SplitCtrl.Push(s)
    CtrlRole[s.Hwnd] := "split"
}

; Preview controls
MyGui.SetFont("s9", "Segoe UI")
PreviewPaneCtrl := MyGui.Add("Text", "x0 y0 w250 h300 Hidden +0x100 Background" ThemePanelBgHex)
CtrlRole[PreviewPaneCtrl.Hwnd] := "pane"

PreviewHeaderCtrl := MyGui.Add("Text", "x0 y0 w250 h20 Hidden +0x200", "Preview")
CtrlRole[PreviewHeaderCtrl.Hwnd] := "header"

PreviewImgCtrl := MyGui.Add("Picture", "x0 y0 w250 h280 Hidden +0x100")
PreviewTextCtrl := MyGui.Add("Edit", "x0 y0 w250 h280 Hidden ReadOnly +VScroll -E0x200")
CtrlRole[PreviewTextCtrl.Hwnd] := "pane"
PreviewInfoCtrl := MyGui.Add("Edit", "x0 y0 w250 h100 Hidden ReadOnly -VScroll -E0x200")
CtrlRole[PreviewInfoCtrl.Hwnd] := "pane"

; Toolbar UI Controls
MyGui.SetFont("s9", "Segoe UI")
global FavListNames := ["Desktop", "Documents", "Downloads"]
global FavListPaths := [A_Desktop, A_MyDocuments, "C:\Users\" A_UserName "\Downloads"]
global FavFile := A_ScriptDir "\favorites.ini"

global FavMenu := Menu()
global SortMenu := Menu()

global UpBtnCtrl := MyGui.Add("Button", "x8 y" ToolbarY " w30 h24", "↑")
UpBtnCtrl.OnEvent("Click", NavParent)
global FavBtnCtrl := MyGui.Add("Button", "x42 y" ToolbarY " w110 h24", "Favorites ▾")
FavBtnCtrl.OnEvent("Click", OnShowFavMenu)
global AddFavBtnCtrl := MyGui.Add("Button", "x156 y" ToolbarY " w40 h24", "+ Fav")
AddFavBtnCtrl.OnEvent("Click", OnAddFavClick)
global DelFavBtnCtrl := MyGui.Add("Button", "x200 y" ToolbarY " w34 h24", "- Fav")
DelFavBtnCtrl.OnEvent("Click", OnShowDelFavMenu)
global SearchBoxCtrl := MyGui.Add("Edit", "x238 y" ToolbarY " w150 h24 -VScroll -E0x200 vSearchBoxVal")
SendMessage(0x1501, 1, StrPtr("Search Column..."), SearchBoxCtrl.Hwnd) ; EM_SETCUEBANNER
SearchBoxCtrl.OnEvent("Change", OnSearchChange)
SearchBoxCtrl.OnEvent("Focus", OnPathBarFocus)    ; Reuse hotkey disable
SearchBoxCtrl.OnEvent("LoseFocus", OnPathBarLoseFocus)
global SortBtnCtrl := MyGui.Add("Button", "x392 y" ToolbarY " w110 h24", "Sort by Name ▾")
SortBtnCtrl.OnEvent("Click", OnShowSortMenu)
global SortDirBtnCtrl := MyGui.Add("Button", "x504 y" ToolbarY " w30 h24", "▲")
SortDirBtnCtrl.OnEvent("Click", OnToggleSortDir)
global TogglePreviewBtnCtrl := MyGui.Add("Button", "x536 y" ToolbarY " w30 h24", "👁")
TogglePreviewBtnCtrl.OnEvent("Click", TogglePreview)

SortMenu.Add("Sort by Name", OnMenuSortModeChange)
SortMenu.Add("Sort by Size", OnMenuSortModeChange)
SortMenu.Add("Sort by Modified Date", OnMenuSortModeChange)

CtrlRole[SearchBoxCtrl.Hwnd] := "path"

MyGui.SetFont("s9", "Segoe UI")
global InspectorCtrl := MyGui.Add("Edit", "x8 y420 w804 h54 ReadOnly -VScroll -E0x200")
CtrlRole[InspectorCtrl.Hwnd] := "inspector"
global HScrollCtrl := MyGui.Add("Slider", "x0 y482 w820 h18 Range0-10 AltSubmit NoTicks")
HScrollCtrl.OnEvent("Change", OnScroll)

MyGui.OnEvent("Size",        OnGuiSize)
MyGui.OnEvent("Close",       OnGuiClose)
MyGui.OnEvent("ContextMenu", OnGuiContextMenu)
MyGui.OnEvent("DropFiles",   OnDropFiles)

InitTheme()
LoadFavorites()
ApplyDarkTitleBar(MyGui.Hwnd)

; ------------------------------------------------------------------------------
; CONTEXT MENU
; ------------------------------------------------------------------------------
global CtxMenu := Menu()
CtxMenu.Add("Open",             ContextOpen)
CtxMenu.Add("Open in Explorer", ContextOpenInExplorer)
CtxMenu.Add()
CtxMenu.Add("New Folder",       ContextNewFolder)
CtxMenu.Add()
CtxMenu.Add("Copy",             ContextCopy)
CtxMenu.Add("Cut",              ContextCut)
CtxMenu.Add("Paste",            ContextPaste)
CtxMenu.Add()
CtxMenu.Add("Copy Path",        ContextCopyPath)
CtxMenu.Add("Rename",           ContextRename)
CtxMenu.Add("Delete",           ContextDelete)
CtxMenu.Add("Properties",       ContextProperties)
CtxMenu.Add()
CtxMenu.Add("Toggle Preview",   TogglePreview)

; ------------------------------------------------------------------------------
; HOTKEYS (scoped to this window)
; ------------------------------------------------------------------------------
HotIfWinActive("ahk_id " MyGui.Hwnd)
Hotkey("Enter",      ContextOpen)
Hotkey("^Enter",     ContextOpenInExplorer)
Hotkey("!Enter",     ContextProperties)
Hotkey("^+n",        ContextNewFolder)
Hotkey("^c",         ContextCopy)
Hotkey("^x",         ContextCut)
Hotkey("^v",         ContextPaste)
Hotkey("^+c",        ContextCopyPath)
Hotkey("F2",         ContextRename)
Hotkey("Delete",     ContextDelete)
Hotkey("Right",      NavRight)
Hotkey("Left",       NavLeft)
Hotkey("Backspace",  NavParent)
Hotkey("!Up",        NavParent)
Hotkey("+WheelUp",   ScrollLeft)
Hotkey("+WheelDown", ScrollRight)
Hotkey("^h",         ToggleHidden)
Hotkey("^p",         TogglePreview)
Hotkey("F5",         RefreshColumns)
Hotkey("AppsKey",    ShowContextMenu)
Hotkey("+F10",       ShowContextMenu)
Hotkey("~LButton",   OnLButtonDrag)
HotIf()

; Show window immediately on launch
ShowColumnView()

; ==============================================================================
; FUNCTIONS
; ==============================================================================

ShowColumnView(*) {
    global MyGui, LastGuiW, LastGuiH
    currentPath := GetCurrentExplorerPath()
    if currentPath = ""
        currentPath := A_MyDocuments
    ResetColumns(currentPath)
    MyGui.Show("w" LastGuiW " h" LastGuiH)
    ApplyDarkTitleBar(MyGui.Hwnd)
    ApplyLayout(LastGuiW, LastGuiH, true)
    FocusLogicalColumn(1)
}

; ------------------------------------------------------------------------------
; RESET
; ------------------------------------------------------------------------------
ResetColumns(rootPath) {
    global MaxCols, NumGuiCols, ColPath, ColSelection, ColEntries
    global ViewOffset, TotalActiveCols, FocusedLogicalCol, LastGuiW, LastGuiH
    global HeaderCtrl, ListCtrl

    if !InStr(FileExist(rootPath), "D")
        rootPath := A_MyDocuments
    rootPath := NormalizeFolderPath(rootPath)

    Loop MaxCols {
        ColPath[A_Index]      := ""
        ColSelection[A_Index] := 0
        ColEntries[A_Index]   := []
    }

    ColPath[1]        := rootPath
    ViewOffset        := 0
    TotalActiveCols   := 1
    FocusedLogicalCol := 1

    Loop NumGuiCols {
        HeaderCtrl[A_Index].Text := ""
        ListCtrl[A_Index].Delete()
    }

    ApplyLayout(LastGuiW, LastGuiH, true)
    UpdateInspector(1)
}

; ------------------------------------------------------------------------------
; RENDERING
; ------------------------------------------------------------------------------
UpdateView() {
    global NumGuiCols, ViewOffset, VisibleCols, TotalActiveCols
    global ColPath, ColSelection, HScrollCtrl
    global PaneCtrl, HeaderCtrl, ListCtrl

    EnsureViewOffsetWithinBounds()

    maxScroll := TotalActiveCols - VisibleCols
    if maxScroll < 0
        maxScroll := 0

    HScrollCtrl.Opt("+Range0-" maxScroll)
    HScrollCtrl.Value := ViewOffset

    Loop NumGuiCols {
        guiIdx     := A_Index
        logicalIdx := ViewOffset + guiIdx

        if guiIdx > VisibleCols {
            PaneCtrl[guiIdx].Visible := false
            HeaderCtrl[guiIdx].Visible := false
            ListCtrl[guiIdx].Visible := false
            continue
        }

        HeaderCtrl[guiIdx].Visible := true

        if logicalIdx <= TotalActiveCols && ColPath[logicalIdx] != "" {
            folderPath := ColPath[logicalIdx]
            itemCount  := PopulateList(guiIdx, logicalIdx, folderPath)
            suffix     := itemCount = 1 ? " (1 item)" : " (" itemCount " items)"
            HeaderCtrl[guiIdx].Text := GetLeafName(folderPath) suffix
            PaneCtrl[guiIdx].Visible := false
            ListCtrl[guiIdx].Visible := true

            val := ColSelection[logicalIdx]
            selIdx := IsNumber(val) ? val : 0
            if selIdx > 0 && selIdx <= itemCount {
                gIgnoreSelectEvent := true
                ListCtrl[guiIdx].Choose(selIdx)
                gIgnoreSelectEvent := false
            } else if selIdx > itemCount
                ColSelection[logicalIdx] := 0
        } else {
            HeaderCtrl[guiIdx].Text := ""
            ListCtrl[guiIdx].Delete()
            ListCtrl[guiIdx].Visible := false
            PaneCtrl[guiIdx].Visible := true
        }
    }

    UpdatePathBar()
}

PopulateList(guiColNum, logicalCol, folderPath) {
    global ColEntries, ShowHiddenFiles, ListCtrl, GlobalSortMode, SearchBoxCtrl, FocusedLogicalCol

    entries := []
    dirEntries := []
    fileEntries := []

    if !InStr(FileExist(folderPath), "D") {
        ColEntries[logicalCol] := entries
        ListCtrl[guiColNum].Delete()
        return 0
    }

    searchTerm := ""
    if (logicalCol == FocusedLogicalCol && IsObject(SearchBoxCtrl))
        searchTerm := SearchBoxCtrl.Value

    Loop Files folderPath "\*", "D" {
        try {
            if !ShowHiddenFiles {
                attrib := FileGetAttrib(A_LoopFileFullPath)
                if InStr(attrib, "H") || InStr(attrib, "S")
                    continue
            }
            if (searchTerm != "" && !InStr(A_LoopFileName, searchTerm))
                continue
                
            modTime := FileGetTime(A_LoopFileFullPath, "M")
            dirEntries.Push({name: A_LoopFileName, path: A_LoopFileFullPath, isDir: true, size: 0, time: modTime})
        } catch {
            continue
        }
    }

    Loop Files folderPath "\*", "F" {
        try {
            if !ShowHiddenFiles {
                attrib := FileGetAttrib(A_LoopFileFullPath)
                if InStr(attrib, "H") || InStr(attrib, "S")
                    continue
            }
            if (searchTerm != "" && !InStr(A_LoopFileName, searchTerm))
                continue
                
            fSize := FileGetSize(A_LoopFileFullPath)
            modTime := FileGetTime(A_LoopFileFullPath, "M")
            fileEntries.Push({name: A_LoopFileName, path: A_LoopFileFullPath, isDir: false, size: fSize, time: modTime})
        } catch {
            continue
        }
    }

    SortEntries(dirEntries, GlobalSortMode)
    SortEntries(fileEntries, GlobalSortMode)
    
    for e in dirEntries
        entries.Push(e)
    for e in fileEntries
        entries.Push(e)

    ColEntries[logicalCol] := entries

    lb := ListCtrl[guiColNum]
    lb.Delete()
    for entry in entries
        lb.Add([entry.isDir ? "📁 " entry.name : entry.name])

    return entries.Length
}

SortEntries(arr, sortMode) {
    if arr.Length < 2
        return arr
    
    global GlobalSortAscending
    
    n := arr.Length
    Loop n - 1 {
        i := A_Index
        Loop n - i {
            j := A_Index
            shouldSwap := false
            
            if sortMode = "Size" {
                val1 := arr[j].size
                val2 := arr[j+1].size
                if GlobalSortAscending {
                    if val1 > val2
                        shouldSwap := true
                } else {
                    if val1 < val2
                        shouldSwap := true
                }
            } else if sortMode = "Date" {
                val1 := arr[j].time
                val2 := arr[j+1].time
                if GlobalSortAscending {
                    if val1 > val2
                        shouldSwap := true
                } else {
                    if val1 < val2
                        shouldSwap := true
                }
            } else { ; Name
                cmp := StrCompare(arr[j].name, arr[j+1].name, "Logical")
                if GlobalSortAscending {
                    if cmp > 0
                        shouldSwap := true
                } else {
                    if cmp < 0
                        shouldSwap := true
                }
            }
            
            if shouldSwap {
                temp := arr[j]
                arr[j] := arr[j+1]
                arr[j+1] := temp
            }
        }
    }
}

OnToggleSortDir(*) {
    global GlobalSortAscending, SortDirBtnCtrl
    GlobalSortAscending := !GlobalSortAscending
    SortDirBtnCtrl.Text := GlobalSortAscending ? "▲" : "▼"
    RefreshColumns()
}

OnShowSortMenu(ctrl, *) {
    global SortMenu, SortBtnCtrl
    ctrl.GetPos(&x, &y, &w, &h)
    SortMenu.Show(x, y + h)
}

OnMenuSortModeChange(itemName, itemPos, myMenu) {
    global GlobalSortMode, SortBtnCtrl
    if InStr(itemName, "Size")
        GlobalSortMode := "Size"
    else if InStr(itemName, "Date")
        GlobalSortMode := "Date"
    else
        GlobalSortMode := "Name"
        
    SortBtnCtrl.Text := itemName " ▾"
    RefreshColumns()
}

; ------------------------------------------------------------------------------
; FAVORITES
; ------------------------------------------------------------------------------
LoadFavorites() {
    global FavListNames, FavListPaths, FavFile
    if !FileExist(FavFile)
        return
        
    try {
        content := FileRead(FavFile)
        Loop Parse content, "`n", "`r" {
            line := Trim(A_LoopField)
            if line = "" || SubStr(line, 1, 1) = ";"
                continue
                
            parts := StrSplit(line, "|")
            if parts.Length >= 2 {
                favName := Trim(parts[1])
                favPath := Trim(parts[2])
                if InStr(FileExist(favPath), "D") {
                    FavListNames.Push(favName)
                    FavListPaths.Push(favPath)
                }
            }
        }
    }
}

BuildFavMenu() {
    global FavListNames, FavListPaths, FavMenu
    FavMenu.Delete()
    for idx, name in FavListNames {
        ; Use BoundFunc to pass the index dynamically
        FavMenu.Add(name, OnMenuFavSelect.Bind(idx))
    }
}

OnShowFavMenu(ctrl, *) {
    global FavMenu
    BuildFavMenu()
    ctrl.GetPos(&x, &y, &w, &h)
    FavMenu.Show(x, y + h)
}

OnMenuFavSelect(idx, itemName, itemPos, myMenu) {
    global FavListPaths
    targetPath := FavListPaths[idx]
    if InStr(FileExist(targetPath), "D") {
        ResetColumns(targetPath)
        FocusLogicalColumn(1)
    } else {
        ShowStatus("Favorite path not found.")
    }
}

OnAddFavClick(*) {
    global FocusedLogicalCol, ColPath, FavListNames, FavListPaths, FavFile
    
    logicalCol := FocusedLogicalCol
    if logicalCol < 1 || ColPath[logicalCol] = ""
        logicalCol := 1
        
    entry := GetEntry(logicalCol, GetSelectedIndex(logicalCol))
    targetPath := IsObject(entry) && entry.isDir ? entry.path : ColPath[logicalCol]
    
    if !InStr(FileExist(targetPath), "D") {
        ShowStatus("Select a folder to favorite.")
        return
    }
    
    ; Check if already exists
    for p in FavListPaths {
        if p = targetPath {
            ShowStatus("Already in Favorites.")
            return
        }
    }
    
    SplitPath targetPath, &folderName
    if folderName = ""
        folderName := targetPath
        
    result := InputBox("Name for favorite:", "Add Favorite", "w300 h120", folderName)
    if result.Result != "OK" || result.Value = ""
        return
        
    newName := result.Value
    FavListNames.Push(newName)
    FavListPaths.Push(targetPath)
    
    try {
        FileAppend newName "|" targetPath "`n", FavFile
        ShowStatus("Added to Favorites.")
    } catch {
        ShowStatus("Failed to save to favorites.ini.")
    }
}

OnShowDelFavMenu(ctrl, *) {
    global FavListNames, FavListPaths
    if FavListNames.Length <= 3 {
        ShowStatus("No custom favorites to delete.")
        return
    }
    
    delMenu := Menu()
    Loop FavListNames.Length - 3 {
        idx := A_Index + 3
        delMenu.Add(FavListNames[idx], OnMenuFavDelete.Bind(idx))
    }
    ctrl.GetPos(&x, &y, &w, &h)
    delMenu.Show(x, y + h)
}

OnMenuFavDelete(idx, itemName, itemPos, myMenu) {
    global FavListNames, FavListPaths
    if MsgBox("Delete favorite '" itemName "'?", "Delete Favorite", "YesNo") != "Yes"
        return
        
    FavListNames.RemoveAt(idx)
    FavListPaths.RemoveAt(idx)
    SaveFavorites()
    ShowStatus("Removed from Favorites.")
}

SaveFavorites() {
    global FavListNames, FavListPaths, FavFile
    try {
        if FileExist(FavFile)
            FileDelete(FavFile)
        
        content := ""
        Loop FavListNames.Length - 3 {
            i := A_Index + 3
            content .= FavListNames[i] "|" FavListPaths[i] "`n"
        }
        if content != ""
            FileAppend(content, FavFile)
    } catch {
        ShowStatus("Failed to update favorites.ini.")
    }
}

; ------------------------------------------------------------------------------
; INTERACTION / NAVIGATION
; ------------------------------------------------------------------------------
OnSelectCol(ctrl, *) {
    global gIgnoreSelectEvent, ViewOffset, FocusedLogicalCol
    global ColSelection, LastGuiW, LastGuiH
    if gIgnoreSelectEvent
        return
    guiCol := GetGuiColFromCtrl(ctrl)
    if guiCol <= 0
        return
    logicalCol        := ViewOffset + guiCol
    FocusedLogicalCol := logicalCol
    
    val := ctrl.Value
    selIdx := IsNumber(val) ? val : (IsObject(val) && val.Length > 0 ? val[1] : 0)
    
    ColSelection[logicalCol] := selIdx
    
    if selIdx > 0 {
        entry := GetEntry(logicalCol, selIdx)
        if IsObject(entry) {
            if entry.isDir {
                OpenColumnFromSelection(logicalCol, entry.path)
            } else {
                PruneColumnsAfter(logicalCol)
                EnsureViewOffsetWithinBounds()
                ApplyLayout(LastGuiW, LastGuiH, true)
            }
        }
    } else {
        PruneColumnsAfter(logicalCol)
        EnsureViewOffsetWithinBounds()
        ApplyLayout(LastGuiW, LastGuiH, true)
    }
    UpdateInspector(logicalCol)
}

OnSelectColDbl(ctrl, *) {
    global gIgnoreSelectEvent, ViewOffset
    if gIgnoreSelectEvent
        return
    guiCol := GetGuiColFromCtrl(ctrl)
    if guiCol <= 0
        return
    val := ctrl.Value
    selIdx := IsNumber(val) ? val : (IsObject(val) && val.Length > 0 ? val[1] : 0)
    if selIdx <= 0
        return
    entry := GetEntry(ViewOffset + guiCol, selIdx)
    if IsObject(entry)
        Run entry.path
}

NavRight(*)  => NavigateRight()
NavLeft(*)   => NavigateLeft()
NavParent(*) => NavigateParent()

ScrollLeft(*) {
    global ViewOffset
    ViewOffset -= 1
    if ViewOffset < 0
        ViewOffset := 0
    UpdateView()
    RestoreFocusedControl()
}

ScrollRight(*) {
    global ViewOffset
    ViewOffset += 1
    EnsureViewOffsetWithinBounds()
    UpdateView()
    RestoreFocusedControl()
}

ToggleHidden(*) {
    global ShowHiddenFiles, FocusedLogicalCol
    ShowHiddenFiles := !ShowHiddenFiles
    UpdateView()
    UpdateInspector(FocusedLogicalCol)
    ShowStatus("Hidden/system files: " (ShowHiddenFiles ? "ON" : "OFF"))
}

TogglePreview(*) {
    global PreviewVisible, LastGuiW, LastGuiH, FocusedLogicalCol
    PreviewVisible := !PreviewVisible
    ApplyLayout(LastGuiW, LastGuiH, true)
    if PreviewVisible
        UpdateInspector(FocusedLogicalCol)
    ShowStatus("Preview pane: " (PreviewVisible ? "ON" : "OFF"))
}

RefreshColumns(*) {
    global FocusedLogicalCol
    UpdateView()
    UpdateInspector(FocusedLogicalCol)
}

ShowContextMenu(*) => CtxMenu.Show()

OnPathBarFocus(*) {
    SetPathBarEditingHotkeys(true)
}

OnPathBarLoseFocus(*) {
    SetPathBarEditingHotkeys(false)
}

SetPathBarEditingHotkeys(isEditing := true) {
    global MyGui
    state := isEditing ? "Off" : "On"
    HotIfWinActive("ahk_id " MyGui.Hwnd)
    Hotkey("^c",         ContextCopy,     state)
    Hotkey("^x",         ContextCut,      state)
    Hotkey("^v",         ContextPaste,    state)
    Hotkey("F2",         ContextRename,   state)
    Hotkey("Delete",     ContextDelete,   state)
    Hotkey("Right",      NavRight,        state)
    Hotkey("Left",       NavLeft,         state)
    Hotkey("Backspace",  NavParent,       state)
    Hotkey("!Up",        NavParent,       state)
    Hotkey("+WheelUp",   ScrollLeft,      state)
    Hotkey("+WheelDown", ScrollRight,     state)
    Hotkey("^p",         TogglePreview,   state)
    Hotkey("AppsKey",    ShowContextMenu, state)
    Hotkey("+F10",       ShowContextMenu, state)
    HotIf()
}

IsPathBarFocused() {
    global PathBarCtrl, SearchBoxCtrl
    return (IsObject(PathBarCtrl) && PathBarCtrl.Focused) || (IsObject(SearchBoxCtrl) && SearchBoxCtrl.Focused)
}

NavigateToTypedPath() {
    global PathBarCtrl
    typed := Trim(PathBarCtrl.Value)
    if typed = ""
        return

    if InStr(typed, " | Hidden:")
        typed := Trim(StrSplit(typed, " | Hidden:")[1])
    if SubStr(typed, 1, 1) = '"' && SubStr(typed, -1) = '"'
        typed := SubStr(typed, 2, StrLen(typed) - 2)

    if !FileExist(typed) {
        ShowStatus("Path not found.")
        UpdatePathBar()
        return
    }

    if InStr(FileExist(typed), "D") {
        ResetColumns(typed)
        FocusLogicalColumn(1)
        return
    }

    parent := GetParentPath(typed)
    if !InStr(FileExist(parent), "D") {
        ShowStatus("Invalid parent folder.")
        UpdatePathBar()
        return
    }
    ResetColumns(parent)
    FocusLogicalColumn(1)
    SelectPathInColumn(1, typed)
}

SelectPathInColumn(logicalCol, fullPath) {
    global ColEntries
    for idx, entry in ColEntries[logicalCol] {
        if entry.path = fullPath {
            SelectLogicalItem(logicalCol, idx)
            return true
        }
    }
    return false
}

StartResize(ctrl, *) {
    global ResizeActive, ResizeStartX, ResizeSplitIdx
    global ResizeLeftStartW, ResizeRightStartW, GuiColWidth, VisibleCols

    splitIdx := GetGuiSplitFromCtrl(ctrl)
    if splitIdx < 1 || splitIdx >= VisibleCols
        return
    if !GuiColWidth[splitIdx] || !GuiColWidth[splitIdx + 1]
        return

    CoordMode "Mouse", "Screen"
    MouseGetPos &mx
    ResizeActive      := true
    ResizeStartX      := mx
    ResizeSplitIdx    := splitIdx
    ResizeLeftStartW  := GuiColWidth[splitIdx]
    ResizeRightStartW := GuiColWidth[splitIdx + 1]
    SetTimer ResizeDragTick, 10
}

ResizeDragTick() {
    global ResizeActive, ResizeStartX, ResizeSplitIdx
    global ResizeLeftStartW, ResizeRightStartW, ColSlotWidth, MinColW, LastGuiW, LastGuiH

    if !ResizeActive {
        SetTimer ResizeDragTick, 0
        return
    }
    if !GetKeyState("LButton", "P") {
        ResizeActive := false
        SetTimer ResizeDragTick, 0
        return
    }
    CoordMode "Mouse", "Screen"
    MouseGetPos &mx
    delta  := mx - ResizeStartX
    leftW  := ResizeLeftStartW + delta
    rightW := ResizeRightStartW - delta

    if leftW < MinColW {
        rightW -= MinColW - leftW
        leftW  := MinColW
    }
    if rightW < MinColW {
        leftW  -= MinColW - rightW
        rightW := MinColW
    }
    if leftW < MinColW || rightW < MinColW
        return

    ColSlotWidth[ResizeSplitIdx]     := leftW
    ColSlotWidth[ResizeSplitIdx + 1] := rightW
    ApplyLayout(LastGuiW, LastGuiH, false)
}

OnScroll(ctrl, *) {
    global ViewOffset
    ViewOffset := ctrl.Value
    EnsureViewOffsetWithinBounds()
    UpdateView()
    RestoreFocusedControl()
}

NavigateRight() {
    global ColSelection, ColEntries
    logicalCol := GetFocusedLogicalColumn()
    if logicalCol <= 0
        return
    selIdx := GetSelectedIndex(logicalCol)
    if selIdx <= 0 {
        if ColEntries[logicalCol].Length > 0 {
            SelectLogicalItem(logicalCol, 1)
            selIdx := 1
        } else
            return
    }
    entry := GetEntry(logicalCol, selIdx)
    if !IsObject(entry)
        return
    if entry.isDir {
        OpenColumnFromSelection(logicalCol, entry.path)
        nextCol := logicalCol + 1
        FocusLogicalColumn(nextCol)
        if ColSelection[nextCol] <= 0 && ColEntries[nextCol].Length > 0
            SelectLogicalItem(nextCol, 1)
        UpdateInspector(nextCol)
    } else
        Run entry.path
}

NavigateLeft() {
    logicalCol := GetFocusedLogicalColumn()
    if logicalCol <= 1
        return
    FocusLogicalColumn(logicalCol - 1)
    UpdateInspector(logicalCol - 1)
}

NavigateParent(*) {
    global ColPath
    logicalCol := GetFocusedLogicalColumn()
    if logicalCol > 1 {
        FocusLogicalColumn(logicalCol - 1)
        UpdateInspector(logicalCol - 1)
        return
    }
    parent := GetParentPath(ColPath[1])
    if parent != "" && parent != ColPath[1] {
        ResetColumns(parent)
        FocusLogicalColumn(1)
    }
}

OpenColumnFromSelection(logicalCol, folderPath) {
    global ColPath, ColSelection, ColEntries, TotalActiveCols, LastGuiW, LastGuiH
    nextCol               := logicalCol + 1
    ColPath[nextCol]      := NormalizeFolderPath(folderPath)
    ColSelection[nextCol] := 0
    ColEntries[nextCol]   := []
    PruneColumnsAfter(nextCol)
    TotalActiveCols := nextCol
    EnsureVisibleLogical(nextCol)
    ApplyLayout(LastGuiW, LastGuiH, true)
}

FocusLogicalColumn(logicalCol) {
    global ViewOffset, VisibleCols, FocusedLogicalCol, ListCtrl, SearchBoxCtrl
    if logicalCol < 1
        logicalCol := 1
        
    if FocusedLogicalCol != logicalCol {
        ; Clear search if we moved columns
        SearchBoxCtrl.Value := ""
    }
    
    FocusedLogicalCol := logicalCol
    EnsureVisibleLogical(logicalCol)
    EnsureViewOffsetWithinBounds()
    UpdateView()
    guiCol := logicalCol - ViewOffset
    if guiCol >= 1 && guiCol <= VisibleCols
        ListCtrl[guiCol].Focus()
}

OnSearchChange(ctrl, *) {
    global FocusedLogicalCol
    UpdateView()
    UpdateInspector(FocusedLogicalCol)
}

RestoreFocusedControl() {
    global FocusedLogicalCol, ViewOffset, VisibleCols, ListCtrl
    guiCol := FocusedLogicalCol - ViewOffset
    if guiCol >= 1 && guiCol <= VisibleCols
        ListCtrl[guiCol].Focus()
}

SelectLogicalItem(logicalCol, selIdx) {
    global gIgnoreSelectEvent, ColSelection, ListCtrl, VisibleCols
    if selIdx <= 0
        return
    EnsureVisibleLogical(logicalCol)
    EnsureViewOffsetWithinBounds()
    UpdateView()
    guiCol := logicalCol - ViewOffset
    if guiCol < 1 || guiCol > VisibleCols
        return
    gIgnoreSelectEvent := true
    ListCtrl[guiCol].Choose(selIdx)
    gIgnoreSelectEvent := false
    ColSelection[logicalCol] := selIdx
    UpdateInspector(logicalCol)
}

GetFocusedLogicalColumn() {
    global FocusedLogicalCol, ViewOffset, ListCtrl, VisibleCols
    Loop VisibleCols {
        if ListCtrl[A_Index].Focused
            return ViewOffset + A_Index
    }
    return FocusedLogicalCol
}

GetSelectedIndex(logicalCol) {
    global ViewOffset, VisibleCols, ColSelection, ListCtrl
    guiCol := logicalCol - ViewOffset
    if guiCol >= 1 && guiCol <= VisibleCols {
        idx := ListCtrl[guiCol].Value
        idxNum := IsNumber(idx) ? idx : (IsObject(idx) && idx.Length > 0 ? idx[1] : 0)
        if idxNum > 0
            return idxNum
    }
    val := ColSelection[logicalCol]
    return IsNumber(val) ? val : 0
}

GetEntry(logicalCol, selIdx) {
    global ColEntries
    if !IsObject(ColEntries[logicalCol])
        return ""
    if selIdx < 1 || selIdx > ColEntries[logicalCol].Length
        return ""
    return ColEntries[logicalCol][selIdx]
}

PruneColumnsAfter(logicalCol) {
    global MaxCols, ColPath, ColSelection, ColEntries, TotalActiveCols
    idx := logicalCol + 1
    while idx <= MaxCols {
        ColPath[idx]      := ""
        ColSelection[idx] := 0
        ColEntries[idx]   := []
        idx++
    }
    TotalActiveCols := Max(logicalCol, 1)
}

EnsureVisibleLogical(logicalCol) {
    global ViewOffset, VisibleCols
    if logicalCol < ViewOffset + 1
        ViewOffset := logicalCol - 1
    else if logicalCol > ViewOffset + VisibleCols
        ViewOffset := logicalCol - VisibleCols
    if ViewOffset < 0
        ViewOffset := 0
}

EnsureViewOffsetWithinBounds() {
    global ViewOffset, TotalActiveCols, VisibleCols
    maxOffset := Max(TotalActiveCols - VisibleCols, 0)
    ViewOffset := Max(0, Min(ViewOffset, maxOffset))
}

; ------------------------------------------------------------------------------
; CONTEXT MENU / FILE OPS
; ------------------------------------------------------------------------------
OnGuiContextMenu(guiObj, ctrl := "", *) {
    global FocusedLogicalCol, ViewOffset, CtxMenu, PathBarCtrl
    if IsPathBarFocused()
        return
    if IsObject(ctrl) && ctrl.Hwnd = PathBarCtrl.Hwnd
        return
    if IsObject(ctrl) {
        guiCol := GetGuiColFromCtrl(ctrl)
        if guiCol > 0
            FocusedLogicalCol := ViewOffset + guiCol
    }
    CtxMenu.Show()
}

ContextOpen(*) {
    if IsPathBarFocused() {
        NavigateToTypedPath()
        return
    }
    paths := GetSelectionPaths()
    for path in paths {
        if path != ""
            Run path
    }
}

ContextCopy(*) {
    global FileClipItems, FileClipMode
    paths := GetSelectionPaths()
    if paths.Length = 0
        return
    FileClipItems := paths
    FileClipMode  := "copy"
    FilesToClipboard(paths)
    ShowStatus("Copied " paths.Length " items")
}

ContextCut(*) {
    global FileClipItems, FileClipMode
    paths := GetSelectionPaths()
    if paths.Length = 0
        return
    FileClipItems := paths
    FileClipMode  := "cut"
    FilesToClipboard(paths)
    ShowStatus("Cut " paths.Length " items")
}

ContextPaste(*) {
    global FileClipItems, FileClipMode, LastGuiW, LastGuiH, FocusedLogicalCol
    targetDir := GetPasteTargetDir()
    if targetDir = "" || !InStr(FileExist(targetDir), "D") {
        ShowStatus("No valid paste target.")
        return
    }
    if FileClipItems.Length = 0 || (FileClipMode != "copy" && FileClipMode != "cut") {
        ShowStatus("Clipboard is empty.")
        return
    }
    success := 0, failed := 0, skipped := 0
    targetNorm := NormalizeFolderPath(targetDir)
    for src in FileClipItems {
        if !FileExist(src) {
            failed++
            continue
        }
        srcIsDir  := InStr(FileExist(src), "D") ? true : false
        srcParent := NormalizeFolderPath(GetParentPath(src))
        SplitPath src, &srcName
        dest := JoinPath(targetDir, srcName)
        if FileClipMode = "cut" && srcParent = targetNorm {
            skipped++
            continue
        }
        if FileClipMode = "copy" || srcParent != targetNorm
            dest := GetUniqueDestination(dest, srcIsDir)
        try {
            if srcIsDir
                FileClipMode = "cut" ? DirMove(src, dest, "R") : DirCopy(src, dest, 0)
            else
                FileClipMode = "cut" ? FileMove(src, dest) : FileCopy(src, dest)
            success++
        } catch
            failed++
    }
    if FileClipMode = "cut" && failed = 0 {
        FileClipItems := []
        FileClipMode  := ""
    }
    ApplyLayout(LastGuiW, LastGuiH, true)
    UpdateInspector(FocusedLogicalCol)
    ShowStatus("Paste: " success " ok, " failed " failed, " skipped " skipped")
}

ContextCopyPath(*) {
    paths := GetSelectionPaths()
    if paths.Length > 0 {
        clipText := ""
        for p in paths
            clipText .= '\"' p '\"`r`n'
        A_Clipboard := RTrim(clipText, "`r`n")
        ShowStatus("Copied " paths.Length " paths")
    }
}

ContextRename(*) {
    global FocusedLogicalCol, ColEntries
    paths := GetSelectionPaths()
    if paths.Length != 1 {
        ShowStatus("Please select a single item to rename.")
        return
    }
    path := paths[1]
    
    SplitPath path, &oldName, &outDir, &outExt, &outNameNoExt
    isDir := InStr(FileExist(path), "D")
    
    ; Pre-fill inputbox with just the name, excluding the extension
    baseName := isDir ? oldName : outNameNoExt
    result := InputBox("Rename '" oldName "' to:", "Rename", "w300 h120", baseName)
    if result.Result != "OK" || result.Value = "" || result.Value = baseName
        return
        
    newName := result.Value
    if !isDir && outExt != ""
        newName .= "." outExt
        
    newPath := JoinPath(outDir, newName)
    if FileExist(newPath) {
        ShowStatus("A file or folder with that name already exists.")
        return
    }
    
    try {
        if isDir
            DirMove path, newPath, "R"
        else
            FileMove path, newPath
            
        ; Refresh the column fully to pick up the renamed file in correct sorted order
        UpdateView()
        
        ; Find the renamed item and select it
        logicalCol := FocusedLogicalCol
        entries := ColEntries[logicalCol]
        for idx, entry in entries {
            if entry.path = newPath {
                SelectLogicalItem(logicalCol, idx)
                break
            }
        }
        UpdateInspector(logicalCol)
        ShowStatus("Renamed to " newName)
    } catch {
        ShowStatus("Rename failed.")
    }
}

ContextDelete(*) {
    global FocusedLogicalCol
    paths := GetSelectionPaths()
    if paths.Length = 0
        return
    
    prompt := "Recycle " paths.Length " items?`n`n"
    if paths.Length <= 5 {
        for p in paths
            prompt .= p "`n"
    } else {
        Loop 5
            prompt .= paths[A_Index] "`n"
        prompt .= "... and " (paths.Length - 5) " more"
    }
    
    if MsgBox(prompt, "Delete", "YesNo") = "Yes" {
        successCount := 0
        for p in paths {
            try {
                FileRecycle p
                successCount++
            }
        }
        UpdateView()
        UpdateInspector(FocusedLogicalCol)
        ShowStatus("Deleted " successCount " of " paths.Length " items")
    }
}

ContextProperties(*) {
    paths := GetSelectionPaths()
    for p in paths {
        if p != ""
            Run 'properties "' p '"'
    }
}

OnDropFiles(guiObj, guiCtrl, fileArray, x, y) {
    global ViewOffset, ColPath, FocusedLogicalCol
    
    if !IsObject(guiCtrl)
        return
        
    guiCol := GetGuiColFromCtrl(guiCtrl)
    if guiCol <= 0
        return
        
    logicalCol := ViewOffset + guiCol
    targetDir := ColPath[logicalCol]
    
    if !InStr(FileExist(targetDir), "D")
        return
        
    targetNorm := NormalizeFolderPath(targetDir)
    SplitPath targetNorm, , , , , &targetDrive
    
    success := 0
    failed := 0
    
    for file in fileArray {
        if !FileExist(file)
            continue
            
        SplitPath file, &fileName, , , , &sourceDrive
        dest := JoinPath(targetDir, fileName)
        
        isDir := InStr(FileExist(file), "D")
        dest := GetUniqueDestination(dest, isDir)
        
        ; If same drive, default to Move. If diff drive, default to Copy
        try {
            if targetDrive = sourceDrive {
                if isDir
                    DirMove file, dest, "R"
                else
                    FileMove file, dest
            } else {
                if isDir
                    DirCopy file, dest, 0
                else
                    FileCopy file, dest
            }
            success++
        } catch {
            failed++
        }
    }
    
    UpdateView()
    UpdateInspector(FocusedLogicalCol)
    ShowStatus("Drop: " success " ok, " failed " failed")
}

ContextOpenInExplorer(*) {
    global ColPath
    paths := GetSelectionPaths()
    if paths.Length = 0 {
        logicalCol := GetFocusedLogicalColumn()
        path := ColPath[logicalCol]
        if path != ""
            Run('explorer.exe "' path '"')
    } else {
        for path in paths {
            if path != "" {
                InStr(FileExist(path), "D")
                    ? Run('explorer.exe "' path '"')
                    : Run('explorer.exe /select,"' path '"')
            } 
        }
    }
}

ContextNewFolder(*) {
    global ColPath
    logicalCol := GetFocusedLogicalColumn()
    targetDir  := ColPath[logicalCol]
    if !InStr(FileExist(targetDir), "D")
        targetDir := ColPath[1]
    if !InStr(FileExist(targetDir), "D")
        return
    result := InputBox("Enter folder name:", "New Folder", "w300 h120")
    if result.Result != "OK" || result.Value = ""
        return
    newPath := JoinPath(targetDir, result.Value)
    if FileExist(newPath) {
        ShowStatus("Already exists: " result.Value)
        return
    }
    try {
        DirCreate newPath
        UpdateView()
        ShowStatus("Created: " result.Value)
    } catch
        ShowStatus("Failed to create folder.")
}

GetSelectionPath() {
    logicalCol := GetFocusedLogicalColumn()
    entry      := GetEntry(logicalCol, GetSelectedIndex(logicalCol))
    return IsObject(entry) ? entry.path : ""
}

; ------------------------------------------------------------------------------
; PATH BAR / INSPECTOR
; ------------------------------------------------------------------------------
UpdatePathBar() {
    global FocusedLogicalCol, ColPath, PathBarCtrl
    logicalCol := FocusedLogicalCol
    if logicalCol < 1 || ColPath[logicalCol] = ""
        logicalCol := 1
    entry    := GetEntry(logicalCol, GetSelectedIndex(logicalCol))
    pathText := IsObject(entry) ? entry.path : ColPath[logicalCol]
    if !IsPathBarFocused()
        PathBarCtrl.Value := pathText
}

UpdateInspector(logicalCol := 0) {
    global FocusedLogicalCol, ColPath, InspectorCtrl
    if logicalCol <= 0
        logicalCol := GetFocusedLogicalColumn()
    if logicalCol <= 0
        logicalCol := FocusedLogicalCol
    FocusedLogicalCol := logicalCol

    selIndices := GetLogicalSelection(logicalCol)
    if selIndices.Length > 1 {
        totalSize := 0
        fileCount := 0
        folderCount := 0
        for idx in selIndices {
            e := GetEntry(logicalCol, idx)
            if IsObject(e) {
                if e.isDir
                    folderCount++
                else {
                    fileCount++
                    totalSize += e.size
                }
            } 
        }
        info := ""
        if folderCount > 0
            info .= folderCount " Folders"
        if fileCount > 0 {
            if info != ""
                info .= ", "
            info .= fileCount " Files | Total size: " FormatBytes(totalSize)
        }
        InspectorCtrl.Value := selIndices.Length " items selected`n" info
    } else if selIndices.Length = 1 && IsObject(entry := GetEntry(logicalCol, selIndices[1])) {
        modTime  := FileGetTime(entry.path, "M")
        modFmt   := FormatTime(modTime, "yyyy-MM-dd HH:mm")
        attr     := FileGetAttrib(entry.path)
        if entry.isDir
            info := "Folder"
        else {
            sizeBytes := FileGetSize(entry.path)
            info := "File | " FormatBytes(sizeBytes)
        }
        attrText := BuildAttrText(attr)
        if attrText != ""
            info .= " | " attrText
        InspectorCtrl.Value := entry.name "`n" info " | Modified: " modFmt
    } else {
        folder := ColPath[logicalCol] != "" ? ColPath[logicalCol] : ColPath[1]
        InspectorCtrl.Value := "Folder: " folder "`nUse Left/Right, Backspace, Enter, Shift+Wheel, Ctrl+H, and Ctrl+C/X/V."
    }
    UpdatePathBar()

    if PreviewVisible
        UpdatePreview(logicalCol)
}

UpdatePreview(logicalCol) {
    global PreviewImgCtrl, PreviewTextCtrl, PreviewInfoCtrl, ColPath

    selIndices := GetLogicalSelection(logicalCol)
    if selIndices.Length > 1 {
        totalSize := 0
        fileCount := 0
        folderCount := 0
        namesList := ""
        for idx in selIndices {
            e := GetEntry(logicalCol, idx)
            if IsObject(e) {
                if e.isDir
                    folderCount++
                else {
                    fileCount++
                    totalSize += e.size
                }
                if StrLen(namesList) < 300
                    namesList .= (e.isDir ? "📁 " : "📄 ") e.name "`n"
            } 
        }
        if StrLen(namesList) >= 300
            namesList .= "... and others"
            
        PreviewImgCtrl.Visible := false
        PreviewTextCtrl.Visible := true
        PreviewTextCtrl.Value := "Selected " selIndices.Length " items:`n`n" namesList
        
        infoText := ""
        if folderCount > 0
            infoText .= "Folders: " folderCount "`n"
        if fileCount > 0 {
            infoText .= "Files: " fileCount "`n"
            infoText .= "Total Size: " FormatBytes(totalSize)
        }
        PreviewInfoCtrl.Value := infoText
        return
    }
    
    if selIndices.Length = 0 {
        folder := ColPath[logicalCol] != "" ? ColPath[logicalCol] : ColPath[1]
        SplitPath folder, &leaf
        if leaf = ""
            leaf := folder
        PreviewImgCtrl.Visible := false
        PreviewTextCtrl.Visible := true
        PreviewTextCtrl.Value := "📁 " leaf "`n`nPath:`n" folder
        PreviewInfoCtrl.Value := ""
        return
    }

    entry := GetEntry(logicalCol, selIndices[1])
    if !IsObject(entry)
        return

    if entry.isDir {
        PreviewImgCtrl.Visible := false
        PreviewTextCtrl.Visible := true
        PreviewTextCtrl.Value := "📁 " entry.name "`n`nFolder Properties:`nPath: " entry.path
        PreviewInfoCtrl.Value := ""
        return
    }

    SplitPath entry.path, , , &ext
    ext := StrLower(ext)
    
    ; Setup file info variables
    infoText := "📄 " entry.name "`n"
    try {
        sizeBytes := FileGetSize(entry.path)
        modTime   := FileGetTime(entry.path, "M")
        createTime := FileGetTime(entry.path, "C")
        accessTime := FileGetTime(entry.path, "A")
        
        modFmt    := FormatTime(modTime, "yyyy-MM-dd HH:mm")
        createFmt := FormatTime(createTime, "yyyy-MM-dd HH:mm")
        accessFmt := FormatTime(accessTime, "yyyy-MM-dd HH:mm")
        
        infoText .= "Type: " (ext != "" ? StrUpper(ext) " File" : "File") "`n"
        infoText .= "Size: " FormatBytes(sizeBytes) "`n"
    } catch {
        infoText .= "Type: " (ext != "" ? StrUpper(ext) " File" : "File") "`n"
        infoText .= "(Properties could not be read)`n"
    }

    if ext = "jpg" || ext = "jpeg" || ext = "png" || ext = "bmp" || ext = "gif" {
        PreviewTextCtrl.Visible := false
        PreviewImgCtrl.Visible := true
        try {
            ; Get image dimensions using LoadPicture
            hBitmap := LoadPicture(entry.path, "GDI+", &imgType)
            if (hBitmap) {
                DllCall("GetObject", "Ptr", hBitmap, "Int", A_PtrSize = 8 ? 32 : 24, "Ptr", dib := Buffer(A_PtrSize = 8 ? 32 : 24))
                origW := NumGet(dib, 4, "UInt")
                origH := NumGet(dib, 8, "UInt")
                DllCall("DeleteObject", "Ptr", hBitmap)
                
                infoText .= "Dimensions: " origW " x " origH "`n"
                
                ; Calculate 90% of available width
                global PreviewWidth, UiPad, colInnerW, ColGap, ListY, LastGuiH, ScrollH, InspectorH
                
                ; Reconstruct available height for image preview
                scrollY    := LastGuiH - ScrollH
                inspectorY := Max(scrollY - InspectorH, ListY + 80)
                listH      := Max(inspectorY - ListY - 4, 80)
                infoH      := 100
                previewH   := listH - infoH
                
                targetW := Round(PreviewWidth * 0.9)
                targetH := previewH
                
                ; Calculate aspect ratio
                if (origW > 0 && origH > 0) {
                    scaleX := targetW / origW
                    scaleY := targetH / origH
                    scale := Min(scaleX, scaleY)
                    
                    finalW := Round(origW * scale)
                    finalH := Round(origH * scale)
                    
                    ; Center horizontally and vertically within the preview area
                    px := UiPad + colInnerW + ColGap
                    imgX := px + Round((PreviewWidth - finalW) / 2)
                    imgY := ListY + Round((previewH - finalH) / 2)
                    
                    PreviewImgCtrl.Move(imgX, imgY, finalW, finalH)
                }
            }
            PreviewImgCtrl.Value := entry.path
        } catch {
            PreviewImgCtrl.Value := ""
        }
    } else if ext = "txt" || ext = "ahk" || ext = "ini" || ext = "json" || ext = "md" || ext = "csv" || ext = "xml" || ext = "bat" || ext = "cmd" || ext = "ps1" {
        PreviewImgCtrl.Visible := false
        PreviewTextCtrl.Visible := true
        try {
            content := FileRead(entry.path)
            if StrLen(content) > 5000
                content := SubStr(content, 1, 5000) "`n... (truncated)"
            PreviewTextCtrl.Value := content
        } catch {
            PreviewTextCtrl.Value := "Could not read file."
        }
    } else {
        PreviewImgCtrl.Visible := false
        PreviewTextCtrl.Visible := true
        PreviewTextCtrl.Value := "(No content preview available)"
    }
    
    if IsSet(modFmt) {
        infoText .= "Created: " createFmt "`n"
        infoText .= "Modified: " modFmt "`n"
        infoText .= "Accessed: " accessFmt
    }
    
    PreviewInfoCtrl.Value := infoText
}

BuildAttrText(attr) {
    out := ""
    if InStr(attr, "R")
        out := "Read-only"
    if InStr(attr, "A")
        out := out = "" ? "Archive" : out ", Archive"
    if InStr(attr, "T")
        out := out = "" ? "Temporary" : out ", Temporary"
    if InStr(attr, "L")
        out := out = "" ? "Reparse Point" : out ", Reparse Point"
    return out
}

FormatBytes(bytes) {
    if bytes < 1024
        return bytes " B"
    if bytes < 1048576
        return Round(bytes / 1024, 1) " KB"
    if bytes < 1073741824
        return Round(bytes / 1048576, 1) " MB"
    return Round(bytes / 1073741824, 1) " GB"
}

ShowStatus(msg, timeoutMs := 1000) {
    ToolTip msg
    SetTimer () => ToolTip(), -timeoutMs
}

; ------------------------------------------------------------------------------
; LAYOUT / RESIZE
; ------------------------------------------------------------------------------
OnGuiSize(guiObj, minMax := 0, w := 0, h := 0, *) {
    if minMax = 2
        return
    if (w <= 0 || h <= 0)
        guiObj.GetClientPos(, , &w, &h)
    ApplyLayout(w, h, true)
}

OnGuiClose(*) {
    ExitApp()
}

UpdatePreviewAfterResize() {
    global FocusedLogicalCol
    UpdatePreview(FocusedLogicalCol)
}

ApplyLayout(guiW := 0, guiH := 0, refreshData := true) {
    global LastGuiW, LastGuiH, UiPad, PathBarY, PathBarH, ToolbarY, ToolbarH, HeaderY, HeaderH
    global ListY, InspectorH, ScrollH, VisibleCols, NumGuiCols, ColGap, MinColW, GuiColWidth
    global PathBarCtrl, InspectorCtrl, HScrollCtrl, colInnerW
    global FavBtnCtrl, AddFavBtnCtrl, SearchBoxCtrl, SortBtnCtrl, UpBtnCtrl, TogglePreviewBtnCtrl, SortDirBtnCtrl, DelFavBtnCtrl
    global PaneCtrl, HeaderCtrl, ListCtrl, SplitCtrl
    global PreviewVisible, PreviewWidth
    global PreviewPaneCtrl, PreviewHeaderCtrl, PreviewImgCtrl, PreviewTextCtrl, PreviewInfoCtrl

    if guiW > 0
        LastGuiW := guiW
    else
        guiW := LastGuiW
    if guiH > 0
        LastGuiH := guiH
    else
        guiH := LastGuiH

    innerW := Max(guiW - (UiPad * 2), 220)

    colInnerW := innerW
    if PreviewVisible {
        colInnerW := Max(innerW - PreviewWidth - ColGap, MinColW)
    }

    scrollY    := guiH - ScrollH
    inspectorY := Max(scrollY - InspectorH, ListY + 80)
    listH      := Max(inspectorY - ListY - 4, 80)
    splitterH  := Max(inspectorY - HeaderY - 2, 20)

    PathBarCtrl.Move(UiPad, PathBarY, innerW, PathBarH)
    
    ; Place toolbar elements appropriately. Keep them relatively fixed for now
    UpBtnCtrl.Move(UiPad, ToolbarY, 30, ToolbarH)
    FavBtnCtrl.Move(UiPad + 34, ToolbarY, 110, ToolbarH)
    AddFavBtnCtrl.Move(UiPad + 148, ToolbarY, 40, ToolbarH)
    DelFavBtnCtrl.Move(UiPad + 192, ToolbarY, 34, ToolbarH)
    SearchBoxCtrl.Move(UiPad + 230, ToolbarY, 150, ToolbarH)
    SortBtnCtrl.Move(UiPad + 386, ToolbarY, 110, ToolbarH)
    SortDirBtnCtrl.Move(UiPad + 498, ToolbarY, 30, ToolbarH)
    TogglePreviewBtnCtrl.Move(innerW + UiPad - 30, ToolbarY, 30, ToolbarH)

    InspectorCtrl.Move(UiPad, inspectorY, innerW, InspectorH)
    HScrollCtrl.Move(0, scrollY, guiW, ScrollH)

    maxFitCols := Max(1, Min(Floor((colInnerW + ColGap) / (MinColW + ColGap)), NumGuiCols))
    VisibleCols := GetDesiredVisibleCols(maxFitCols)
    widths := ComputeVisibleColumnWidths(colInnerW)
    x := UiPad

    if PreviewVisible {
        px := UiPad + colInnerW + ColGap
        PreviewPaneCtrl.Move(px, ListY, PreviewWidth, listH)
        PreviewHeaderCtrl.Move(px, HeaderY, PreviewWidth, HeaderH)
        
        infoH := 100
        previewH := listH - infoH
        
        ; Only move the text controls, leave ImgCtrl alone so it retains aspect ratio on resize if it's currently showing an image
        PreviewTextCtrl.Move(px, ListY, PreviewWidth, previewH)
        PreviewInfoCtrl.Move(px, ListY + previewH, PreviewWidth, infoH)
        
        ; But we must trigger UpdatePreview to recalculate image size bounds
        if refreshData {
            SetTimer UpdatePreviewAfterResize, -50
        }

        PreviewPaneCtrl.Visible := true
        PreviewHeaderCtrl.Visible := true
        PreviewInfoCtrl.Visible := true
    } else {
        PreviewPaneCtrl.Visible := false
        PreviewHeaderCtrl.Visible := false
        PreviewImgCtrl.Visible := false
        PreviewTextCtrl.Visible := false
        PreviewInfoCtrl.Visible := false
    }

    Loop VisibleCols {
        idx  := A_Index
        colW := widths[idx] + 0
        GuiColWidth[idx] := colW
        PaneCtrl[idx].Move(x, ListY, colW, listH)
        HeaderCtrl[idx].Move(x, HeaderY, colW, HeaderH)
        ListCtrl[idx].Move(x, ListY, colW, listH)
        if idx < VisibleCols {
            SplitCtrl[idx].Move(x + colW, HeaderY, ColGap, splitterH)
            SplitCtrl[idx].Visible := true
        }
        x += colW + ColGap
    }

    idx := VisibleCols
    while idx <= NumGuiCols - 1 {
        SplitCtrl[idx].Visible := false
        idx++
    }

    if refreshData {
        EnsureViewOffsetWithinBounds()
        UpdateView()
        RestoreFocusedControl()
    }
}

ComputeVisibleColumnWidths(innerW) {
    global VisibleCols, ColGap, MinColW, DefaultColW, ColSlotWidth
    availableW := Max(innerW - ((VisibleCols - 1) * ColGap), VisibleCols * 60)
    minLocal   := Max(Min(MinColW, Floor(availableW / VisibleCols)), 60)
    widths     := []
    sumW       := 0
    Loop VisibleCols {
        w := Max(ColSlotWidth[A_Index] > 0 ? ColSlotWidth[A_Index] : DefaultColW, minLocal)
        widths.Push(Round(w))
        sumW += widths[A_Index]
    }
    if sumW <= 0
        sumW := 1
    scale := availableW / sumW
    scaledSum := 0
    Loop VisibleCols {
        w := Max(Round(widths[A_Index] * scale), minLocal)
        widths[A_Index] := w
        scaledSum += w
    }
    diff := availableW - scaledSum
    if diff > 0 {
        widths[VisibleCols] += diff
    } else if diff < 0 {
        need := -diff
        idx  := VisibleCols
        while need > 0 && idx >= 1 {
            canReduce := widths[idx] - minLocal
            if canReduce > 0 {
                take := Min(canReduce, need)
                widths[idx] -= take
                need -= take
            }
            idx--
        }
    }
    Loop VisibleCols
        ColSlotWidth[A_Index] := widths[A_Index]
    return widths
}

GetDesiredVisibleCols(maxFitCols) {
    global TotalActiveCols, BaseVisibleCols, NumGuiCols
    return Max(1, Min(Max(BaseVisibleCols, TotalActiveCols), NumGuiCols, maxFitCols))
}

; ------------------------------------------------------------------------------
; THEME
; ------------------------------------------------------------------------------
InitTheme() {
    global BrushWinBg, BrushPanelBg, BrushListBg, BrushSplitBg
    global ThemeWinBgBgr, ThemePanelBgBgr, ThemeListBgBgr, ThemeSplitBgr
    global ListCtrl, NumGuiCols

    BrushWinBg   := DllCall("CreateSolidBrush", "UInt", ThemeWinBgBgr,   "Ptr")
    BrushPanelBg := DllCall("CreateSolidBrush", "UInt", ThemePanelBgBgr, "Ptr")
    BrushListBg  := DllCall("CreateSolidBrush", "UInt", ThemeListBgBgr,  "Ptr")
    BrushSplitBg := DllCall("CreateSolidBrush", "UInt", ThemeSplitBgr,   "Ptr")

    ; SetWindowTheme("DarkMode_Explorer") tells the OS to render the ListBox
    ; scrollbars using the dark variant of the native scrollbar theme.
    ; This is the correct way to dark-theme embedded scrollbars in AHK v2.
    Loop NumGuiCols
        DllCall("uxtheme\SetWindowTheme", "Ptr", ListCtrl[A_Index].Hwnd,
            "Str", "DarkMode_Explorer", "Ptr", 0)
            
    global FavBtnCtrl, SortBtnCtrl, UpBtnCtrl, AddFavBtnCtrl, TogglePreviewBtnCtrl, SortDirBtnCtrl, DelFavBtnCtrl
    DllCall("uxtheme\SetWindowTheme", "Ptr", FavBtnCtrl.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)
    DllCall("uxtheme\SetWindowTheme", "Ptr", SortBtnCtrl.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)
    DllCall("uxtheme\SetWindowTheme", "Ptr", SortDirBtnCtrl.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)
    DllCall("uxtheme\SetWindowTheme", "Ptr", UpBtnCtrl.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)
    DllCall("uxtheme\SetWindowTheme", "Ptr", AddFavBtnCtrl.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)
    DllCall("uxtheme\SetWindowTheme", "Ptr", DelFavBtnCtrl.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)
    DllCall("uxtheme\SetWindowTheme", "Ptr", TogglePreviewBtnCtrl.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)

    OnMessage(0x133, OnCtlColor)  ; WM_CTLCOLOREDIT
    OnMessage(0x134, OnCtlColor)  ; WM_CTLCOLORLISTBOX
    OnMessage(0x138, OnCtlColor)  ; WM_CTLCOLORSTATIC
}

ApplyDarkTitleBar(hwnd) {
    if !hwnd
        return
    darkVal := 1
    if DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 20, "Int*", &darkVal, "UInt", 4) != 0
        DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 19, "Int*", &darkVal, "UInt", 4)
}

OnCtlColor(wParam, lParam, msg, hwnd) {
    global CtrlRole, ThemeTextBgr, ThemeMutedBgr, ThemePanelBgBgr, ThemeListBgBgr
    global ThemeWinBgBgr, ThemeSplitBgr, BrushPanelBg, BrushListBg, BrushWinBg, BrushSplitBg
    role := CtrlRole.Get(lParam, "")
    if role = ""
        return
    if role = "path" || role = "inspector" || role = "pane" {
        DllCall("SetTextColor", "Ptr", wParam, "UInt", ThemeTextBgr)
        DllCall("SetBkColor",   "Ptr", wParam, "UInt", ThemePanelBgBgr)
        return BrushPanelBg
    }
    if role = "list" {
        DllCall("SetTextColor", "Ptr", wParam, "UInt", ThemeTextBgr)
        DllCall("SetBkColor",   "Ptr", wParam, "UInt", ThemeListBgBgr)
        return BrushListBg
    }
    if role = "header" {
        DllCall("SetTextColor", "Ptr", wParam, "UInt", ThemeMutedBgr)
        DllCall("SetBkColor",   "Ptr", wParam, "UInt", ThemeWinBgBgr)
        return BrushWinBg
    }
    if role = "split" {
        DllCall("SetBkColor", "Ptr", wParam, "UInt", ThemeSplitBgr)
        return BrushSplitBg
    }
}

; ------------------------------------------------------------------------------
; HELPERS
; ------------------------------------------------------------------------------
GetPasteTargetDir() {
    global FocusedLogicalCol, ColPath
    logicalCol := GetFocusedLogicalColumn()
    if logicalCol <= 0
        logicalCol := FocusedLogicalCol
    targetDir := ColPath[logicalCol]
    if !InStr(FileExist(targetDir), "D")
        targetDir := ColPath[1]
    return InStr(FileExist(targetDir), "D") ? NormalizeFolderPath(targetDir) : ""
}

GetUniqueDestination(destPath, isDir := false) {
    if !FileExist(destPath)
        return destPath
    SplitPath destPath, &outName, &outDir, &outExt, &outNameNoExt
    if isDir || outExt = "" {
        base := outName
        cand := JoinPath(outDir, base " - Copy")
        if !FileExist(cand)
            return cand
        Loop 999 {
            cand := JoinPath(outDir, base " - Copy (" (A_Index + 1) ")")
            if !FileExist(cand)
                return cand
        }
    } else {
        cand := JoinPath(outDir, outNameNoExt " - Copy." outExt)
        if !FileExist(cand)
            return cand
        Loop 999 {
            cand := JoinPath(outDir, outNameNoExt " - Copy (" (A_Index + 1) ")." outExt)
            if !FileExist(cand)
                return cand
        }
    }
    return destPath ".copy"
}

GetCurrentExplorerPath() {
    try {
        for window in ComObject("Shell.Application").Windows {
            try {
                if window.hwnd = WinExist("A")
                    return window.Document.Folder.Self.Path
            }
        }
    }
    return ""
}

GetGuiColFromCtrl(ctrl) {
    global ListCtrl, VisibleCols
    Loop VisibleCols {
        if ListCtrl[A_Index].Hwnd = ctrl.Hwnd
            return A_Index
    }
    return 0
}

GetGuiSplitFromCtrl(ctrl) {
    global SplitCtrl, NumGuiCols
    Loop NumGuiCols - 1 {
        if SplitCtrl[A_Index].Hwnd = ctrl.Hwnd
            return A_Index
    }
    return 0
}

JoinPath(parent, child) {
    last := SubStr(parent, -1)
    return (last = "\" || last = "/") ? parent child : parent "\" child
}

NormalizeFolderPath(path) {
    path := RegExReplace(path, "[\\/]+$")
    if RegExMatch(path, "^[A-Za-z]:$")
        path .= "\"
    return path
}

GetLeafName(path) {
    SplitPath path, &leaf
    return leaf != "" ? leaf : path
}

GetParentPath(path) {
    path := NormalizeFolderPath(path)
    SplitPath path, , &parent
    if parent = ""
        return path
    if RegExMatch(parent, "^[A-Za-z]:$")
        parent .= "\"
    return parent
}

GetSelectionPaths() {
    logicalCol := GetFocusedLogicalColumn()
    selIndices := GetLogicalSelection(logicalCol)
    paths := []
    for idx in selIndices {
        entry := GetEntry(logicalCol, idx)
        if IsObject(entry)
            paths.Push(entry.path)
    }
    return paths
}

GetLogicalSelection(logicalCol) {
    global ViewOffset, VisibleCols, ListCtrl, ColSelection
    guiCol := logicalCol - ViewOffset
    if guiCol >= 1 && guiCol <= VisibleCols {
        return GetListBoxSelection(ListCtrl[guiCol])
    }
    val := ColSelection[logicalCol]
    valNum := IsNumber(val) ? val : 0
    return valNum > 0 ? [valNum] : []
}

GetListBoxSelection(lbCtrl) {
    hwnd := lbCtrl.Hwnd
    count := SendMessage(0x0190, 0, 0, hwnd) ; LB_GETSELCOUNT
    if (count <= 0) {
        val := lbCtrl.Value
        valNum := IsNumber(val) ? val : (IsObject(val) && val.Length > 0 ? val[1] : 0)
        return valNum > 0 ? [valNum] : []
    }
    buf := Buffer(count * 4)
    SendMessage(0x0191, count, buf.Ptr, hwnd) ; LB_GETSELITEMS
    indices := []
    Loop count {
        idx := NumGet(buf, (A_Index - 1) * 4, "Int")
        indices.Push(idx + 1)
    }
    return indices
}

FilesToClipboard(paths) {
    if !IsObject(paths) || paths.Length = 0
        return
        
    resolvedPaths := []
    totalCharCount := 0
    for p in paths {
        resolved := p
        Loop Files, p
            resolved := A_LoopFileFullPath
        resolvedPaths.Push(resolved)
        totalCharCount += StrLen(resolved) + 1
    }
    totalCharCount += 1
    
    hMem := DllCall("kernel32\GlobalAlloc", "UInt", 0x42, "UInt", 20 + totalCharCount * 2, "UPtr")
    pMem := DllCall("kernel32\GlobalLock", "Ptr", hMem, "UPtr")
    
    NumPut("UInt", 20, pMem)
    NumPut("UInt", 1, pMem, 16)
    
    offset := 20
    for p in resolvedPaths {
        StrPut(p, pMem + offset, "UTF-16")
        offset += (StrLen(p) + 1) * 2
    }
    NumPut("UShort", 0, pMem + offset)
    
    DllCall("kernel32\GlobalUnlock", "UPtr", hMem)
    
    DllCall("user32\OpenClipboard", "Ptr", 0)
    DllCall("user32\EmptyClipboard")
    DllCall("user32\SetClipboardData", "UInt", 0xF, "Ptr", hMem) ; 0xF = CF_HDROP
    DllCall("user32\CloseClipboard")
}

ProcessDragDropCopy(srcPaths, destDir) {
    global LastGuiW, LastGuiH, FocusedLogicalCol
    success := 0, failed := 0, skipped := 0
    destNorm := NormalizeFolderPath(destDir)
    SplitPath destNorm, , , , , &destDrive
    
    for src in srcPaths {
        if !FileExist(src) {
            failed++
            continue
        }
        srcIsDir  := InStr(FileExist(src), "D") ? true : false
        srcParent := NormalizeFolderPath(GetParentPath(src))
        SplitPath src, &srcName, , , , &srcDrive
        dest := JoinPath(destDir, srcName)
        
        if srcParent = destNorm {
            skipped++
            continue
        }
        dest := GetUniqueDestination(dest, srcIsDir)
        try {
            if srcIsDir {
                DirCopy(src, dest, 0)
            } else {
                FileCopy(src, dest)
            }
            success++
        } catch {
            failed++
        }
    }
    ApplyLayout(LastGuiW, LastGuiH, true)
    UpdateInspector(FocusedLogicalCol)
    ShowStatus("Copied " success " items to " GetLeafName(destDir))
}

OnLButtonDrag(*) {
    global MyGui, ListCtrl, VisibleCols, ViewOffset, CtrlRole
    
    MouseGetPos &startX, &startY, &startWin, &startCtrl
    if (startWin != MyGui.Hwnd)
        return
        
    try {
        ctrlHwnd := ControlGetHwnd(startCtrl, startWin)
    } catch {
        return
    }
    
    role := CtrlRole.Get(ctrlHwnd, "")
    if (role != "list")
        return
        
    paths := GetSelectionPaths()
    if (paths.Length = 0)
        return
        
    dragged := false
    Loop {
        if !GetKeyState("LButton", "P")
            break
        MouseGetPos &curX, &curY
        if (Abs(curX - startX) > 8 || Abs(curY - startY) > 8) {
            dragged := true
            break
        }
        Sleep 10
    }
    
    if dragged {
        FilesToClipboard(paths)
        
        names := ""
        for p in paths {
            SplitPath p, &n
            names .= n ", "
        }
        names := SubStr(names, 1, -2)
        ToolTip "Dragging: " names
        
        KeyWait "LButton"
        ToolTip
        
        MouseGetPos &endX, &endY, &endWin, &endCtrl
        if (endWin = "")
            return
            
        if (endWin == MyGui.Hwnd) {
            try {
                endCtrlHwnd := ControlGetHwnd(endCtrl, endWin)
            } catch {
                return
            }
            guiCol := 0
            Loop VisibleCols {
                if ListCtrl[A_Index].Hwnd = endCtrlHwnd {
                    guiCol := A_Index
                    break
                }
            }
            if guiCol > 0 {
                logicalCol := ViewOffset + guiCol
                destDir := ColPath[logicalCol]
                if InStr(FileExist(destDir), "D") {
                    ProcessDragDropCopy(paths, destDir)
                }
            }
            return
        }
        
        try {
            className := WinGetClass("ahk_id " endWin)
            if (className = "CabinetWClass" || className = "ExploreWClass" || className = "Progman" || className = "WorkerW") {
                WinActivate("ahk_id " endWin)
                Sleep 100
                Send "^v"
            }
        }
    }
}
