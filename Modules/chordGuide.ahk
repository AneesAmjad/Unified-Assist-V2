; Native, non-activating chord guide. The guide only exists while a chord
; session is waiting for follow-up keys. The foreground app retains focus.
UA_Chord_GuideEntries(session) {
    prefix := session["prefix"]
    nextKeys := Map()
    for sequence, entry in session["matches"] {
        if prefix != "" && InStr(sequence, prefix " ") != 1
            continue
        remainder := prefix = "" ? sequence : SubStr(sequence, StrLen(prefix) + 2)
        nextKey := SubStr(remainder, 1, 1)
        if StrLen(remainder) > 1
            nextKeys[nextKey] := nextKeys.Has(nextKey) ? nextKeys[nextKey] + 1 : 1
        else
            nextKeys[nextKey] := entry["Label"]
    }
    return nextKeys
}

UA_Chord_GuideWorkArea(hwnd) {
    monitorHandle := DllCall("MonitorFromWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
    monitorInfo := Buffer(40, 0)
    NumPut("UInt", 40, monitorInfo)
    if monitorHandle && DllCall("GetMonitorInfoW", "Ptr", monitorHandle, "Ptr", monitorInfo, "Int")
        return [NumGet(monitorInfo, 20, "Int"), NumGet(monitorInfo, 24, "Int"),
            NumGet(monitorInfo, 28, "Int"), NumGet(monitorInfo, 32, "Int")]
    MonitorGetWorkArea(MonitorGetPrimary(), &workLeft, &workTop, &workRight, &workBottom)
    return [workLeft, workTop, workRight, workBottom]
}

UA_Chord_CloseGuide(session) {
    previousGuide := session.Get("guide", 0)
    session["guide"] := 0
    if IsObject(previousGuide)
        try previousGuide.Destroy()
    if session.Get("guideFallback", false)
        ToolTip(, , , 19)
    session["guideFallback"] := false
}

; Measure the exact font used by the native Text controls. The calculation
; and the GUI both use pixels, not a mixture of logical units and screen pixels.
UA_Chord_GuideMeasure(hdc, labelText, width := 0) {
    measureRect := Buffer(16, 0)
    if width > 0
        NumPut("Int", width, measureRect, 8)
    flags := 0x400 | 0x800 | (width > 0 ? 0x10 : 0x20) ; CALCRECT | NOPREFIX | WORDBREAK/SINGLELINE
    DllCall("DrawTextW", "Ptr", hdc, "WStr", labelText, "Int", -1, "Ptr", measureRect, "UInt", flags)
    return [NumGet(measureRect, 8, "Int"), NumGet(measureRect, 12, "Int")]
}

UA_Chord_GuideLayout(hdc, entries, work, dpi) {
    scale := dpi / 96
    marginX := Max(8, Round(12 * scale)), marginY := Max(6, Round(10 * scale))
    edge := Max(8, Round(16 * scale)), gap := Max(8, Round(12 * scale))
    keyWidth := Max(20, Round(29 * scale)), rowGap := Max(3, Round(4 * scale))
    lineHeight := Max(Round(18 * scale), UA_Chord_GuideMeasure(hdc, "Ag")[2])
    headerHeight := lineHeight + rowGap * 3, footerHeight := lineHeight + rowGap * 2
    maxWidth := Max(1, work[3] - work[1] - 2 * edge - 8)
    maxHeight := Max(1, work[4] - work[2] - 2 * edge - 8)
    maxLabelWidth := 0
    for entry in entries
        maxLabelWidth := Max(maxLabelWidth, UA_Chord_GuideMeasure(hdc, entry["label"])[1])
    preferredWidth := Max(Round(290 * scale), keyWidth + maxLabelWidth + gap)
    ; Try additional columns only when required to keep the guide on screen.
    columns := entries.Length > 12 ? 2 : 1
    maxColumns := Max(1, Min(4, entries.Length, Floor((maxWidth - 2 * marginX) / Max(1, Round(150 * scale)))))
    columns := Min(columns, maxColumns)
    loop {
        rowCount := Ceil(entries.Length / columns)
        columnWidth := Max(keyWidth + 1, Min(preferredWidth,
            Floor((maxWidth - 2 * marginX - (columns - 1) * gap) / columns)))
        labelWidth := Max(1, columnWidth - keyWidth)
        rowHeights := []
        Loop rowCount
            rowHeights.Push(lineHeight + rowGap)
        for entryIndex, entry in entries {
            rowIndex := Mod(entryIndex - 1, rowCount) + 1
            measuredHeight := UA_Chord_GuideMeasure(hdc, entry["label"], labelWidth)[2]
            rowHeights[rowIndex] := Max(rowHeights[rowIndex], measuredHeight + rowGap)
        }
        bodyHeight := 0
        for rowHeight in rowHeights
            bodyHeight += rowHeight
        clientHeight := 2 * marginY + headerHeight + bodyHeight + footerHeight
        if clientHeight <= maxHeight || columns >= maxColumns
            break
        columns++
    }
    ; In unusually small work areas, prioritize staying inside the monitor.
    ; Ordinary labels wrap; only exceptionally long labels may be shortened
    ; by the native ellipsis style in this constrained fallback.
    constrained := clientHeight > maxHeight
    if constrained {
        maxRowHeight := Max(1, Floor((maxHeight - 2 * marginY - headerHeight - footerHeight) / rowCount))
        bodyHeight := 0
        for rowIndex, rowHeight in rowHeights {
            rowHeights[rowIndex] := Min(rowHeight, maxRowHeight)
            bodyHeight += rowHeights[rowIndex]
        }
    }
    clientWidth := Min(maxWidth, 2 * marginX + columns * columnWidth + (columns - 1) * gap)
    clientHeight := Min(maxHeight, 2 * marginY + headerHeight + bodyHeight + footerHeight)
    return Map("marginX", marginX, "marginY", marginY, "edge", edge, "gap", gap,
        "keyWidth", keyWidth, "rowGap", rowGap, "lineHeight", lineHeight,
        "headerHeight", headerHeight, "footerHeight", footerHeight, "columns", columns,
        "rowCount", rowCount, "columnWidth", columnWidth, "labelWidth", labelWidth,
        "rowHeights", rowHeights, "width", clientWidth, "height", clientHeight,
        "constrained", constrained)
}

UA_Chord_GuidePosition(work, width, height, edge) {
    return [Max(work[1], work[3] - width - edge), Max(work[2], work[4] - height - edge)]
}

UA_Chord_ShowGuide(session) {
    global UA_Chord_Session
    if !IsObject(UA_Chord_Session) || ObjPtr(UA_Chord_Session) != ObjPtr(session) || !UA_Chord_TargetActive(session)
        return
    nextKeys := UA_Chord_GuideEntries(session)
    if !nextKeys.Count
        return
    heading := "Unified Assist chords" (session["prefix"] = "" ? "" : "  >  " session["prefix"])
    UA_Chord_CloseGuide(session)
    guideWindow := 0
    try {
        ; WS_EX_NOACTIVATE + WS_EX_TRANSPARENT: keyboard-driven, never
        ; activates or accepts mouse input. Show NA also preserves focus.
        guideWindow := Gui("+AlwaysOnTop -Caption +ToolWindow +Border -DPIScale +E0x08000020", "Unified Assist chord guide")
        session["guide"] := guideWindow
        work := UA_Chord_GuideWorkArea(session["hwnd"])
        ; Create on the target monitor before measuring its font. Keep all
        ; positioning and sizing in the same Win32 coordinate space.
        DllCall("SetWindowPos", "Ptr", guideWindow.Hwnd, "Ptr", 0, "Int", work[1], "Int", work[2],
            "Int", 0, "Int", 0, "UInt", 0x15)
        Theme.ApplyWindow(guideWindow)
        guideWindow.BackColor := Theme.Get("SurfaceElevated")
        guideWindow.MarginX := 0, guideWindow.MarginY := 0
        guideDpi := A_ScreenDPI
        try guideDpi := DllCall("GetDpiForWindow", "Ptr", guideWindow.Hwnd, "UInt")
        if !guideDpi
            guideDpi := A_ScreenDPI
        entries := []
        for nextKey, description in nextKeys
            entries.Push(Map("key", nextKey, "label", IsInteger(description) ? description " actions >" : description))
        guideWindow.SetFont("s10 Norm c" Theme.Get("TextPrimary"), "Segoe UI")
        probe := guideWindow.AddText("x0 y0 w1 h1 Hidden", "")
        hdc := DllCall("GetDC", "Ptr", probe.Hwnd, "Ptr")
        if !hdc
            throw Error("Unable to measure chord guide font.")
        oldFont := 0
        try {
            fontHandle := SendMessage(0x31, 0, 0, probe.Hwnd) ; WM_GETFONT
            if fontHandle
                oldFont := DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", fontHandle, "Ptr")
            layout := UA_Chord_GuideLayout(hdc, entries, work, guideDpi)
        } finally {
            if oldFont && oldFont != -1
                DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", oldFont)
            DllCall("ReleaseDC", "Ptr", probe.Hwnd, "Ptr", hdc)
        }
        marginX := layout["marginX"], marginY := layout["marginY"]
        textWidth := Max(1, layout["width"] - 2 * marginX)
        guideWindow.SetFont("s10 Bold c" Theme.Get("TextPrimary"), "Segoe UI")
        guideWindow.AddText("x" marginX " y" marginY " w" textWidth " h" layout["lineHeight"] " +0x80", heading)
        rowOffsets := [], currentY := marginY + layout["headerHeight"]
        for rowHeight in layout["rowHeights"] {
            rowOffsets.Push(currentY)
            currentY += rowHeight
        }
        for entryIndex, entry in entries {
            columnIndex := Floor((entryIndex - 1) / layout["rowCount"])
            rowIndex := Mod(entryIndex - 1, layout["rowCount"]) + 1
            rowX := marginX + columnIndex * (layout["columnWidth"] + layout["gap"])
            rowY := rowOffsets[rowIndex]
            controlHeight := Max(1, layout["rowHeights"][rowIndex] - layout["rowGap"])
            guideWindow.SetFont("s10 Bold c" Theme.Get("Accent"))
            guideWindow.AddText("x" rowX " y" rowY " w" layout["keyWidth"] " h" controlHeight, entry["key"])
            guideWindow.SetFont("s10 Norm c" Theme.Get("TextPrimary"))
            guideWindow.AddText("x" (rowX + layout["keyWidth"]) " y" rowY " w" layout["labelWidth"] " h" controlHeight
                " +0x80" (layout["constrained"] ? " +0x4000" : ""), entry["label"])
        }
        guideWindow.SetFont("s9 c" Theme.Get("TextSecondary"))
        guideWindow.AddText("x" marginX " y" (currentY + layout["rowGap"]) " w" textWidth " h" layout["lineHeight"], "Esc to cancel")
        guideWindow.Show("Hide w" layout["width"] " h" layout["height"])
        windowRect := Buffer(16, 0)
        if !DllCall("GetWindowRect", "Ptr", guideWindow.Hwnd, "Ptr", windowRect)
            throw Error("Unable to position chord guide.")
        guideW := NumGet(windowRect, 8, "Int") - NumGet(windowRect, 0, "Int")
        guideH := NumGet(windowRect, 12, "Int") - NumGet(windowRect, 4, "Int")
        position := UA_Chord_GuidePosition(work, guideW, guideH, layout["edge"])
        if !IsObject(UA_Chord_Session) || ObjPtr(UA_Chord_Session) != ObjPtr(session) || !UA_Chord_TargetActive(session) {
            UA_Chord_CloseGuide(session)
            return
        }
        ; SWP_SHOWWINDOW | SWP_NOACTIVATE | SWP_NOZORDER | SWP_NOSIZE.
        if !DllCall("SetWindowPos", "Ptr", guideWindow.Hwnd, "Ptr", 0, "Int", position[1], "Int", position[2],
            "Int", 0, "Int", 0, "UInt", 0x55)
            throw Error("Unable to show chord guide.")
        session["shown"] := true
    } catch as err {
        UA_Chord_CloseGuide(session)
        if !IsObject(UA_Chord_Session) || ObjPtr(UA_Chord_Session) != ObjPtr(session) || !UA_Chord_TargetActive(session)
            return
        ; A cosmetic guide failure must not break shortcut dispatch.
        guideText := heading . Chr(10)
        for nextKey, description in nextKeys
            guideText .= nextKey "   " (IsInteger(description) ? description " actions >" : description) Chr(10)
        ToolTip(guideText "Esc cancels", , , 19)
        session["guideFallback"] := true
        session["shown"] := true
        UA_Diag_Record("Settings", "Show chord guide", err)
    }
}

