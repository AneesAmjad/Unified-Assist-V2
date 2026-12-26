;=======================================================================
; MINIMIZE TO TRAY FUNCTIONS
;=======================================================================

MWT_Hide(hwnd) {
    Global mwt_MaxWindows, MWT_Stack, MWT_NameToHwnd, MWT_HwndToName, Tray

    ; Skip invalid or already-hidden windows, and duplicates already in the tray.
    if (!hwnd)
        return
    if (MWT_HwndToName.Has(hwnd))
        return
    if (MWT_Stack.Length >= mwt_MaxWindows) {
        ToolTip("No more than " mwt_MaxWindows " windows may be hidden to the tray.")
        SetTimer(UA_RemoveToolTip, 2500)
        return
    }

    ; Block the desktop, taskbar, and notification overflow from being hidden.
    mwt_cls := WinGetClass("ahk_id " hwnd)
    if (mwt_cls = "Shell_TrayWnd" || mwt_cls = "Progman"
        || mwt_cls = "WorkerW" || mwt_cls = "NotifyIconOverflowWindow")
        return

    mwt_title := WinGetTitle("ahk_id " hwnd)

    ; Activate the window beneath this one so focus is not left on a hidden window.
    ; !{Esc} sends the (soon-to-be-hidden) window to the back of the Z-order.
    if (hwnd = WinExist("A"))
        Send("!{Esc}")

    WinHide("ahk_id " hwnd)

    mwt_name := MWT_MakeUniqueName(mwt_title, mwt_cls, hwnd)
    MWT_Stack.Push(hwnd)
    MWT_NameToHwnd[mwt_name] := hwnd
    MWT_HwndToName[hwnd] := mwt_name
    Tray.Add(mwt_name, MWT_RestoreFromTray)
    MWT_ToggleUnhideAll()
}

MWT_HideActive() {
    hwnd := WinExist("A")
    if (!hwnd)
        return
    MWT_Hide(hwnd)
}

MWT_HideUnderMouse() {
    MouseGetPos(&mx, &my, &win, &ctrl)
    if (win)
        MWT_Hide(win)
}

MWT_MakeUniqueName(title, class, hwnd) {
    Global MWT_NameToHwnd

    ; Fall back to the class when the title is blank so the menu item is meaningful.
    base := (title != "") ? title : ("ahk_class " . class)
    base := "Restore: " . base

    ; Trim so very long titles do not stretch the menu.
    if (StrLen(base) > 120)
        base := "Restore: " . SubStr(base, 10, 110)

    ; Make the name unique if the same title is already in the menu.
    name := base
    if (MWT_NameToHwnd.Has(name))
        name := base . "  [" hwnd "]"
    return name
}

MWT_RestoreFromTray(ItemName, ItemPos, MyMenu) {
    Global MWT_Stack, MWT_NameToHwnd, MWT_HwndToName, Tray

    if (!MWT_NameToHwnd.Has(ItemName))
        return
    hwnd := MWT_NameToHwnd[ItemName]

    WinShow("ahk_id " hwnd)
    WinActivate("ahk_id " hwnd)   ; Sometimes needed to bring it fully forward.

    ; Remove from all tracking structures.
    MWT_NameToHwnd.Delete(ItemName)
    MWT_HwndToName.Delete(hwnd)
    Loop MWT_Stack.Length {
        if (MWT_Stack[A_Index] = hwnd) {
            MWT_Stack.RemoveAt(A_Index)
            break
        }
    }
    Tray.Delete(ItemName)
    MWT_ToggleUnhideAll()
}

MWT_UnMinimizeLast() {
    Global MWT_Stack, MWT_NameToHwnd, MWT_HwndToName, Tray

    if (MWT_Stack.Length = 0) {
        ToolTip("No hidden windows to restore.")
        SetTimer(UA_RemoveToolTip, 1800)
        return
    }

    ; Pop the most recently hidden window off the stack.
    hwnd := MWT_Stack.Pop()
    name := MWT_HwndToName.Has(hwnd) ? MWT_HwndToName[hwnd] : ""

    WinShow("ahk_id " hwnd)
    WinActivate("ahk_id " hwnd)

    MWT_HwndToName.Delete(hwnd)
    if (name != "") {
        MWT_NameToHwnd.Delete(name)
        Tray.Delete(name)
    }
    MWT_ToggleUnhideAll()
}

MWT_RestoreAll(ItemName:="", ItemPos:="", MyMenu:="") {
    Global MWT_Stack, MWT_NameToHwnd, MWT_HwndToName, Tray

    ; Clone so restoring each entry does not mutate the loop source.
    for hwnd in MWT_Stack.Clone() {
        WinShow("ahk_id " hwnd)
        WinActivate("ahk_id " hwnd)
        name := MWT_HwndToName.Has(hwnd) ? MWT_HwndToName[hwnd] : ""
        if (name != "")
            Tray.Delete(name)
    }

    MWT_Stack := []
    MWT_NameToHwnd := Map()
    MWT_HwndToName := Map()
    MWT_ToggleUnhideAll()
}

MWT_RestoreAllThenExit(Reason, Code) {
    MWT_RestoreAll()
    return 0   ; 0 = allow the script to exit.
}

MWT_ToggleUnhideAll() {
    Global MWT_Stack, Tray
    ; The module manager may invoke cleanup during early startup. Keep this
    ; updater harmless if a custom tray layout has not created the item yet.
    try {
        if (MWT_Stack.Length > 0)
            Tray.Enable("Unhide All Hidden Windows")
        else
            Tray.Disable("Unhide All Hidden Windows")
    }
}
