;=======================================================================
; UNIFIED ASSIST THEME — DARK THEME v1
; Shared visual color language for all Unified Assist GUIs.
;
; Modules must consume semantic tokens (Theme.Get) and the native
; adaptation functions below; they must not introduce their own hex
; colors or duplicate Windows theming DllCalls (SetWindowTheme, DWM
; attributes, ListView/TreeView COLORREF messaging live only here).
;=======================================================================

class Theme {
    ; Dark Theme v1 baseline token set (hex RGB, no leading '#').
    ; Central values only — modules must not override or restate them.
    static Dark := Map(
        ; Surfaces
        "Background",      "202020",   ; main window background
        "Surface",         "282828",   ; panels, grouped areas
        "SurfaceElevated", "303030",   ; floating panels, popups, menus
        "Input",           "242424",   ; edit fields, search fields, editors
        ; Structure and interaction
        "Border",          "3A3A3A",   ; subtle borders and separators
        "Hover",           "383838",   ; temporary pointer-hover state
        "Selected",        "404040",   ; persistent selection
        ; Text
        "TextPrimary",     "E6E6E6",   ; primary readable text
        "TextSecondary",   "BDBDBD",   ; secondary labels, supporting text
        "TextMuted",       "8F8F8F",   ; hints, metadata, low-priority info
        ; Status and accent
        "Accent",          "8AB4F8",   ; focus, links, shortcuts, emphasis
        "Success",         "6FCF97",   ; successful/positive state
        "Warning",         "F2C94C",   ; caution state
        "Danger",          "EB6A6A",   ; errors, destructive actions
        "OnAccent",        "202020"    ; text/icons over accent/status fills
    )

    ; Image-list spacers installed by ApplyTabControl, destroyed with the tab control.
    static _TabSpacerLists := Map()

    static Get(Name) {
        if !Theme.Dark.Has(Name)
            throw ValueError("Unknown theme token: " . Name)
        return Theme.Dark[Name]
    }

    ; Windows COLORREF (0x00BBGGRR) for ListView/TreeView/DWM messaging.
    static BGR(Name) {
        rgb := Integer("0x" . Theme.Get(Name))
        return ((rgb & 0xFF) << 16) | (rgb & 0xFF00) | ((rgb >> 16) & 0xFF)
    }

    ;-------------------------------------------------------------------
    ; NATIVE ADAPTATION LAYER
    ; Translates tokens into Gui settings, DWM attributes and native
    ; control theming. Modules call these instead of theming DllCalls.
    ;-------------------------------------------------------------------

    ; Window-level treatment. Call immediately after Gui() creation and
    ; before controls are added, so the base font reaches every control.
    static ApplyWindow(GuiObj) {
        GuiObj.BackColor := Theme.Get("Background")
        GuiObj.SetFont("s10 c" . Theme.Get("TextPrimary"), "Segoe UI")
        Theme.ApplyDarkTitle(GuiObj.Hwnd)
        ; Windows 11 border/caption treatment; attributes that do not
        ; exist on Windows 10 fail harmlessly inside the Try blocks.
        Try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", GuiObj.Hwnd
            , "Int", 33, "Int*", 2, "Int", 4)                        ; DWMWA_WINDOW_CORNER_PREFERENCE (ROUND)
        Try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", GuiObj.Hwnd
            , "Int", 34, "UInt*", Theme.BGR("Border"), "Int", 4)     ; DWMWA_BORDER_COLOR
        Try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", GuiObj.Hwnd
            , "Int", 35, "UInt*", Theme.BGR("Background"), "Int", 4) ; DWMWA_CAPTION_COLOR
        Try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", GuiObj.Hwnd
            , "Int", 36, "UInt*", Theme.BGR("TextPrimary"), "Int", 4) ; DWMWA_TEXT_COLOR
    }

    static ApplyDarkTitle(Hwnd) {
        Try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", Hwnd
            , "Int", 20, "Int*", 1, "Int", 4)                        ; DWMWA_USE_IMMERSIVE_DARK_MODE
    }

    static SetControlTheme(Hwnd, ThemeClass := "DarkMode_Explorer") {
        Try DllCall("uxtheme\SetWindowTheme", "Ptr", Hwnd, "WStr", ThemeClass, "Ptr", 0)
    }

    ; Native Edit/ComboBox controls can retain bright Windows client-edge
    ; borders even with the dark theme class. Reuse the same grey Border-token
    ; frame already used for ListView and TreeView; intentionally borderless
    ; controls remain untouched.
    ; Shared native scrollbar treatment. ListBox already uses this dark
    ; Explorer theme; use the same class for scrolling multiline edits.
    static ApplyScrollTheme(Hwnd) {
        Theme.SetControlTheme(Hwnd, "DarkMode_Explorer")
    }

    static ApplyEditTheme(Hwnd) {
        style := DllCall("GetWindowLongPtr", "Ptr", Hwnd, "Int", -16, "Ptr")
        ; ES_MULTILINE (0x4) and WS_VSCROLL / WS_HSCROLL. Keep the
        ; existing CFD class for ordinary edits and ComboBox/DDL controls.
        classBuffer := Buffer(128, 0)
        DllCall("GetClassNameW", "Ptr", Hwnd, "Ptr", classBuffer, "Int", 64)
        if StrGet(classBuffer, "UTF-16") = "Edit" && (style & 0x4) && (style & 0x00300000)
            Theme.ApplyScrollTheme(Hwnd)
        else
            Theme.SetControlTheme(Hwnd, "DarkMode_CFD")
        Theme.ApplyControlBorder(Hwnd)
        if StrGet(classBuffer, "UTF-16") = "Edit"
            Theme.ApplyInputColors(Hwnd)
        else {
            editChild := DllCall("FindWindowExW", "Ptr", Hwnd, "Ptr", 0, "Str", "Edit", "Ptr", 0, "Ptr")
            if editChild
                Theme.ApplyInputColors(editChild)
        }
    }

    static ApplyInputColors(Hwnd) {
        static colorProc := CallbackCreate(Theme_InputColorProc, "Fast", 6)
        parentHwnd := DllCall("GetParent", "Ptr", Hwnd, "Ptr")
        if !parentHwnd
            return
        ; Mark only explicitly themed edit controls. The actual parent can
        ; be a Tab3 page or combo box rather than the root AHK GUI.
        DllCall("SetPropW", "Ptr", Hwnd, "Str", "UA.Theme.Input", "Ptr", 1)
        DllCall("comctl32\SetWindowSubclass", "Ptr", parentHwnd, "Ptr", colorProc, "UPtr", 5, "UPtr", colorProc)
        DllCall("InvalidateRect", "Ptr", Hwnd, "Ptr", 0, "Int", 1)
    }

    static ApplyListView(Hwnd) {
        Static LVM_SETBKCOLOR := 0x1001
        Static LVM_SETTEXTCOLOR := 0x1024
        Static LVM_SETTEXTBKCOLOR := 0x1026
        Static LVM_SETEXTENDEDLISTVIEWSTYLE := 0x1036
        Static LVM_GETHEADER := 0x101F
        Static WM_THEMECHANGED := 0x031A
        Static LVS_EX_FULLROWSELECT := 0x00000020
        Static LVS_EX_DOUBLEBUFFER := 0x00010000

        extendedStyles := LVS_EX_FULLROWSELECT | LVS_EX_DOUBLEBUFFER
        DllCall("SendMessage", "Ptr", Hwnd, "UInt", LVM_SETEXTENDEDLISTVIEWSTYLE
            , "Ptr", extendedStyles, "Ptr", extendedStyles)
        DllCall("SendMessage", "Ptr", Hwnd, "UInt", LVM_SETBKCOLOR
            , "Ptr", 0, "Ptr", Theme.BGR("Background"))
        DllCall("SendMessage", "Ptr", Hwnd, "UInt", LVM_SETTEXTCOLOR
            , "Ptr", 0, "Ptr", Theme.BGR("TextPrimary"))
        DllCall("SendMessage", "Ptr", Hwnd, "UInt", LVM_SETTEXTBKCOLOR
            , "Ptr", 0, "Ptr", Theme.BGR("Background"))

        Theme.SetControlTheme(Hwnd)
        ; Windows can ignore DarkMode_Explorer on header controls. Paint
        ; their surface/text from tokens rather than relying on that class.
        headerHwnd := SendMessage(LVM_GETHEADER, 0, 0, , "ahk_id " Hwnd)
        if (headerHwnd) {
            Theme.ApplyHeader(headerHwnd)
            SendMessage(WM_THEMECHANGED, 0, 0, , "ahk_id " headerHwnd)
        }
        SendMessage(WM_THEMECHANGED, 0, 0, , "ahk_id " Hwnd)
        Theme.ApplyControlBorder(Hwnd)
    }

    static ApplyHeader(Hwnd) {
        static proc := CallbackCreate(Theme_HeaderProc, , 6)
        DllCall("comctl32\SetWindowSubclass", "Ptr", Hwnd, "Ptr", proc, "UPtr", 2, "UPtr", proc)
        DllCall("InvalidateRect", "Ptr", Hwnd, "Ptr", 0, "Int", 1)
    }

    static DrawHeader(Hwnd, hDC) {
        client := Buffer(16)
        DllCall("GetClientRect", "Ptr", Hwnd, "Ptr", client)
        Theme._FillRect(hDC, client, Theme.BGR("SurfaceElevated"))
        font := DllCall("SendMessage", "Ptr", Hwnd, "UInt", 0x31, "Ptr", 0, "Ptr", 0, "Ptr")
        oldFont := font ? DllCall("SelectObject", "Ptr", hDC, "Ptr", font, "Ptr") : 0
        savedDC := DllCall("SaveDC", "Ptr", hDC, "Int")
        try {
            DllCall("SetBkMode", "Ptr", hDC, "Int", 1)
            DllCall("SetTextColor", "Ptr", hDC, "UInt", Theme.BGR("TextPrimary"))
            dpi := 96
            try dpi := DllCall("GetDpiForWindow", "Ptr", Hwnd, "UInt")
            padding := Max(4, Round(8 * dpi / 96))
            count := DllCall("SendMessage", "Ptr", Hwnd, "UInt", 0x1200, "Ptr", 0, "Ptr", 0, "Int") ; HDM_GETITEMCOUNT
            loop count {
                index := A_Index - 1
                rect := Buffer(16)
                if !DllCall("SendMessage", "Ptr", Hwnd, "UInt", 0x1207, "Ptr", index, "Ptr", rect, "Int") ; HDM_GETITEMRECT
                    continue
                text := Buffer(1024, 0)
                item := Buffer(A_PtrSize = 8 ? 72 : 48, 0)
                NumPut("UInt", 0x6, item, 0) ; HDI_TEXT | HDI_FORMAT
                NumPut("Ptr", text.Ptr, item, 8)
                NumPut("Int", text.Size // 2, item, A_PtrSize = 8 ? 24 : 16)
                if !DllCall("SendMessage", "Ptr", Hwnd, "UInt", 0x120B, "Ptr", index, "Ptr", item, "Int") ; HDM_GETITEMW
                    continue
                headerFormat := NumGet(item, A_PtrSize = 8 ? 28 : 20, "Int")
                left := NumGet(rect, 0, "Int"), right := NumGet(rect, 8, "Int")
                top := NumGet(rect, 4, "Int"), bottom := NumGet(rect, 12, "Int")
                if right <= left
                    continue
                cellDC := DllCall("SaveDC", "Ptr", hDC, "Int")
                try {
                    DllCall("IntersectClipRect", "Ptr", hDC, "Int", left, "Int", top, "Int", right, "Int", bottom)
                    edge := Buffer(16)
                    NumPut("Int", right - 1, "Int", top + padding // 2, "Int", right, "Int", bottom - padding // 2, edge)
                    Theme._FillRect(hDC, edge, Theme.BGR("Border"))
                    NumPut("Int", left + padding, rect, 0)
                    NumPut("Int", right - padding, rect, 8)
                    if headerFormat & 0x600 { ; HDF_SORTUP | HDF_SORTDOWN
                        arrowRect := Buffer(16)
                        arrowWidth := Max(8, Round(12 * dpi / 96))
                        NumPut("Int", right - padding - arrowWidth, "Int", top, "Int", right - padding, "Int", bottom, arrowRect)
                        DllCall("DrawTextW", "Ptr", hDC, "WStr", (headerFormat & 0x400) ? Chr(0x25B4) : Chr(0x25BE), "Int", 1, "Ptr", arrowRect, "UInt", 0x25)
                        NumPut("Int", right - padding * 2 - arrowWidth, rect, 8)
                    }
                    alignment := (headerFormat & 0x3) = 1 ? 2 : ((headerFormat & 0x3) = 2 ? 1 : 0)
                    flags := 0x8824 | alignment ; END_ELLIPSIS | NOPREFIX | SINGLELINE | VCENTER
                    if headerFormat & 0x2000 ; HDF_RTLREADING
                        flags |= 0x20000
                    DllCall("DrawTextW", "Ptr", hDC, "WStr", StrGet(text, "UTF-16"), "Int", -1, "Ptr", rect, "UInt", flags)
                } finally DllCall("RestoreDC", "Ptr", hDC, "Int", cellDC)
            }
        } finally {
            DllCall("RestoreDC", "Ptr", hDC, "Int", savedDC)
            if oldFont
                DllCall("SelectObject", "Ptr", hDC, "Ptr", oldFont)
        }
    }

    static ApplyTreeView(Hwnd) {
        Static TVM_SETBKCOLOR := 0x111D
        Static TVM_SETTEXTCOLOR := 0x111E
        Static TVM_SETLINECOLOR := 0x1128

        DllCall("SendMessage", "Ptr", Hwnd, "UInt", TVM_SETBKCOLOR
            , "Ptr", 0, "Ptr", Theme.BGR("Background"))
        DllCall("SendMessage", "Ptr", Hwnd, "UInt", TVM_SETTEXTCOLOR
            , "Ptr", 0, "Ptr", Theme.BGR("TextPrimary"))
        DllCall("SendMessage", "Ptr", Hwnd, "UInt", TVM_SETLINECOLOR
            , "Ptr", 0, "Ptr", Theme.BGR("Border"))
        Theme.SetControlTheme(Hwnd)
        Theme.ApplyControlBorder(Hwnd)
    }

    ; Replace the native sunken edge with a flat, Border-token outline.
    ; Painting the control's own frame keeps it aligned when resized.
    static ApplyControlBorder(Hwnd) {
        static proc := CallbackCreate(Theme_ControlBorderProc, , 6)
        style := DllCall("GetWindowLongPtr", "Ptr", Hwnd, "Int", -16, "Ptr")
        exStyle := DllCall("GetWindowLongPtr", "Ptr", Hwnd, "Int", -20, "Ptr")
        if !(style & 0x00800000) && !(exStyle & 0x00000200)
            return  ; Respect controls intentionally created without borders.
        DllCall("comctl32\SetWindowSubclass", "Ptr", Hwnd, "Ptr", proc, "UPtr", 1, "UPtr", proc)
        DllCall("SetWindowLongPtr", "Ptr", Hwnd, "Int", -20, "Ptr", exStyle & ~0x00000200)
        DllCall("SetWindowLongPtr", "Ptr", Hwnd, "Int", -16, "Ptr", style | 0x00800000)
        DllCall("SetWindowPos", "Ptr", Hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0
            , "UInt", 0x0001 | 0x0002 | 0x0004 | 0x0010 | 0x0020) ; FRAMECHANGED
        DllCall("RedrawWindow", "Ptr", Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0401) ; FRAME | INVALIDATE
    }

    ; Hand every existing control of a finished Gui its dark theme class
    ; and colors. Call once after all controls exist (typically after
    ; Show()); safe to re-run.
    static ApplyControls(GuiObj) {
        for ctrl in GuiObj {
            Switch ctrl.Type {
                Case "Edit":            Theme.ApplyEditTheme(ctrl.Hwnd)
                Case "ListView":        Theme.ApplyListView(ctrl.Hwnd)
                Case "TreeView":        Theme.ApplyTreeView(ctrl.Hwnd)
                Case "DDL", "ComboBox": Theme.ApplyEditTheme(ctrl.Hwnd)
                Case "Button":          Theme._MakeDarkButton(ctrl)
                Case "ListBox":         Theme.ApplyScrollTheme(ctrl.Hwnd)
                Case "CheckBox", "Radio", "GroupBox":
                    Theme.SetControlTheme(ctrl.Hwnd)
            }
        }
    }

    ; Opt-in flat tab rendering. Native Tab3 continues to own selection,
    ; keyboard navigation, item geometry and its child page dialog.
    static ApplyTabControl(Hwnd) {
        static proc := CallbackCreate(Theme_TabBorderProc, "Fast", 6)
        ; Do not paint over native child-page controls.
        style := DllCall("GetWindowLongPtr", "Ptr", Hwnd, "Int", -16, "Ptr")
        DllCall("SetWindowLongPtr", "Ptr", Hwnd, "Int", -16, "Ptr", style | 0x02000000)
        ; Native tab controls ignore TCM_SETPADDING while visual styles are
        ; active. Widen each item with an invisible leading image spacer so
        ; the real hit rectangles, keyboard navigation and painted flat tabs
        ; all receive the same horizontal padding.
        if !Theme._TabSpacerLists.Has(Hwnd) {
            dpi := A_ScreenDPI
            try {
                windowDpi := DllCall("GetDpiForWindow", "Ptr", Hwnd, "UInt")
                if windowDpi
                    dpi := windowDpi
            }
            spacerSize := Round(16 * dpi / 96)
            hImageList := DllCall("comctl32\ImageList_Create", "Int", spacerSize
                , "Int", spacerSize, "UInt", 0x20, "Int", 1, "Int", 0, "Ptr") ; ILC_COLOR32
            if hImageList {
                spacerBits := Buffer(spacerSize * spacerSize * 4, 0)
                hBitmap := DllCall("CreateBitmap", "Int", spacerSize, "Int", spacerSize
                    , "UInt", 1, "UInt", 32, "Ptr", spacerBits, "Ptr")
                if hBitmap {
                    DllCall("comctl32\ImageList_Add", "Ptr", hImageList, "Ptr", hBitmap, "Ptr", 0)
                    DllCall("DeleteObject", "Ptr", hBitmap)
                }
                DllCall("SendMessageW", "Ptr", Hwnd, "UInt", 0x1303, "Ptr", 0
                    , "Ptr", hImageList, "Ptr") ; TCM_SETIMAGELIST
                count := DllCall("SendMessageW", "Ptr", Hwnd, "UInt", 0x1304
                    , "Ptr", 0, "Ptr", 0, "Ptr") ; TCM_GETITEMCOUNT
                loop count {
                    item := Buffer(A_PtrSize = 8 ? 40 : 28, 0)
                    NumPut("UInt", 0x2, item, 0) ; TCIF_IMAGE
                    NumPut("Int", 0, item, A_PtrSize = 8 ? 28 : 20)
                    DllCall("SendMessageW", "Ptr", Hwnd, "UInt", 0x133D
                        , "Ptr", A_Index - 1, "Ptr", item, "Ptr") ; TCM_SETITEMW
                }
                Theme._TabSpacerLists[Hwnd] := hImageList
            }
        }
        DllCall("comctl32\SetWindowSubclass", "Ptr", Hwnd, "Ptr", proc, "UPtr", 4, "UPtr", proc)
        DllCall("RedrawWindow", "Ptr", Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
    }

    ;--- Owner-draw dark buttons ------------------------------------------------
    ; Native push buttons ignore every dark uxtheme class, and AHK's Gui
    ; window procedure consumes WM_DRAWITEM before OnMessage can see it.
    ; Buttons are therefore painted by subclassing the parent window and
    ; handling WM_DRAWITEM directly (Theme_OwnerDrawProc, module scope).

    static _MakeDarkButton(ctrl) {
        Static GWL_STYLE := -16
        Static BS_TYPEMASK := 0xF
        Static BS_OWNERDRAW := 0x0B
        ; Tab3 places page controls inside its own child dialog. Intercept
        ; WM_DRAWITEM on the button's actual parent, not always the main GUI.
        buttonParentHwnd := DllCall("GetParent", "Ptr", ctrl.Hwnd, "Ptr")
        Theme._SubclassForOwnerDraw(buttonParentHwnd ? buttonParentHwnd : ctrl.Gui.Hwnd)
        style := 0
        try style := DllCall("GetWindowLongPtr", "Ptr", ctrl.Hwnd, "Int", GWL_STYLE, "Ptr")
        if ((style & BS_TYPEMASK) = BS_OWNERDRAW)
            return
        ; AHK's option parser ignores "+0xB", so the style is set directly.
        DllCall("SetWindowLongPtr", "Ptr", ctrl.Hwnd, "Int", GWL_STYLE
            , "Ptr", (style & ~BS_TYPEMASK) | BS_OWNERDRAW)
        ; The immediate paint can arrive before the Gui layout pass commits
        ; this control's rectangle (owner-draw then paints a zero rect and
        ; the area is never invalidated again), so schedule a repaint for
        ; after the current Show/layout cycle finishes.
        hwnd := ctrl.Hwnd
        SetTimer(() => DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 1), -60)
    }

    static _SubclassForOwnerDraw(GuiHwnd) {
        ; A managed subclass forwards through the current native chain and
        ; is removed on destruction. Reapplying the same ID never stacks it.
        ; A fast callback also keeps painting synchronous with the native
        ; message instead of creating a new AHK thread during shutdown.
        static proc := CallbackCreate(Theme_OwnerDrawProc, "Fast", 6)
        DllCall("comctl32\SetWindowSubclass", "Ptr", GuiHwnd, "Ptr", proc, "UPtr", 3, "UPtr", proc)
    }

    static _FillRect(hDC, rect, bgr) {
        hbr := DllCall("CreateSolidBrush", "UInt", bgr, "Ptr")
        DllCall("FillRect", "Ptr", hDC, "Ptr", rect, "Ptr", hbr)
        DllCall("DeleteObject", "Ptr", hbr)
    }

    static _FrameRect(hDC, rect, bgr) {
        hbr := DllCall("CreateSolidBrush", "UInt", bgr, "Ptr")
        DllCall("FrameRect", "Ptr", hDC, "Ptr", rect, "Ptr", hbr)
        DllCall("DeleteObject", "Ptr", hbr)
    }

    ; Hairline Border-token frame around a fixed-position control (input
    ; fields). The frame is a sibling Text pushed behind the control, so
    ; the control must not be moved or resized afterwards.
    static Frame(ctrl) {
        ctrl.GetPos(&fx, &fy, &fw, &fh)
        frame := ctrl.Gui.Add("Text", "x" . (fx - 1) . " y" . (fy - 1)
            . " w" . (fw + 2) . " h" . (fh + 2) . " Background" . Theme.Get("Border"))
        DllCall("SetWindowPos", "Ptr", frame.Hwnd, "Ptr", ctrl.Hwnd
            , "Ptr", 0, "Ptr", 0, "Ptr", 0, "Ptr", 0
            , "UInt", 0x0001 | 0x0002 | 0x0010)  ; SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE
        return frame
    }

    ; One-shot convenience: window treatment plus all existing controls.
    static ApplyNative(GuiObj) {
        Theme.ApplyWindow(GuiObj)
        Theme.ApplyControls(GuiObj)
    }
}

; Keep all native header input handling in DefSubclassProc. Only painting is
; replaced, so sorting, column dragging and resizing continue to work.
Theme_HeaderProc(hwnd, msg, wParam, lParam, subclassId, refData) {
    if msg = 0x0082 { ; WM_NCDESTROY
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hwnd, "Ptr", refData, "UPtr", subclassId)
    } else if msg = 0x000F { ; WM_PAINT
        paint := Buffer(80, 0)
        dc := DllCall("BeginPaint", "Ptr", hwnd, "Ptr", paint, "Ptr")
        try Theme.DrawHeader(hwnd, dc)
        finally DllCall("EndPaint", "Ptr", hwnd, "Ptr", paint)
        return 0
    } else if msg = 0x0318 { ; WM_PRINTCLIENT (also used by preview capture)
        Theme.DrawHeader(hwnd, wParam)
        return 0
    } else if msg = 0x0014 { ; WM_ERASEBKGND
        rect := Buffer(16)
        DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rect)
        Theme._FillRect(wParam, rect, Theme.BGR("SurfaceElevated"))
        return 1
    }
    return DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "Ptr", wParam, "Ptr", lParam, "Ptr")
}

Theme_ControlBorderProc(hwnd, msg, wParam, lParam, subclassId, refData) {
    if msg = 0x0082 { ; WM_NCDESTROY
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hwnd
            , "Ptr", refData, "UPtr", subclassId)
    }
    result := DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg
        , "Ptr", wParam, "Ptr", lParam, "Ptr")
    if msg = 0x0085 || msg = 0x0086 { ; WM_NCPAINT / WM_NCACTIVATE
        rect := Buffer(16, 0)
        DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rect)
        width := NumGet(rect, 8, "Int") - NumGet(rect, 0, "Int")
        height := NumGet(rect, 12, "Int") - NumGet(rect, 4, "Int")
        NumPut("Int", 0, "Int", 0, "Int", width, "Int", height, rect)
        dc := DllCall("GetWindowDC", "Ptr", hwnd, "Ptr")
        if dc {
            Theme._FrameRect(dc, rect, Theme.BGR("Border"))
            DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", dc)
        }
    }
    return result
}

; Window-procedure subclass installed per GUI that owns dark buttons. It
; intercepts WM_DRAWITEM (which AHK's own Gui procedure swallows before
; OnMessage can monitor it) and forwards everything else untouched.
Theme_OwnerDrawProc(hwnd, msg, wParam, lParam, subclassId, refData) {
    ; Only intercept buttons. AHK draws colored tabs itself; swallowing their
    ; WM_DRAWITEM messages makes tab labels disappear.
    if (msg = 0x002B && NumGet(lParam, 0, "UInt") = 4)  ; WM_DRAWITEM, ODT_BUTTON
        return Theme_DrawItem(wParam, lParam)
    if msg = 0x0082 ; WM_NCDESTROY
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hwnd, "Ptr", refData, "UPtr", subclassId)
    return DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "Ptr", wParam, "Ptr", lParam, "Ptr")
}

; Paint the native tab surface once instead of drawing a second border
; over the system's bright bevel. Native item hit testing is unchanged.
Theme_TabBorderProc(hwnd, msg, wParam, lParam, subclassId, refData) {
    if msg = 0x0082 {
        if Theme._TabSpacerLists.Has(hwnd) {
            try DllCall("comctl32\ImageList_Destroy", "Ptr", Theme._TabSpacerLists[hwnd])
            Theme._TabSpacerLists.Delete(hwnd)
        }
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hwnd, "Ptr", refData, "UPtr", subclassId)
    } else if msg = 0x000F {
        paint := Buffer(80, 0)
        dc := DllCall("BeginPaint", "Ptr", hwnd, "Ptr", paint, "Ptr")
        try Theme_DrawFlatTabs(hwnd, dc)
        finally DllCall("EndPaint", "Ptr", hwnd, "Ptr", paint)
        return 0
    } else if msg = 0x0318 {
        Theme_DrawFlatTabs(hwnd, wParam)
        return 0
    } else if msg = 0x0014 {
        return 1
    }
    result := DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "Ptr", wParam, "Ptr", lParam, "Ptr")
    ; Selection, mouse/keyboard navigation and focus changes repaint the strip.
    if msg = 0x130C || msg = 0x1330 || msg = 0x0201 || msg = 0x0100 || msg = 0x0007 || msg = 0x0008
        DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 0)
    return result
}

Theme_DrawFlatTabs(hwnd, dc) {
    if !dc
        return
    client := Buffer(16, 0)
    if !DllCall("GetClientRect", "Ptr", hwnd, "Ptr", client)
        return
    Theme._FillRect(dc, client, Theme.BGR("Background"))
    count := DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x1304, "Ptr", 0, "Ptr", 0, "Ptr") ; TCM_GETITEMCOUNT
    selected := DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x130B, "Ptr", 0, "Ptr", 0, "Ptr") ; TCM_GETCURSEL
    focused := DllCall("GetFocus", "Ptr") = hwnd
    fontHandle := DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x31, "Ptr", 0, "Ptr", 0, "Ptr")
    oldFont := fontHandle ? DllCall("SelectObject", "Ptr", dc, "Ptr", fontHandle, "Ptr") : 0
    DllCall("SetBkMode", "Ptr", dc, "Int", 1)
    try {
        loop count {
            index := A_Index - 1
            rect := Buffer(16, 0)
            if !DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x130A, "Ptr", index, "Ptr", rect, "Ptr")
                continue
            ; TCITEMW: mask, state, stateMask, text pointer and text length.
            labelBuffer := Buffer(512, 0)
            item := Buffer(A_PtrSize = 8 ? 40 : 28, 0)
            NumPut("UInt", 1, item, 0)
            NumPut("Ptr", labelBuffer.Ptr, item, A_PtrSize = 8 ? 16 : 12)
            NumPut("Int", 256, item, A_PtrSize = 8 ? 24 : 16)
            if !DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x133C, "Ptr", index, "Ptr", item, "Ptr")
                continue
            isActive := index = selected
            if isActive {
                Theme._FillRect(dc, rect, Theme.BGR("SurfaceElevated"))
                underlineRect := Buffer(16, 0)
                bottom := NumGet(rect, 12, "Int")
                NumPut("Int", NumGet(rect, 0, "Int"), "Int", bottom - 2,
                    "Int", NumGet(rect, 8, "Int"), "Int", bottom, underlineRect)
                Theme._FillRect(dc, underlineRect, Theme.BGR("Accent"))
                if focused
                    Theme._FrameRect(dc, rect, Theme.BGR("Border"))
            }
            DllCall("SetTextColor", "Ptr", dc, "UInt", Theme.BGR(isActive ? "TextPrimary" : "TextSecondary"))
            DllCall("DrawTextW", "Ptr", dc, "Str", StrGet(labelBuffer, "UTF-16"), "Int", -1,
                "Ptr", rect, "UInt", 0x825) ; center / vertical center / single line / no prefix
        }
    } finally {
        if oldFont
            DllCall("SelectObject", "Ptr", dc, "Ptr", oldFont)
    }
}

; Paint a BS_OWNERDRAW push button from theme tokens: flat SurfaceElevated
; face, Hover hover state, darker Surface when pressed, Border hairline
; frame, Accent frame for keyboard focus and the default button, TextMuted
; text when disabled.
Theme_DrawItem(wParam, lParam) {
    Static ODT_BUTTON := 4          ; not 0: menu=1, listbox=2, combo=3, button=4, static=5
    Static ODS_SELECTED := 0x0001
    Static ODS_DISABLED := 0x0004
    Static ODS_FOCUS := 0x0010
    Static ODS_DEFAULT := 0x0020
    Static ODS_HOTLIGHT := 0x0040
    Static DT_CENTER_VCENTER_SINGLELINE := 0x25

    if (NumGet(lParam, 0, "UInt") != ODT_BUTTON)
        return

    ; DRAWITEMSTRUCT offsets. x64: itemState 16, hwndItem 24, hDC 32,
    ; rcItem 40 (pointers align to 8 after the five UInt header fields).
    ; x86: itemState 16, hwndItem 20, hDC 24, rcItem 28.
    state := NumGet(lParam, 16, "UInt")
    ctrlHwnd := NumGet(lParam, A_PtrSize = 8 ? 24 : 20, "Ptr")
    hDC := NumGet(lParam, A_PtrSize = 8 ? 32 : 24, "Ptr")
    rcOff := A_PtrSize = 8 ? 40 : 28

    ; Diagnostics: how many times each button was painted.
    global Theme_OD_PaintCount
    if !IsSet(Theme_OD_PaintCount)
        Theme_OD_PaintCount := Map()
    Theme_OD_PaintCount[ctrlHwnd] := Theme_OD_PaintCount.Get(ctrlHwnd, 0) + 1

    ctrl := GuiCtrlFromHwnd(ctrlHwnd)
    if !IsObject(ctrl)
        return

    if (state & ODS_DISABLED)
        bg := "SurfaceElevated", text := "TextMuted"
    else if (state & ODS_SELECTED)
        bg := "Surface", text := "TextPrimary"
    else if (state & ODS_HOTLIGHT)
        bg := "Hover", text := "TextPrimary"
    else
        bg := "SurfaceElevated", text := "TextPrimary"
    frame := ((state & ODS_FOCUS) || (state & ODS_DEFAULT)) ? "Accent" : "Border"

    rect := Buffer(16)
    NumPut("Int", NumGet(lParam, rcOff, "Int"), rect, 0)
    NumPut("Int", NumGet(lParam, rcOff + 4, "Int"), rect, 4)
    NumPut("Int", NumGet(lParam, rcOff + 8, "Int"), rect, 8)
    NumPut("Int", NumGet(lParam, rcOff + 12, "Int"), rect, 12)

    Theme._FillRect(hDC, rect, Theme.BGR(bg))
    Theme._FrameRect(hDC, rect, Theme.BGR(frame))

    DllCall("SetBkMode", "Ptr", hDC, "Int", 1)  ; TRANSPARENT
    DllCall("SetTextColor", "Ptr", hDC, "UInt", Theme.BGR(text))
    hFont := DllCall("SendMessage", "Ptr", ctrlHwnd, "UInt", 0x31, "Ptr", 0, "Ptr", 0, "Ptr")  ; WM_GETFONT
    oldFont := 0
    if (hFont)
        oldFont := DllCall("SelectObject", "Ptr", hDC, "Ptr", hFont, "Ptr")
    ; DrawText has no mnemonic support: collapse "&&" to a literal "&" and
    ; strip single "&" prefixes so captions match native buttons.
    label := StrReplace(ctrl.Text, "&&", Chr(1))
    label := StrReplace(label, "&", "")
    label := StrReplace(label, Chr(1), "&")
    DllCall("DrawText", "Ptr", hDC, "WStr", label, "Int", -1, "Ptr", rect, "UInt", DT_CENTER_VCENTER_SINGLELINE)
    if (oldFont)
        DllCall("SelectObject", "Ptr", hDC, "Ptr", oldFont)
    return 1
}


; Enforce the input palette at WM_CTLCOLOREDIT (focused/editable) and
; WM_CTLCOLORSTATIC (read-only/disabled), before AHK's native GUI procedure
; can supply a white system brush. Never intercept labels or other controls.
Theme_InputColorProc(hwnd, msg, wParam, lParam, subclassId, refData) {
    static inputBrush := DllCall("CreateSolidBrush", "UInt", Theme.BGR("Input"), "Ptr")
    if (msg = 0x0133 || msg = 0x0138) && lParam
        && DllCall("GetPropW", "Ptr", lParam, "Str", "UA.Theme.Input", "Ptr") {
        enabled := DllCall("IsWindowEnabled", "Ptr", lParam, "Int")
        DllCall("SetTextColor", "Ptr", wParam, "UInt", Theme.BGR(enabled ? "TextPrimary" : "TextMuted"))
        DllCall("SetBkColor", "Ptr", wParam, "UInt", Theme.BGR("Input"))
        DllCall("SetBkMode", "Ptr", wParam, "Int", 2)
        return inputBrush
    }
    if msg = 0x0082
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hwnd, "Ptr", refData, "UPtr", subclassId)
    return DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "Ptr", wParam, "Ptr", lParam, "Ptr")
}
