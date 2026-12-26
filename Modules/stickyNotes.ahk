;=======================================================================
; QUICK NOTE
; Floating scratchpads share Simple Capture saving and QuickAdd routing.
; Note globals (NoteGuis, NoteEdits, NoteCount, ...) live in the host script.
;=======================================================================

UA_ZoomNote(Dir) {
    Global NoteFontSize, NoteEdits
    ActiveTitle := WinGetTitle("A")
    if RegExMatch(ActiveTitle, "QuickNote (\d+)", &ZoomMatch) {
        ZoomNoteID := Integer(ZoomMatch[1])
        CurrentSize := NoteFontSize.Has(ZoomNoteID) ? NoteFontSize[ZoomNoteID] : 10
        if (!CurrentSize)
            CurrentSize := 10
        CurrentSize += Dir

        if (CurrentSize < 6)
            CurrentSize := 6
        if (CurrentSize > 72)
            CurrentSize := 72

        NoteFontSize[ZoomNoteID] := CurrentSize
        if NoteEdits.Has(ZoomNoteID)
            NoteEdits[ZoomNoteID].SetFont("s" . CurrentSize . " c" Theme.Get("TextPrimary"), "Segoe UI")
    }
}

global UA_QN_Sessions := Map()
global UA_QN_Pending := Map()

; A save is identified by its destination and exact content. This prevents
; repeated Ctrl+S presses from appending the same capture twice, but allows
; edited notes or a changed destination to be saved again.
UA_QuickNote_SimpleSaveKey(capture, destination) {
    return Json.stringify([destination, capture.Get("note", ""),
        capture.Get("selected", ""), capture.Get("clipboard", ""),
        capture.Get("paths", [])])
}

; The floating note is also the simple capture editor. It remains an unsaved
; scratchpad until the user explicitly chooses a destination (Ctrl+S or QuickAdd).
UA_QuickNote_ActiveId() {
    global NoteGuis, NoteEdits
    activeHwnd := WinActive("A")
    for noteId, noteWindow in NoteGuis {
        if noteWindow.Hwnd = activeHwnd && NoteEdits.Has(noteId)
            return noteId
    }
    return 0
}

UA_QuickNote_BuildCapture(noteId) {
    global NoteEdits, UA_QN_Sessions
    if !NoteEdits.Has(noteId)
        throw Error("The QuickNote window is no longer available.")
    if !UA_QN_Sessions.Has(noteId)
        throw Error("QuickNote source context is no longer available.")
    noteSession := UA_QN_Sessions[noteId]
    preferences := noteSession["preferences"]
    includeText := preferences["simpleSelected"] = "1"
    includeFiles := preferences["simpleFiles"] = "1"
    return Map("when", noteSession["when"], "source", noteSession["source"],
        "note", NoteEdits[noteId].Value,
        "selected", includeText ? noteSession["selected"] : "",
        "clipboard", "",
        "paths", includeFiles ? noteSession["source"]["selection"].Clone() : [])
}

UA_QuickNote_HasContent(noteCapture) {
    return Trim(noteCapture["note"]) != ""
        || Trim(noteCapture["selected"]) != ""
        || noteCapture["paths"].Length > 0
}

UA_QuickNote_Notify(message, duration := 2700) {
    ToolTip(message)
    SetTimer(() => ToolTip(), -duration)
}

; Ctrl+S appends to Inbox.md. Close-on-save defaults on but is configurable.
; If left open, prevent repeated Ctrl+S from appending unchanged content.
UA_SaveActiveNote(*) {
    global NoteGuis, UA_QN_Pending, UA_QN_Sessions
    noteId := UA_QuickNote_ActiveId()
    if !noteId || UA_QN_Pending.Has(noteId)
        return
    try {
        noteCapture := UA_QuickNote_BuildCapture(noteId)
        if !UA_QuickNote_HasContent(noteCapture) {
            UA_QuickNote_Notify("QuickNote is empty.")
            return
        }
        settings := UA_QC_ReadSettings(false)
        destination := UA_QC_TargetDir(settings, "quick") "\Inbox.md"
        closeAfterSave := settings["simpleCloseAfterSave"] = "1"
        saveKey := UA_QuickNote_SimpleSaveKey(noteCapture, destination)
        saved := UA_QN_Sessions[noteId].Get("simpleSavedKeys", 0)
        if IsObject(saved) && saved.Has(saveKey) {
            if closeAfterSave && NoteGuis.Has(noteId) {
                NoteGuiClose(NoteGuis[noteId])
                UA_QuickNote_Notify("Already saved. Quick Note closed.")
            } else
                UA_QuickNote_Notify("Already saved. Edit the note for a new Inbox entry.")
            return
        }
        result := UA_QC_AppendToInbox(noteCapture)
        if !IsObject(saved)
            saved := Map()
        saved[saveKey] := true
        UA_QN_Sessions[noteId]["simpleSavedKeys"] := saved
        try UA_FB_ProviderChanged("inbox")
        if closeAfterSave && NoteGuis.Has(noteId)
            NoteGuiClose(NoteGuis[noteId])
        UA_QuickNote_Notify("Added " result["kind"] " to Inbox."
            (closeAfterSave ? "" : " Note remains open."))
    } catch as err {
        UA_Diag_Record("Quick Capture Inbox", "Save QuickNote", err)
        UA_QuickNote_Notify("QuickNote was kept open: " err.Message, 4500)
    }
}

; Ctrl+Shift+S opens the existing searchable QuickAdd picker. The user's note
; remains editable; only a verified QuickAdd change closes the original window.
UA_QuickNote_ChooseQuickAdd(*) {
    global NoteGuis, UA_QN_Pending
    noteId := UA_QuickNote_ActiveId()
    if !noteId || UA_QN_Pending.Has(noteId)
        return
    try {
        noteCapture := UA_QuickNote_BuildCapture(noteId)
        if !UA_QuickNote_HasContent(noteCapture) {
            UA_QuickNote_Notify("QuickNote is empty.")
            return
        }
        UA_QA_ShowPicker(UA_QuickNote_QuickAddChosen.Bind(noteId), NoteGuis[noteId].Hwnd)
    } catch as err {
        UA_Diag_Record("Quick Capture Inbox", "Choose QuickAdd workflow", err)
        UA_QuickNote_Notify("Could not open QuickAdd: " err.Message, 4500)
    }
}

UA_QuickNote_QuickAddChosen(noteId, choice) {
    global NoteGuis, UA_QN_Pending
    if !(choice is Map) || !NoteGuis.Has(noteId) || UA_QN_Pending.Has(noteId)
        return
    try {
        noteCapture := UA_QuickNote_BuildCapture(noteId)
        if !UA_QuickNote_HasContent(noteCapture) {
            UA_QuickNote_Notify("QuickNote is empty.")
            return
        }
        ; Store before dispatch. Failed, cancelled and ambiguous CLI results
        ; leave a recoverable local original and keep the editor open.
        backupPath := UA_QC_Store(noteCapture, 0, UA_QA_BackupFolder())
        UA_QN_Pending[noteId] := true
        UA_QA_RunCapture(choice, noteCapture, backupPath, false,
            UA_QuickNote_QuickAddDone.Bind(noteId, noteCapture["note"]))
    } catch as err {
        if UA_QN_Pending.Has(noteId)
            UA_QN_Pending.Delete(noteId)
        UA_Diag_Record("Quick Capture Inbox", "Run QuickAdd for QuickNote", err)
        UA_QuickNote_Notify("QuickNote was kept open: " err.Message, 4500)
    }
}

UA_QuickNote_QuickAddDone(noteId, originalText, verified) {
    global UA_QN_Pending, NoteGuis, NoteEdits
    if UA_QN_Pending.Has(noteId)
        UA_QN_Pending.Delete(noteId)
    if !verified || !NoteGuis.Has(noteId) || !NoteEdits.Has(noteId)
        return
    ; A user may edit while the CLI is working. Never close newer, unsaved
    ; content merely because an older snapshot reached Obsidian.
    if NoteEdits[noteId].Value != originalText {
        UA_QuickNote_Notify("QuickAdd saved the earlier version; newer edits remain open.", 4500)
        return
    }
    NoteGuiClose(NoteGuis[noteId])
}

UA_QuickNote_CopyClose(*) {
    global NoteGuis, NoteEdits
    active := WinActive("A")
    selectedId := 0
    for noteId, noteGui in NoteGuis {
        if noteGui.Hwnd = active && NoteEdits.Has(noteId) {
            selectedId := noteId
            break
        }
    }
    if !selectedId
        return
    text := NoteEdits[selectedId].Value
    try {
        ; Do not destroy the note unless the clipboard accepts its contents.
        A_Clipboard := text
        if StrReplace(A_Clipboard, "`r`n", "`n") != StrReplace(text, "`r`n", "`n")
            throw Error("Clipboard text could not be verified.")
        NoteGuiClose(NoteGuis[selectedId])
    } catch as err {
        ToolTip("QuickNote was kept open: " err.Message)
        SetTimer(() => ToolTip(), -2000)
    }
}

; Native file drops are handled without a clipboard dependency. Text files
; are imported as text; other files are retained as references (paths).
UA_QuickNote_DropFiles(NoteGui, Ctrl, Files, *) {
    if !Files.Length
        return
    text := "", unsupported := 0
    for index, path in Files {
        if index > 8 {
            unsupported++
            break
        }
        if InStr(FileExist(path), "D") {
            value := path
        } else {
            SplitPath(path, , , &ext)
            ext := StrLower(ext)
            value := path
            ; Limit work done during WM_DROPFILES. Offline/network paths stay
            ; references; never synchronously hydrate cloud/network content.
            if SubStr(path, 1, 2) != "\\" && InStr("|txt|md|log|csv|json|ini|ahk|ps1|xml|yaml|yml|", "|" ext "|") {
                try {
                    if FileGetSize(path) <= 32768
                        value := FileRead(path, "UTF-8")
                } catch {
                    ; Unreadable, offline or binary files remain path references.
                }
            }
        }
        if text != ""
            text .= "`r`n`r`n"
        text .= value
    }
    if text = ""
        return
    try UA_QuickNote_InsertDroppedText(NoteGui, text)
    catch as err {
        ToolTip("QuickNote could not accept the drop: " err.Message)
        SetTimer(() => ToolTip(), -2000)
    }
    if unsupported {
        ToolTip("Only the first eight dropped items were imported.")
        SetTimer(() => ToolTip(), -2000)
    }
}

UA_QuickNote_AcceptShelfText(Items) {
    global NoteGuis
    ; Fallback only when a Ctrl+drag wasn't accepted by OLE. The cursor
    ; must actually be over an existing QuickNote and mouse released.
    MouseGetPos(, , &windowHwnd)
    if !windowHwnd || GetKeyState("LButton", "P")
        return false
    for noteId, noteGui in NoteGuis {
        if noteGui.Hwnd != windowHwnd
            continue
        text := ""
        for item in Items {
            if item.type != "text"
                return false
            text .= (text = "" ? "" : "`r`n") item.value
        }
        if text = ""
            return false
        UA_QuickNote_InsertDroppedText(noteGui, text)
        return true
    }
    return false
}

UA_QuickNote_InsertDroppedText(NoteGui, Text) {
    global NoteEdits, NoteCount, UA_QN_DockedId
    noteId := Integer(RegExReplace(NoteGui.Title, "\D"))
    if !NoteEdits.Has(noteId)
        return
    if noteId = UA_QN_DockedId {
        oldText := NoteEdits[noteId].Value
        NoteEdits[noteId].Value := oldText (oldText = "" ? "" : Chr(13) Chr(10) Chr(13) Chr(10)) Text
        UA_QN_SaveDraft()
        return
    }
    if Trim(NoteEdits[noteId].Value) != "" {
        CreateNewNote("", "", "", true)
        noteId := NoteCount - 1
    }
    NoteEdits[noteId].Value := Text
}

HK37_ESC() {
    global
    If WinActive("ahk_class AutoHotkeyGUI") {
        Title := WinGetTitle("A")
        If (InStr(Title, "QuickNote") != 0) {
            if UA_QuickNote_ActiveId() = UA_QN_DockedId
                UA_QN_HideDock()
            else
                WinMinimize()
        }
    }
Return
}

; Floating Quick Note placement is machine-local, not synced capture content.
; A cascade is transient: only the first anchor or a real user move updates
; the remembered position. A docked scratchpad never changes it.
UA_QN_PositionPath() => EnvGet("LOCALAPPDATA") "\UnifiedAssist\QuickNotePosition.ini"

UA_QN_RememberPosition() {
    try return IniRead(UA_QC_ConfigPath(), "Simple", "rememberPosition", "1") = "1"
    catch
        return true
}

UA_QN_ReadPosition() {
    try {
        savedPosition := IniRead(UA_QN_PositionPath(), "Floating", "position", "")
        if RegExMatch(savedPosition, "^(-?\d{1,9}),(-?\d{1,9})$", &positionMatch)
            return [Integer(positionMatch[1]), Integer(positionMatch[2])]
    }
    return []
}

UA_QN_SavePosition(noteX, noteY) {
    try {
        positionPath := UA_QN_PositionPath()
        SplitPath(positionPath, , &positionDir)
        DirCreate(positionDir)
        IniWrite(noteX "," noteY, positionPath, "Floating", "position")
    } catch as positionErr
        UA_Diag_Record("Quick Capture Inbox", "Save Quick Note position", positionErr)
}

; Occupancy is based on top-left positions, not whole rectangles: normal
; cascaded notes intentionally overlap. Hidden ordinary notes also reserve
; their slots so restoring them does not stack them on top of new notes.
UA_QN_PositionOccupied(noteX, noteY, occupiedPositions, step := 30) {
    for existingPosition in occupiedPositions
        if Abs(existingPosition[1] - noteX) < step && Abs(existingPosition[2] - noteY) < step
            return true
    return false
}

UA_QN_ChoosePosition(workRect, noteWidth, noteHeight, anchorPosition, occupiedPositions, step := 30) {
    minX := workRect["left"], minY := workRect["top"]
    maxX := Max(minX, workRect["right"] - noteWidth)
    maxY := Max(minY, workRect["bottom"] - noteHeight)
    baseX := Max(minX, Min(maxX, Round(anchorPosition[1])))
    baseY := Max(minY, Min(maxY, Round(anchorPosition[2])))
    if !UA_QN_PositionOccupied(baseX, baseY, occupiedPositions, step)
        return [baseX, baseY]

    ; Preserve the normal down-right cascade. At a screen edge, try the
    ; opposite direction before scanning the remaining visible slots.
    for direction in [1, -1] {
        Loop occupiedPositions.Length + 1 {
            nextX := baseX + direction * A_Index * step
            nextY := baseY + direction * A_Index * step
            if nextX < minX || nextX > maxX || nextY < minY || nextY > maxY
                break
            if !UA_QN_PositionOccupied(nextX, nextY, occupiedPositions, step)
                return [nextX, nextY]
        }
    }
    ; A bounded grid with 2*step spacing ensures each occupied origin
    ; blocks at most one slot. At most N+1 valid slots need examination.
    examined := 0, gridY := minY
    while gridY <= maxY {
        gridX := minX
        while gridX <= maxX {
            if !UA_QN_PositionOccupied(gridX, gridY, occupiedPositions, step)
                return [gridX, gridY]
            examined++
            if examined > occupiedPositions.Length
                return [baseX, baseY]
            gridX += step * 2
        }
        gridY += step * 2
    }
    ; Very small or completely occupied work areas still get a valid point.
    return [baseX, baseY]
}

UA_QN_PlaceNewWindow(noteWindow, startHidden) {
    global NoteGuis, UA_QN_DockedId
    noteHwnd := noteWindow.Hwnd
    noteRect := UA_FL_WindowRect(noteHwnd)
    rememberPosition := UA_QN_RememberPosition()
    savedPosition := rememberPosition ? UA_QN_ReadPosition() : []
    if !IsObject(noteRect) {
        if !startHidden
            noteWindow.Show()
        return
    }
    noteWidth := noteRect["right"] - noteRect["left"]
    noteHeight := noteRect["bottom"] - noteRect["top"]
    if savedPosition.Length {
        ; Nearest available monitor also handles a disconnected display.
        workRect := UA_FL_MonitorRect(UA_FL_MonitorFromPoint(savedPosition[1], savedPosition[2]), true)
    } else {
        MonitorGetWorkArea(MonitorGetPrimary(), &workLeft, &workTop, &workRight, &workBottom)
        workRect := Map("left", workLeft, "top", workTop, "right", workRight, "bottom", workBottom)
    }
    if !IsObject(workRect)
        workRect := UA_FL_WorkAreaFor(noteHwnd)
    anchorPosition := savedPosition.Length ? savedPosition : [
        Round(workRect["left"] + (workRect["right"] - workRect["left"] - noteWidth) / 2),
        Round(workRect["top"] + (workRect["bottom"] - workRect["top"] - noteHeight) / 2)]
    occupiedPositions := []
    for existingId, existingNote in NoteGuis {
        if existingId = UA_QN_DockedId
            continue
        try {
            existingHwnd := existingNote.Hwnd
            if DllCall("user32\IsIconic", "Ptr", existingHwnd, "Int")
                || DllCall("user32\IsZoomed", "Ptr", existingHwnd, "Int")
                continue
            existingRect := UA_FL_WindowRect(existingHwnd)
            if IsObject(existingRect)
                occupiedPositions.Push([existingRect["left"], existingRect["top"]])
        }
    }
    nextPosition := UA_QN_ChoosePosition(workRect, noteWidth, noteHeight, anchorPosition, occupiedPositions)
    ; Use the native position (same coordinates as GetWindowRect/monitor
    ; work areas). Retain the original client size and z-order.
    try {
        if !DllCall("user32\SetWindowPos", "Ptr", noteHwnd, "Ptr", 0,
            "Int", nextPosition[1], "Int", nextPosition[2], "Int", 0, "Int", 0, "UInt", 0x15, "Int")
            throw OSError()
    } catch as positionErr
        UA_Diag_Record("Quick Capture Inbox", "Position Quick Note", positionErr)
    if !startHidden {
        noteWindow.Show()
        ; Show may restore the GUI's cached bounds. Reapply if necessary.
        actualRect := UA_FL_WindowRect(noteHwnd)
        if IsObject(actualRect) && (actualRect["left"] != nextPosition[1] || actualRect["top"] != nextPosition[2])
            try DllCall("user32\SetWindowPos", "Ptr", noteHwnd, "Ptr", 0,
                "Int", nextPosition[1], "Int", nextPosition[2], "Int", 0, "Int", 0, "UInt", 0x15, "Int")
        if rememberPosition && !savedPosition.Length {
            actualRect := UA_FL_WindowRect(noteHwnd)
            if IsObject(actualRect)
                UA_QN_SavePosition(actualRect["left"], actualRect["top"])
        }
    }
}

UA_QN_IsFloatingWindow(noteHwnd) {
    global NoteGuis, UA_QN_DockedId
    for existingId, existingNote in NoteGuis
        if existingId != UA_QN_DockedId && existingNote.Hwnd = noteHwnd
            return true
    return false
}

; The native move/resize loop marks user actions, unlike WM_MOVE which
; also fires for auto-cascade, dock placement and programmatic restoration.
UA_QN_PositionMoveState(noteHwnd, beginMove) {
    static moveOrigins := Map()
    if beginMove {
        if !UA_QN_RememberPosition() || !UA_QN_IsFloatingWindow(noteHwnd)
            return
        originRect := UA_FL_WindowRect(noteHwnd)
        if IsObject(originRect)
            moveOrigins[noteHwnd] := originRect
        return
    }
    if !moveOrigins.Has(noteHwnd)
        return
    originRect := moveOrigins[noteHwnd]
    moveOrigins.Delete(noteHwnd)
    if !UA_QN_RememberPosition() || !UA_QN_IsFloatingWindow(noteHwnd)
        || DllCall("user32\IsIconic", "Ptr", noteHwnd, "Int")
        || DllCall("user32\IsZoomed", "Ptr", noteHwnd, "Int")
        return
    finalRect := UA_FL_WindowRect(noteHwnd)
    if IsObject(finalRect) && (finalRect["left"] != originRect["left"] || finalRect["top"] != originRect["top"])
        UA_QN_SavePosition(finalRect["left"], finalRect["top"])
}

UA_QN_BeginPositionMove(wParam, lParam, msg, noteHwnd) {
    UA_QN_PositionMoveState(noteHwnd, true)
}

UA_QN_EndPositionMove(wParam, lParam, msg, noteHwnd) {
    UA_QN_PositionMoveState(noteHwnd, false)
}

CreateNewNote(A_ThisMenuItem:="", A_ThisMenuItemPos:="", MyMenu:="", SkipRestore := false, StartHidden := false, *) {
    global NoteCount, NoteFontSize, NoteGuis, NoteEdits
    global UA_QN_Sessions, UA_QN_Pending, UA_QN_DockedId
    ; Snapshot source/selection before restoring notes or opening the new GUI.
    noteCaptureSession := 0
    try noteCaptureSession := UA_QC_NewSession(false, false)
    catch as err
        UA_Diag_Record("Quick Capture Inbox", "Snapshot QuickNote context", err)

    if !SkipRestore {
        ; Restore all previously created notes first
        DetectHiddenWindows(true)
        Loop NoteCount - 1
        {
            noteId := A_Index
            if NoteGuis.Has(noteId) && noteId != UA_QN_DockedId {
                try {
                    NoteGuis[noteId].Show()
                    Try Tray.Delete("Restore Note " . noteId)
                } catch {
                    ; A note closed before the registry cleanup is stale; never restore it.
                    NoteGuis.Delete(noteId)
                    if NoteEdits.Has(noteId)
                        NoteEdits.Delete(noteId)
                    if NoteFontSize.Has(noteId)
                        NoteFontSize.Delete(noteId)
                    if UA_QN_Sessions.Has(noteId)
                        UA_QN_Sessions.Delete(noteId)
                    if UA_QN_Pending.Has(noteId)
                        UA_QN_Pending.Delete(noteId)
                    Try Tray.Delete("Restore Note " . noteId)
                }
            }
        }
        DetectHiddenWindows(false)

    }

    NoteId := NoteCount
    NoteGui := Gui("+AlwaysOnTop +Caption +Resize +SysMenu", "QuickNote " . NoteId)
    NoteGui.MarginX := 0, NoteGui.MarginY := 0

    ; Dark Theme v1 styling (Background, TextPrimary, Input edit surface).
    Theme.ApplyWindow(NoteGui)
    NoteFontSize[NoteId] := 10

    ; Keep the scrollbar hidden; WheelUp/WheelDown scroll this edit explicitly.
    NoteEdits[NoteId] := NoteGui.Add("Edit", "Multi WantTab -VScroll +0x40 -E0x200 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input") " w400 h200", "")

    ; Apply Dark Title Bar (DWMWA_USE_IMMERSIVE_DARK_MODE = 20)
    ; Windows 10 Build 1903+ / Windows 11
    ; Measure the real window, including caption and DPI-scaled borders,
    ; before selecting a visible screen position. Hidden dock creation must
    ; not update the floating-note anchor.
    NoteGui.Show("Hide w400 h200")
    UA_QN_PlaceNewWindow(NoteGui, StartHidden)
    WaitHwnd := NoteGui.Hwnd
    If (WaitHwnd) {
        ; Hides the icon from the title bar without removing min/max
        DllCall("user32\SendMessageW", "Ptr", WaitHwnd, "UInt", 0x80, "Ptr", 0, "Ptr", 0, "Ptr") ; WM_SETICON ICON_SMALL
        DllCall("user32\SendMessageW", "Ptr", WaitHwnd, "UInt", 0x80, "Ptr", 1, "Ptr", 0, "Ptr") ; WM_SETICON ICON_BIG

        Theme.ApplyWindow(NoteGui)
    }

    NoteGuis[NoteId] := NoteGui
    if !(noteCaptureSession is Map)
        noteCaptureSession := Map("when", FormatTime(, "yyyy-MM-dd HH:mm:ss"),
            "source", Map("exe", "", "title", "", "folder", "", "selection", []),
            "selected", "", "preferences", UA_QC_DefaultSettings())
    UA_QN_Sessions[NoteId] := noteCaptureSession
    GroupAdd("NotesGroup", "QuickNote " NoteId)

    ; Apply label for events
    NoteGui.OnEvent("Close", UA_QN_WindowClose)
    NoteEdits[NoteId].OnEvent("Change", UA_QN_DraftChanged)
    UA_QN_InitDock()
    NoteGui.OnEvent("Size", NoteGuiSize)
    NoteGui.OnEvent("DropFiles", UA_QuickNote_DropFiles)

    NoteCount++
    return NoteId
}
NoteGuiSize(thisGui:="", MinMax:="", A_GuiWidth:="", A_GuiHeight:="") {
    global NoteEdits, UA_QN_DockedId
    ; AutoHotkey v2: -1 = minimized, 0 = restored, 1 = maximized.
    ; Only a genuine minimize should hide the note; a title-bar double-click
    ; maximizes it and must keep both the window and its editor visible.
    If (MinMax = -1) {
        if Integer(RegExReplace(thisGui.Title, "\D")) = UA_QN_DockedId {
            UA_QN_HideDock()
            return
        }
        ; Minimize to Tray
        thisGui.Hide()
        NoteId := Integer(RegExReplace(thisGui.Title, "\D"))
        Tray.Add("Restore Note " . NoteId, RestoreNoteHandler)

        Return
    }

    ; Resize Edit control
    NoteId := Integer(RegExReplace(thisGui.Title, "\D"))
    if NoteEdits.Has(NoteId)
        NoteEdits[NoteId].Move(0, 0, A_GuiWidth, A_GuiHeight)
Return
}
NoteGuiClose(noteGui) {
    global NoteGuis, NoteEdits, NoteFontSize, UA_QN_Sessions, UA_QN_Pending, Tray, UA_QN_DockedId
    noteId := Integer(RegExReplace(noteGui.Title, "\D"))
    if noteId = UA_QN_DockedId {
        if !UA_QN_ClearDraft() {
            UA_QN_HideDock()
            return
        }
        UA_QN_ResetDock()
    }
    if (noteId != "") {
        Try Tray.Delete("Restore Note " . noteId)
        if NoteGuis.Has(noteId)
            NoteGuis.Delete(noteId)
        if NoteEdits.Has(noteId)
            NoteEdits.Delete(noteId)
        if NoteFontSize.Has(noteId)
            NoteFontSize.Delete(noteId)
        if UA_QN_Sessions.Has(noteId)
            UA_QN_Sessions.Delete(noteId)
        if UA_QN_Pending.Has(noteId)
            UA_QN_Pending.Delete(noteId)
    }
    Try noteGui.Destroy()
}

RestoreNoteHandler(A_ThisMenuItem:="", A_ThisMenuItemPos:="", MyMenu:="", *) {
    global NoteGuis, Tray
    ; A_ThisMenuItem contains "Restore Note X"
    RegExMatch(A_ThisMenuItem, "Restore Note (\d+)", &Match)
    NoteID := Integer(Match[1])
    if NoteGuis.Has(NoteID)
        NoteGuis[NoteID].Show()
    Try Tray.Delete(A_ThisMenuItem)

Return
}
UA_HideQuickNotes() {
    global NoteGuis
    UA_QN_HideDock()
    for , noteGui in NoteGuis
        noteGui.Hide()
}

UA_ShowQuickNotes() {
    global NoteGuis, Tray, UA_QN_DockedId
    for noteId, noteGui in NoteGuis {
        if noteId = UA_QN_DockedId
            continue
        noteGui.Show()
        Try Tray.Delete("Restore Note " . noteId)
    }
}


; Scratchpad is a presentation mode of the existing QuickNote GUI.
global UA_QN_DockedId := 0
global UA_QN_DockPinned := false
global UA_QN_DockOutside := 0
global UA_QN_DockBusy := 0
global UA_QN_DockPrevious := 0
global UA_QN_DockOpened := 0
global UA_QN_DockEntered := false
global UA_QN_ScratchSettings := 0
global UA_QN_DockMonitor := 0
global UA_QN_DockSide := "right"
global UA_QN_MenuOpen := false
global UA_QN_MenuRequest := 0
global UA_QN_FloatingBounds := Map()
global UA_QN_DraftLast := ""
global UA_QN_DraftDirty := false

UA_QN_InitDock() {
    static initialized := false
    if initialized
        return
    initialized := true
    ; Edit owns its native mouse menu. Intercept mouse release before it
    ; enters the control default procedure, and keep keyboard invocation.
    OnMessage(0x204, UA_QN_RightDown)
    OnMessage(0x205, UA_QN_ContextMenu)
    OnMessage(0x7B, UA_QN_ContextMenu)
    OnMessage(0xA5, UA_QN_ContextMenu)
    OnMessage(0x0231, UA_QN_BeginPositionMove) ; WM_ENTERSIZEMOVE
    OnMessage(0x0232, UA_QN_EndPositionMove) ; WM_EXITSIZEMOVE
    OnExit(UA_QN_Exit)
}

UA_QN_DraftPath() => EnvGet("LOCALAPPDATA") "\UnifiedAssist\Scratchpad.txt"

UA_QN_AppendText(firstText, secondText) {
    return firstText (firstText != "" && secondText != "" ? Chr(13) Chr(10) Chr(13) Chr(10) : "") secondText
}

; Preserve implicit source content from an appended note as visible text.
UA_QN_AppendCaptureText(noteId) {
    captureData := UA_QuickNote_BuildCapture(noteId)
    appendedText := UA_QN_ReadEdit(noteId)
    if captureData["selected"] != ""
        appendedText := UA_QN_AppendText(appendedText, captureData["selected"])
    for capturedPath in captureData["paths"]
        appendedText := UA_QN_AppendText(appendedText, capturedPath)
    return appendedText
}

UA_QN_ModeBusy(noteId) {
    global NoteGuis, UA_QN_Pending, UA_QA_PickerOwner, UA_SC_SourceHwnd
    if !NoteGuis.Has(noteId)
        return true
    noteHwnd := NoteGuis[noteId].Hwnd
    return UA_QN_Pending.Has(noteId) || UA_QA_PickerOwner = noteHwnd || UA_SC_SourceHwnd = noteHwnd
}

UA_QN_ReadEdit(noteId) {
    global NoteEdits
    editHwnd := NoteEdits[noteId].Hwnd
    charCount := DllCall("user32\GetWindowTextLengthW", "Ptr", editHwnd, "Int")
    editBuffer := Buffer((charCount + 1) * 2, 0)
    DllCall("user32\GetWindowTextW", "Ptr", editHwnd, "Ptr", editBuffer, "Int", charCount + 1)
    return StrGet(editBuffer, "UTF-16")
}

UA_QN_WriteDraft(draftText) {
    draftPath := UA_QN_DraftPath()
    draftTemp := draftPath "." DllCall("GetCurrentProcessId", "UInt") ".tmp"
    try {
        SplitPath(draftPath, , &draftDir)
        DirCreate(draftDir)
        draftFile := FileOpen(draftTemp, "w", "UTF-8-RAW")
        try draftFile.Write(draftText)
        finally draftFile.Close()
        ; Replace the prior file only after the new draft has been closed.
        if !DllCall("kernel32\MoveFileExW", "Str", draftTemp, "Str", draftPath, "UInt", 0x9, "Int")
            throw OSError()
        return true
    } catch as draftErr {
        try FileDelete(draftTemp)
        UA_Diag_Record("Quick Capture Inbox", "Save scratchpad draft", draftErr)
        UA_QuickNote_Notify("Scratchpad draft could not be saved. Text remains open.", 4500)
        return false
    }
}

UA_QN_SaveDraft(*) {
    global UA_QN_DockedId, NoteEdits, UA_QN_DraftLast, UA_QN_DraftDirty
    if !UA_QN_DockedId || !NoteEdits.Has(UA_QN_DockedId)
        return true
    draftText := UA_QN_ReadEdit(UA_QN_DockedId)
    if draftText == UA_QN_DraftLast && !UA_QN_DraftDirty
        return true
    if !UA_QN_WriteDraft(draftText)
        return false
    UA_QN_DraftLast := draftText
    UA_QN_DraftDirty := false
    return true
}

UA_QN_DraftChanged(editCtrl, *) {
    global UA_QN_DockedId, NoteEdits, UA_QN_DraftDirty
    if UA_QN_DockedId && NoteEdits.Has(UA_QN_DockedId)
        && editCtrl.Hwnd = NoteEdits[UA_QN_DockedId].Hwnd {
        UA_QN_DraftDirty := true
        SetTimer(UA_QN_SaveDraft, -250)
    }
}

UA_QN_ClearDraft() {
    try {
        if FileExist(UA_QN_DraftPath())
            FileDelete(UA_QN_DraftPath())
        return true
    } catch as draftErr {
        UA_Diag_Record("Quick Capture Inbox", "Clear scratchpad draft", draftErr)
        UA_QuickNote_Notify("Could not clear the scratchpad draft.", 4500)
        return false
    }
}

UA_QN_ResetDock() {
    global UA_QN_DockedId, UA_QN_DockPinned, UA_QN_DockOutside, UA_QN_DraftLast, UA_QN_DraftDirty, UA_QN_FloatingBounds, UA_QN_DockMonitor
    UA_QN_DockMonitor := 0
    if UA_QN_FloatingBounds.Has(UA_QN_DockedId)
        UA_QN_FloatingBounds.Delete(UA_QN_DockedId)
    UA_QN_DockedId := 0, UA_QN_DockPinned := false, UA_QN_DockOutside := 0
    UA_QN_DraftLast := "", UA_QN_DraftDirty := false
    SetTimer(UA_QN_DockPoll, 0)
    SetTimer(UA_QN_SaveDraft, 0)
}

UA_QN_Exit(*) {
    UA_QN_SaveDraft()
}

UA_QN_WindowClose(noteWindow, *) {
    global UA_QN_DockedId
    noteId := Integer(RegExReplace(noteWindow.Title, "\D"))
    if UA_QN_ModeBusy(noteId) {
        UA_QuickNote_Notify("Finish the open note action before closing.")
        return true
    }
    if noteId = UA_QN_DockedId
        UA_QN_HideDock()
    else
        NoteGuiClose(noteWindow)
    return true
}

UA_QN_CreateDock() {
    global UA_QN_DockedId, NoteGuis, NoteEdits, UA_QN_Sessions, UA_QN_DraftLast
    if UA_QN_DockedId && NoteGuis.Has(UA_QN_DockedId)
        return UA_QN_DockedId
    draftText := ""
    try {
        if FileExist(UA_QN_DraftPath())
            draftText := FileRead(UA_QN_DraftPath(), "UTF-8")
    } catch as draftErr {
        UA_Diag_Record("Quick Capture Inbox", "Read scratchpad draft", draftErr)
        UA_QuickNote_Notify("Could not read the existing scratchpad. No draft was replaced.", 4500)
        return 0
    }
    newId := CreateNewNote("", "", "", true, true)
    NoteEdits[newId].Value := draftText
    ; A scratchpad is explicit typed content, not an implicit source selection.
    UA_QN_Sessions[newId]["selected"] := ""
    UA_QN_Sessions[newId]["source"]["selection"] := []
    if !UA_QN_SetDock(newId) {
        NoteGuis[newId].Show()
        return 0
    }
    return newId
}

UA_QN_SetDock(noteId, persist := true) {
    global NoteGuis, UA_QN_DockedId, UA_QN_FloatingBounds, UA_QN_DockPinned, UA_QN_DraftLast, UA_QN_DraftDirty, UA_QN_ScratchSettings, UA_QN_DockMonitor
    if !NoteGuis.Has(noteId)
        return false
    noteWindow := NoteGuis[noteId]
    floatRect := UA_FL_WindowRect(noteWindow.Hwnd)
    if !IsObject(floatRect)
        throw Error("Could not read the Quick Note window position.")
    draftText := UA_QN_ReadEdit(noteId)
    if persist && !UA_QN_WriteDraft(draftText)
        return false
    UA_QN_FloatingBounds[noteId] := [floatRect["left"], floatRect["top"],
        floatRect["right"] - floatRect["left"], floatRect["bottom"] - floatRect["top"]]
    UA_QN_ScratchSettings := UA_QC_ReadScratchSettings()
    UA_QN_DockedId := noteId, UA_QN_DockPinned := UA_QN_ScratchSettings["scratchPinned"] = "1"
    UA_QN_DockMonitor := 0
    UA_QN_DraftLast := draftText, UA_QN_DraftDirty := false
    return true
}

UA_QN_ShowScratchpad(*) {
    global UA_QN_DockedId, NoteGuis, NoteEdits, UA_QN_DockOutside, UA_QN_DockPrevious, UA_QN_DockOpened, UA_QN_DockPinned, UA_QN_DockEntered
    global UA_QN_ScratchSettings, UA_QN_DockMonitor, UA_QN_DockSide
    if !UA_ModuleEnabled("Quick Capture Inbox")
        return false
    priorHwnd := WinExist("A")
    noteId := UA_QN_CreateDock()
    if !noteId
        return false
    noteWindow := NoteGuis[noteId]
    if priorHwnd && priorHwnd != noteWindow.Hwnd
        UA_QN_DockPrevious := priorHwnd
    if UA_QN_DockPinned && UA_QN_DockMonitor && DllCall("user32\IsWindowVisible", "Ptr", noteWindow.Hwnd, "Int") {
        noteWindow.Show()
        NoteEdits[noteId].Focus()
        return true
    }
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mouseX, &mouseY)
    monitorHandle := UA_FL_MonitorFromPoint(mouseX, mouseY)
    UA_QN_ScratchSettings := UA_QC_ReadScratchSettings()
    monitorRect := UA_FL_MonitorRect(monitorHandle, false)
    UA_QN_DockMonitor := monitorHandle
    UA_QN_DockSide := IsObject(monitorRect) && mouseX < monitorRect["left"] + 12 ? "left" : "right"
    ; Show before applying final physical bounds: Gui.Show can restore its cached size.
    if DllCall("user32\IsIconic", "Ptr", noteWindow.Hwnd, "Int")
        noteWindow.Show("Restore")
    noteWindow.Show()
    UA_QN_PositionDock(noteWindow.Hwnd)
    WinActivate("ahk_id " noteWindow.Hwnd)
    NoteEdits[noteId].Focus()
    UA_QN_DockOutside := 0
    UA_QN_DockOpened := A_TickCount
    UA_QN_DockEntered := false
    SetTimer(UA_QN_DockPoll, 100)
    return true
}

UA_QN_DockBounds(workRect, scratchSettings, autoSide := "right") {
    configuredSide := scratchSettings["scratchEdge"]
    dockSide := configuredSide = "auto" ? autoSide : configuredSide
    dockWidth := Min(Integer(scratchSettings["scratchWidth"]), workRect["right"] - workRect["left"])
    dockX := dockSide = "left" ? workRect["left"] : workRect["right"] - dockWidth
    return [dockX, workRect["top"], dockWidth, workRect["bottom"] - workRect["top"]]
}

UA_QN_PositionDock(noteHwnd) {
    global UA_QN_ScratchSettings, UA_QN_DockMonitor, UA_QN_DockSide
    workRect := UA_FL_MonitorRect(UA_QN_DockMonitor, true)
    if !IsObject(workRect) {
        UA_QN_DockMonitor := UA_FL_MonitorFromWindow(noteHwnd)
        workRect := UA_FL_WorkAreaFor(noteHwnd)
    }
    dockBounds := UA_QN_DockBounds(workRect, UA_QN_ScratchSettings, UA_QN_DockSide)
    if !DllCall("user32\SetWindowPos", "Ptr", noteHwnd, "Ptr", 0,
        "Int", dockBounds[1], "Int", dockBounds[2], "Int", dockBounds[3], "Int", dockBounds[4], "UInt", 0x14, "Int")
        throw OSError()
}

UA_QN_ApplyScratchSettings(nextSettings) {
    global UA_QN_ScratchSettings, UA_QN_DockedId, NoteGuis, UA_QN_DockPinned, UA_QN_DockOutside
    UA_QC_ValidateScratchSettings(nextSettings)
    if !IsObject(UA_QN_ScratchSettings)
        || UA_QN_ScratchSettings["scratchPinned"] != nextSettings["scratchPinned"]
        UA_QN_DockPinned := nextSettings["scratchPinned"] = "1"
    UA_QN_ScratchSettings := nextSettings.Clone()
    UA_QN_DockOutside := 0
    if !UA_QN_DockedId || !NoteGuis.Has(UA_QN_DockedId)
        return
    dockHwnd := NoteGuis[UA_QN_DockedId].Hwnd
    if DllCall("user32\IsWindowVisible", "Ptr", dockHwnd, "Int")
        UA_QN_PositionDock(dockHwnd)
}

UA_QN_HideDock(*) {
    global UA_QN_DockedId, NoteGuis, UA_QN_DockOutside, UA_QN_DockPrevious
    if !UA_QN_DockedId || !NoteGuis.Has(UA_QN_DockedId)
        return
    if !UA_QN_SaveDraft()
        return
    noteWindow := NoteGuis[UA_QN_DockedId]
    wasActive := WinActive("ahk_id " noteWindow.Hwnd)
    noteWindow.Hide()
    SetTimer(UA_QN_DockPoll, 0)
    UA_QN_DockOutside := 0
    if wasActive && UA_QN_DockPrevious && WinExist("ahk_id " UA_QN_DockPrevious)
        try WinActivate("ahk_id " UA_QN_DockPrevious)
}

UA_QN_DockPoll(*) {
    global UA_QN_DockedId, NoteGuis, UA_QN_DockPinned, UA_QN_DockOutside, UA_QN_DockBusy, UA_QN_Pending, UA_QN_DockOpened, UA_QN_DockEntered
    global UA_QA_PickerOwner, UA_SC_SourceHwnd, UA_QN_ScratchSettings
    if !UA_QN_DockedId || !NoteGuis.Has(UA_QN_DockedId) {
        SetTimer(UA_QN_DockPoll, 0)
        return
    }
    noteWindow := NoteGuis[UA_QN_DockedId]
    if !IsObject(UA_QN_ScratchSettings)
        UA_QN_ScratchSettings := UA_QC_ReadScratchSettings()
    if UA_QN_ScratchSettings["scratchAutoHide"] != "1"
        || A_TickCount - UA_QN_DockOpened < 1800 || UA_QN_DockPinned || UA_QN_DockBusy || UA_QN_Pending.Has(UA_QN_DockedId)
        || UA_QA_PickerOwner = noteWindow.Hwnd || UA_SC_SourceHwnd = noteWindow.Hwnd {
        UA_QN_DockOutside := 0
        return
    }
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mouseX, &mouseY)
    panelRect := UA_FL_WindowRect(noteWindow.Hwnd)
    if !IsObject(panelRect)
        return
    if (mouseX >= panelRect["left"] && mouseX < panelRect["right"]
        && mouseY >= panelRect["top"] && mouseY < panelRect["bottom"]) {
        UA_QN_DockEntered := true
        UA_QN_DockOutside := 0
        return
    }
    ; Explicit launches and conversions may leave the pointer on the old
    ; window. Do not hide until the user enters/leaves the panel or changes focus.
    if (!UA_QN_DockEntered && WinActive("ahk_id " noteWindow.Hwnd))
        || GetKeyState("LButton", "P") || GetKeyState("RButton", "P")
        || (WinActive("ahk_id " noteWindow.Hwnd) && A_TimeIdleKeyboard < 1200) {
        UA_QN_DockOutside := 0
        return
    }
    if !UA_QN_DockOutside
        UA_QN_DockOutside := A_TickCount
    else if A_TickCount - UA_QN_DockOutside >= Integer(UA_QN_ScratchSettings["scratchHideDelay"])
        UA_QN_HideDock()
}

UA_QN_Pin(noteId, *) {
    global UA_QN_DockedId, UA_QN_DockPinned, UA_QN_DockOutside
    if noteId = UA_QN_DockedId {
        UA_QN_DockPinned := !UA_QN_DockPinned
        UA_QN_DockOutside := 0
    }
}

UA_QN_RestoreFloating(noteId) {
    global NoteGuis, UA_QN_FloatingBounds
    if !NoteGuis.Has(noteId)
        return
    noteWindow := NoteGuis[noteId]
    noteWindow.Show("Restore")
    floatRect := UA_QN_FloatingBounds.Get(noteId, [])
    if floatRect.Length = 4 {
        WinMove(floatRect[1], floatRect[2], floatRect[3], floatRect[4], "ahk_id " noteWindow.Hwnd)
        UA_QN_FloatingBounds.Delete(noteId)
    }
}

UA_QN_Undock(noteId, *) {
    global UA_QN_DockedId, UA_QN_Pending
    if noteId != UA_QN_DockedId || UA_QN_ModeBusy(noteId)
        return
    if !UA_QN_SaveDraft() || !UA_QN_ClearDraft()
        return
    UA_QN_RestoreFloating(noteId)
    UA_QN_ResetDock()
}

UA_QN_DockNote(noteId, *) {
    global UA_QN_DockedId, NoteGuis, NoteEdits, UA_QN_Pending, UA_QN_DockBusy, UA_QN_DraftLast
    if UA_QN_ModeBusy(noteId) {
        UA_QuickNote_Notify("Cannot dock this note while another note action is open.", 4500)
        return false
    }
    if noteId = UA_QN_DockedId
        return UA_QN_ShowScratchpad()
    UA_QN_DockBusy++
    try {
        if !UA_QN_DockedId && FileExist(UA_QN_DraftPath()) && !UA_QN_CreateDock()
            return
        if UA_QN_DockedId {
            oldId := UA_QN_DockedId
            if UA_QN_ModeBusy(oldId) {
                UA_QuickNote_Notify("Wait for the current Scratchpad save to finish.")
                return
            }
            ; Resolve conflicts using the same synchronous native menu dispatcher.
            choices := [["Append to Scratchpad", UA_QN_ResolveDock.Bind(noteId, oldId, "append"), true],
                ["Swap with Scratchpad", UA_QN_ResolveDock.Bind(noteId, oldId, "swap"), true],
                ["Cancel", 0, true]]
            return UA_QN_ShowMenu(NoteGuis[noteId].Hwnd, choices)
        }
        if !UA_QN_SetDock(noteId)
            return false
        if !UA_QN_ShowScratchpad()
            throw Error("The note was docked but its window could not be revealed.")
        UA_QuickNote_Notify("Scratchpad docked.")
        return true
    } finally UA_QN_DockBusy--
}

UA_QN_ResolveDock(noteId, oldId, operation, *) {
    global UA_QN_DockedId, NoteGuis, NoteEdits, UA_QN_DraftLast, UA_QN_DraftDirty, UA_QN_Pending
    if UA_QN_DockedId != oldId || !NoteGuis.Has(noteId) || !NoteGuis.Has(oldId)
        || UA_QN_ModeBusy(oldId) || UA_QN_ModeBusy(noteId)
        return
    if operation = "append" {
        combinedText := UA_QN_AppendText(UA_QN_ReadEdit(oldId), UA_QN_AppendCaptureText(noteId))
        if !UA_QN_WriteDraft(combinedText)
            return
        NoteEdits[oldId].Value := combinedText
        UA_QN_DraftLast := UA_QN_ReadEdit(oldId), UA_QN_DraftDirty := false
        NoteGuiClose(NoteGuis[noteId])
    } else if operation = "swap" {
        ; Commit the replacement draft before releasing the old floating window.
        if !UA_QN_SetDock(noteId)
            return
        UA_QN_RestoreFloating(oldId)
    }
    UA_QN_ShowScratchpad()
}

UA_QN_MenuTarget(windowHwnd, editHwnd := 0) {
    global NoteGuis, NoteEdits
    for noteId, editCtrl in NoteEdits {
        if editHwnd && editHwnd = editCtrl.Hwnd
            return noteId
        if windowHwnd = editCtrl.Hwnd
            return noteId
        if NoteGuis.Has(noteId) && windowHwnd = NoteGuis[noteId].Hwnd
            return noteId
    }
    return 0
}

UA_QN_MouseOverNote() {
    MouseGetPos(, , &mouseWindow, &mouseControl, 2)
    return !!UA_QN_MenuTarget(mouseWindow, mouseControl)
}

UA_QN_RightDown(wParam, lParam, msg, hwnd) {
    if UA_QN_MenuTarget(hwnd)
        return 0 ; Keep the native edit from starting its own mouse menu.
}

UA_QN_ContextMenu(wParam, lParam, msg, hwnd) {
    global UA_QN_MenuOpen, UA_QN_MenuRequest
    ; WM_NCRBUTTONUP: only the caption, not resize borders or system buttons.
    if msg = 0xA5 && wParam != 2
        return
    targetId := UA_QN_MenuTarget(hwnd, msg = 0x7B ? wParam : 0)
    if !targetId
        return
    if !UA_QN_MenuOpen && !UA_QN_MenuRequest {
        UA_QN_MenuRequest := targetId
        SetTimer(UA_QN_OpenContextMenu, -15)
    }
    return 0
}

UA_QN_OpenContextMenu(*) {
    global NoteGuis, NoteEdits, UA_QN_DockedId, UA_QN_DockPinned, UA_QN_MenuRequest
    targetId := UA_QN_MenuRequest
    UA_QN_MenuRequest := 0
    if !NoteGuis.Has(targetId) || !NoteEdits.Has(targetId)
        return
    try {
        WinActivate("ahk_id " NoteGuis[targetId].Hwnd)
        NoteEdits[targetId].Focus()
        UA_QN_BuildContextMenu(targetId)
    } catch as menuErr {
        UA_Diag_Record("Quick Capture Inbox", "Open Quick Note menu", menuErr)
        UA_QuickNote_Notify("Quick Note menu failed: " menuErr.Message, 4500)
    }
}

UA_QN_MenuAction(items, commandId) {
    if commandId < 1 || commandId > items.Length
        return 0
    menuEntry := items[commandId]
    return menuEntry[3] ? menuEntry[2] : 0
}

; Use TPM_RETURNCMD instead of AHK Menu.Show's asynchronous callback threads.
; The selected command is returned synchronously, after the menu has closed.
UA_QN_ShowMenu(ownerHwnd, items) {
    global UA_QN_MenuOpen, UA_QN_DockBusy
    if UA_QN_MenuOpen
        return false
    menuHandle := DllCall("user32\CreatePopupMenu", "Ptr")
    if !menuHandle
        throw OSError()
    UA_QN_MenuOpen := true
    UA_QN_DockBusy++
    commandId := 0
    try {
        for itemId, menuEntry in items {
            menuFlags := menuEntry[1] = "" ? 0x800 : (menuEntry[3] ? 0 : 0x1)
            if !DllCall("user32\AppendMenuW", "Ptr", menuHandle, "UInt", menuFlags,
                "UPtr", itemId, "Str", menuEntry[1], "Int")
                throw OSError()
        }
        cursorPoint := Buffer(8, 0)
        if !DllCall("user32\GetCursorPos", "Ptr", cursorPoint, "Int")
            throw OSError()
        WinActivate("ahk_id " ownerHwnd)
        commandId := DllCall("user32\TrackPopupMenuEx", "Ptr", menuHandle, "UInt", 0x182,
            "Int", NumGet(cursorPoint, 0, "Int"), "Int", NumGet(cursorPoint, 4, "Int"),
            "Ptr", ownerHwnd, "Ptr", 0, "UInt")
    } finally {
        DllCall("user32\DestroyMenu", "Ptr", menuHandle)
        UA_QN_MenuOpen := false
        UA_QN_DockBusy--
    }
    selectedAction := UA_QN_MenuAction(items, commandId)
    if IsObject(selectedAction)
        return UA_QN_RunMenuAction(selectedAction)
    return false
}

UA_QN_RunMenuAction(action, *) {
    global UA_QN_DockBusy
    UA_QN_DockBusy++
    try {
        action.Call()
        return true
    } catch as menuErr {
        UA_Diag_Record("Quick Capture Inbox", "Run Quick Note menu action", menuErr)
        UA_QuickNote_Notify("Quick Note action failed: " menuErr.Message, 4500)
        return false
    } finally UA_QN_DockBusy--
}

UA_QN_BuildContextMenu(targetId) {
    global NoteGuis, NoteEdits, UA_QN_DockedId, UA_QN_DockPinned
    editHwnd := NoteEdits[targetId].Hwnd
    selStart := 0, selEnd := 0
    DllCall("user32\SendMessageW", "Ptr", editHwnd, "UInt", 0xB0, "UInt*", &selStart, "UInt*", &selEnd, "Ptr")
    hasSelection := selStart != selEnd
    canUndo := !!DllCall("user32\SendMessageW", "Ptr", editHwnd, "UInt", 0xC6, "Ptr", 0, "Ptr", 0, "Ptr")
    canPaste := !!(DllCall("user32\IsClipboardFormatAvailable", "UInt", 13, "Int")
        || DllCall("user32\IsClipboardFormatAvailable", "UInt", 1, "Int"))
    canSpell := UA_ModuleEnabled("Text Actions") && UA_QN_ReadEdit(targetId) != ""
    canConvert := !UA_QN_ModeBusy(targetId)
    items := [["Undo", UA_QN_EditCommand.Bind(targetId, 0x304), canUndo],
        ["", 0, false],
        ["Cut", UA_QN_EditCommand.Bind(targetId, 0x300), hasSelection],
        ["Copy", UA_QN_EditCommand.Bind(targetId, 0x301), hasSelection],
        ["Paste", UA_QN_EditCommand.Bind(targetId, 0x302), canPaste],
        ["Delete", UA_QN_EditCommand.Bind(targetId, 0x303), hasSelection],
        ["Select All", UA_QN_EditCommand.Bind(targetId, 0xB1), true],
        ["", 0, false],
        ["Check Spelling", UA_QN_CheckSpelling.Bind(targetId), canSpell],
        ["Text Cleanup...", UA_QN_OpenCleanup.Bind(targetId), UA_ModuleEnabled("Text Cleanup")]]
    if targetId = UA_QN_DockedId {
        items.Push(["Undock to Quick Note", UA_QN_Undock.Bind(targetId), canConvert])
        items.Push([UA_QN_DockPinned ? "Unpin Scratchpad" : "Pin Scratchpad", UA_QN_Pin.Bind(targetId), true])
    } else
        items.Push(["Dock as Scratchpad", UA_QN_DockNote.Bind(targetId), canConvert])
    if targetId = UA_QN_DockedId {
        items.Push(["", 0, false])
        items.Push(["Scratchpad settings...", UA_QC_SettingsShow.Bind("scratchpad"), true])
    }
    return UA_QN_ShowMenu(NoteGuis[targetId].Hwnd, items)
}

; Native EDIT selection indices are UTF-16 offsets into the raw CRLF text.
; EM_GETSEL sorts its endpoints, so recover the moving end from the caret.
UA_QN_ParagraphSelection(saDirection, *) {
    global NoteEdits
    static qnLast := Map()
    qnNote := UA_QuickNote_ActiveId()
    if !qnNote || !NoteEdits.Has(qnNote)
        return
    qnHwnd := NoteEdits[qnNote].Hwnd
    if DllCall("user32\GetFocus", "Ptr") != qnHwnd
        return
    qnText := UA_QN_ReadEdit(qnNote)
    qnStart := 0, qnEnd := 0
    DllCall("user32\SendMessageW", "Ptr", qnHwnd, "UInt", 0xB0,
        "UInt*", &qnStart, "UInt*", &qnEnd, "Ptr")
    qnCaret := qnStart, qnAnchor := qnStart
    if qnStart != qnEnd {
        ; EM_POSFROMCHAR returns -1 for the insertion position after the
        ; last character. Compare real caret coordinates where available.
        qnPoint := Buffer(8, 0), qnEdge := -1
        if DllCall("user32\GetCaretPos", "Ptr", qnPoint.Ptr, "Int") {
            qnX := NumGet(qnPoint, 0, "Int"), qnY := NumGet(qnPoint, 4, "Int")
            for qnOffset in [qnStart, qnEnd] {
                qnPacked := DllCall("user32\SendMessageW", "Ptr", qnHwnd, "UInt", 0xD6,
                    "Ptr", qnOffset, "Ptr", 0, "Ptr")
                if (qnPacked & 0xFFFFFFFF) = 0xFFFFFFFF
                    continue
                qnPX := qnPacked & 0xFFFF, qnPY := (qnPacked >> 16) & 0xFFFF
                if qnPX >= 32768
                    qnPX -= 65536
                if qnPY >= 32768
                    qnPY -= 65536
                if qnX = qnPX && qnY = qnPY {
                    qnEdge := qnOffset
                    break
                }
            }
            if qnEdge = -1 {
                ; At a wrapped line or document end the caret can be
                ; between glyphs. EM_CHARFROMPOS returns the nearest char.
                qnHit := DllCall("user32\SendMessageW", "Ptr", qnHwnd, "UInt", 0xD7,
                    "Ptr", 0, "Ptr", (qnX & 0xFFFF) | ((qnY & 0xFFFF) << 16), "Ptr")
                if (qnHit & 0xFFFFFFFF) != 0xFFFFFFFF {
                    qnChar := qnHit & 0xFFFF
                    qnDistStart := Abs(qnChar - Mod(qnStart, 65536))
                    qnDistEnd := Abs(qnChar - Mod(qnEnd, 65536))
                    if qnDistStart != qnDistEnd
                        qnEdge := qnDistStart < qnDistEnd ? qnStart : qnEnd
                }
            }
        }
        if qnEdge = -1 && qnLast.Get("hwnd", 0) = qnHwnd
            && qnLast.Get("start", -1) = qnStart && qnLast.Get("end", -1) = qnEnd
            qnEdge := qnLast["caret"]
        qnCaret := qnEdge != -1 ? qnEdge : (saDirection < 0 ? qnStart : qnEnd)
        qnAnchor := qnCaret = qnStart ? qnEnd : qnStart
    }
    qnTarget := UA_QN_ParagraphBoundary(qnText, qnCaret, saDirection)
    DllCall("user32\SendMessageW", "Ptr", qnHwnd, "UInt", 0xB1,
        "Ptr", qnAnchor, "Ptr", qnTarget, "Ptr")
    DllCall("user32\SendMessageW", "Ptr", qnHwnd, "UInt", 0xB7, "Ptr", 0, "Ptr", 0, "Ptr")
    qnLast := Map("hwnd", qnHwnd, "start", Min(qnAnchor, qnTarget),
        "end", Max(qnAnchor, qnTarget), "caret", qnTarget)
}

; Hard line breaks define paragraphs. Visual word wrapping does not.
UA_QN_ParagraphBoundary(qnText, qnCaret, qnDirection) {
    qnLength := StrLen(qnText), qnCaret := Max(0, Min(qnCaret, qnLength))
    qnPrevious := 0, qnScan := 1
    while RegExMatch(qnText, "\r\n|\r|\n", &qnBreak, qnScan) {
        qnBoundary := qnBreak.Pos(0) + qnBreak.Len(0) - 1
        if qnBoundary >= qnCaret && qnDirection < 0
            return qnPrevious
        if qnBoundary > qnCaret && qnDirection > 0
            return qnBoundary
        qnPrevious := qnBoundary
        qnScan := qnBoundary + 1
    }
    return qnDirection < 0 ? qnPrevious : qnLength
}

UA_QN_EditCommand(noteId, command, *) {
    global NoteEdits
    if !NoteEdits.Has(noteId)
        return
    editHwnd := NoteEdits[noteId].Hwnd
    DllCall("user32\SendMessageW", "Ptr", editHwnd, "UInt", command, "Ptr", 0, "Ptr", command = 0xB1 ? -1 : 0, "Ptr")
}

UA_QN_OpenCleanup(noteId, *) {
    global NoteEdits
    if !NoteEdits.Has(noteId)
        return
    editHwnd := NoteEdits[noteId].Hwnd
    originalText := UA_QN_ReadEdit(noteId)
    startPos := 0, endPos := 0
    DllCall("user32\SendMessageW", "Ptr", editHwnd, "UInt", 0xB0, "UInt*", &startPos, "UInt*", &endPos, "Ptr")
    if startPos = endPos
        startPos := 0, endPos := StrLen(originalText)
    selectedText := SubStr(originalText, startPos + 1, endPos - startPos)
    return UA_TC_Show(selectedText, UA_QN_ApplySpelling.Bind(noteId, editHwnd, originalText, startPos, endPos))
}

UA_QN_CheckSpelling(noteId, *) {
    global NoteGuis, NoteEdits
    if !NoteEdits.Has(noteId) || !NoteGuis.Has(noteId)
        return
    editHwnd := NoteEdits[noteId].Hwnd
    originalText := UA_QN_ReadEdit(noteId)
    startPos := 0, endPos := 0
    DllCall("user32\SendMessageW", "Ptr", editHwnd, "UInt", 0xB0, "UInt*", &startPos, "UInt*", &endPos, "Ptr")
    if startPos = endPos
        startPos := 0, endPos := StrLen(originalText)
    selectedText := SubStr(originalText, startPos + 1, endPos - startPos)
    UA_SC_ShowText(selectedText, NoteGuis[noteId].Hwnd,
        UA_QN_ApplySpelling.Bind(noteId, editHwnd, originalText, startPos, endPos))
}

UA_QN_ApplySpelling(noteId, editHwnd, originalText, startPos, endPos, correctedText) {
    global NoteEdits, NoteGuis, UA_QN_DockedId
    if !NoteEdits.Has(noteId) || NoteEdits[noteId].Hwnd != editHwnd
        || UA_QN_ReadEdit(noteId) !== originalText
        throw Error("The note changed or was closed. No replacement was applied.")
    DllCall("user32\SendMessageW", "Ptr", editHwnd, "UInt", 0xB1, "Ptr", startPos, "Ptr", endPos, "Ptr")
    DllCall("user32\SendMessageW", "Ptr", editHwnd, "UInt", 0xC2, "Ptr", 1, "Ptr", StrPtr(correctedText), "Ptr")
    if noteId = UA_QN_DockedId
        UA_QN_SaveDraft()
}
