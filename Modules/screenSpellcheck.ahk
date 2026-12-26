; On-demand screen spelling review. Reuses GDI+ capture, Windows OCR
; and nativeSpellcheck. Scanning never changes the clipboard or document;
; only an explicit copy of a suggested correction updates the clipboard.
global UA_SS_Busy := false
global UA_SS_ResultGui := 0

UA_SS_Notify(message, duration := 3500) {
    ToolTip(message,,, 20)
    SetTimer(UA_SS_ClearTip, -duration)
}

UA_SS_ClearTip(*) => ToolTip(,,, 20)

UA_SS_CloseResult(*) {
    global UA_SS_ResultGui
    if IsObject(UA_SS_ResultGui) {
        try UA_SS_ResultGui.Destroy()
        UA_SS_ResultGui := 0
    }
    return true
}

UA_SS_Cursor() {
    ssPoint := Buffer(8, 0)
    if !DllCall("user32\GetCursorPos", "Ptr", ssPoint, "Int")
        throw OSError()
    return [NumGet(ssPoint, 0, "Int"), NumGet(ssPoint, 4, "Int")]
}

UA_SS_Rect(startPoint, endPoint) {
    return Map("left", Min(startPoint[1], endPoint[1]), "top", Min(startPoint[2], endPoint[2]),
        "right", Max(startPoint[1], endPoint[1]), "bottom", Max(startPoint[2], endPoint[2]))
}

; Draw a lightweight selection overlay in virtual desktop coordinates.
; The selected pixels are captured only after the overlay is destroyed.
UA_SS_SelectRegion() {
    ssLeft := SysGet(76), ssTop := SysGet(77), ssWidth := SysGet(78), ssHeight := SysGet(79)
    if ssWidth < 1 || ssHeight < 1
        throw Error("The virtual desktop is unavailable.")
    ssOverlay := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale", "Screen spelling selection")
    ssOverlay.BackColor := "000000"
    ssEdges := []
    Loop 4
        ssEdges.Push(ssOverlay.AddText("x0 y0 w1 h1 BackgroundWhite Hidden"))
    try {
        ssOverlay.Show("x" ssLeft " y" ssTop " w" ssWidth " h" ssHeight)
        WinSetTransparent(65, "ahk_id " ssOverlay.Hwnd)
        UA_SS_Notify("Drag over the text to check spelling. Esc or right-click cancels.", 6000)
        ssDeadline := A_TickCount + 30000
        ; Launching through a mouse action must not begin a drag prematurely.
        while GetKeyState("LButton", "P") {
            if UA_SS_CancelSelection(ssDeadline)
                return 0
            Sleep(15)
        }
        while !GetKeyState("LButton", "P") {
            if UA_SS_CancelSelection(ssDeadline)
                return 0
            Sleep(12)
        }
        ssStart := UA_SS_Cursor()
        UA_SS_ClearTip()
        while GetKeyState("LButton", "P") {
            if UA_SS_CancelSelection(ssDeadline)
                return 0
            ssRegion := UA_SS_Rect(ssStart, UA_SS_Cursor())
            ssX := ssRegion["left"] - ssLeft, ssY := ssRegion["top"] - ssTop
            ssW := Max(2, ssRegion["right"] - ssRegion["left"]), ssH := Max(2, ssRegion["bottom"] - ssRegion["top"])
            ssEdges[1].Move(ssX, ssY, ssW, 2)
            ssEdges[2].Move(ssX, ssY + ssH - 2, ssW, 2)
            ssEdges[3].Move(ssX, ssY, 2, ssH)
            ssEdges[4].Move(ssX + ssW - 2, ssY, 2, ssH)
            for ssEdge in ssEdges
                ssEdge.Visible := true
            Sleep(15)
        }
        if UA_SS_CancelSelection(ssDeadline)
            return 0
        ssRegion := UA_SS_Rect(ssStart, UA_SS_Cursor())
        ssRegion["left"] := Max(ssLeft, ssRegion["left"])
        ssRegion["top"] := Max(ssTop, ssRegion["top"])
        ssRegion["right"] := Min(ssLeft + ssWidth, ssRegion["right"])
        ssRegion["bottom"] := Min(ssTop + ssHeight, ssRegion["bottom"])
        if ssRegion["right"] - ssRegion["left"] < 12 || ssRegion["bottom"] - ssRegion["top"] < 12
            return 0
        return ssRegion
    } finally {
        UA_SS_ClearTip()
        try ssOverlay.Destroy()
        ; Let the compositor remove the selection layer before BitBlt.
        try DllCall("dwmapi\DwmFlush")
        Sleep(50)
    }
}

UA_SS_CancelSelection(deadline) {
    return A_TickCount >= deadline || GetKeyState("Escape", "P") || GetKeyState("RButton", "P")
}

UA_SS_Capture(region, imagePath) {
    ssW := region["right"] - region["left"], ssH := region["bottom"] - region["top"]
    if ssW * ssH > 24000000
        throw Error("Select a smaller region for a reliable spelling scan.")
    ssToken := Gdip_Startup(), ssBitmap := 0
    if !ssToken
        throw Error("Could not initialize screenshot capture.")
    try {
        ssBitmap := Gdip_BitmapFromScreen(region["left"] "|" region["top"] "|" ssW "|" ssH, 0x40CC0020)
        if ssBitmap <= 0
            throw Error("Could not capture the selected area.")
        if Gdip_SaveBitmapToFile(ssBitmap, imagePath) != 0
            throw Error("Could not prepare the selected screenshot.")
    } finally {
        if ssBitmap > 0
            Gdip_DisposeImage(ssBitmap)
        Gdip_Shutdown(ssToken)
    }
}

; Mask obvious non-prose spans with equally long spaces to keep the native
; spell-checker's UTF-16 offsets valid. Do not discard capitalized words,
; contractions, hyphenated words or arbitrary unfamiliar product names.
UA_SS_MaskNonProse(value) {
    ssPattern := "i)(?:https?://|www\.)[^\s]+|[\w.+%-]+@[\w.-]+\.[a-z]{2,}|(?<![\w])(?:[A-Z]+\d+[A-Z0-9]*|\d+[A-Z]+)(?![\w])"
    ssOutput := "", ssPos := 1
    while (ssFound := RegExMatch(value, ssPattern, &ssMatch, ssPos)) {
        ssOutput .= SubStr(value, ssPos, ssFound - ssPos)
        Loop ssMatch.Len(0)
            ssOutput .= " "
        ssPos := ssFound + ssMatch.Len(0)
    }
    return ssOutput SubStr(value, ssPos)
}

UA_SS_LineForOffset(lines, offset) {
    for ssIndex, ssLine in lines
        if offset >= ssLine["start"] && offset < ssLine["start"] + StrLen(ssLine["text"])
            return ssIndex
    return 0
}

UA_SS_IssueOverlaps(issues, startAt, length) {
    for ssIssue in issues
        if ssIssue["start"] < startAt + length && startAt < ssIssue["start"] + ssIssue["length"]
            return true
    return false
}

; Add bounded, dictionary-checked hypotheses. A valid dictionary compound
; is not proof that OCR spacing was wrong; report it as possible spacing.
UA_SS_AddProbe(probes, candidate, source, lineNo, kind, issueIndex := 0) {
    if probes.Length >= 96
        return
    probes.Push(Map("candidate", candidate, "source", source, "line", lineNo,
        "kind", kind, "issueIndex", issueIndex))
}

UA_SS_SpacingProbes(lines, issues, angle) {
    ssProbes := []
    ; Words recognized as one token: try plausible two-word divisions.
    for ssIndex, ssIssue in issues {
        ssWord := ssIssue["word"]
        if !RegExMatch(ssWord, "i)^[a-z]{7,28}$")
            continue
        ssNativeSplit := false
        for ssSuggestion in ssIssue["options"] {
            if InStr(ssSuggestion, " ") && StrLower(StrReplace(ssSuggestion, " ")) = StrLower(ssWord) {
                ssNativeSplit := true
                break
            }
        }
        if ssNativeSplit
            continue
        ssLineNo := UA_SS_LineForOffset(lines, ssIssue["start"])
        Loop StrLen(ssWord) - 5 {
            ssCut := A_Index + 2
            UA_SS_AddProbe(ssProbes, SubStr(ssWord, 1, ssCut) " " SubStr(ssWord, ssCut + 1),
                ssWord, ssLineNo, "split", ssIndex)
        }
        if ssProbes.Length >= 72
            break
    }
    ; Never join words across rows, columns, punctuation, or a large visual
    ; gap. Only inspect tight same-line neighbors with an existing error.
    if Abs(angle) > 3
        return ssProbes
    for ssLineNo, ssLine in lines {
        ssPrevious := 0, ssSearchAt := 1
        for ssWordBox in ssLine["words"] {
            ssWord := ssWordBox["text"]
            ssFound := InStr(ssLine["text"], ssWord, true, ssSearchAt)
            if !ssFound {
                ssPrevious := 0
                continue
            }
            ssStart := ssLine["start"] + ssFound - 1
            if IsObject(ssPrevious) && RegExMatch(ssPrevious["text"], "i)^[a-z]+$")
                && RegExMatch(ssWord, "i)^[a-z]+$") {
                ssGap := ssWordBox["x"] - ssPrevious["right"]
                ssHeight := Min(ssWordBox["h"], ssPrevious["h"])
                ssBetween := SubStr(ssLine["text"], ssPrevious["end"], ssFound - ssPrevious["end"])
                ssJoined := ssPrevious["text"] ssWord
                if ssHeight > 0 && StrLen(ssJoined) >= 5 && StrLen(ssJoined) <= 36
                    && ssGap >= -0.15 * ssHeight && ssGap <= 0.22 * ssHeight
                    && Abs(ssWordBox["y"] - ssPrevious["y"]) <= 0.35 * ssHeight
                    && RegExMatch(ssBetween, "^\s+$")
                    && UA_SS_IssueOverlaps(issues, ssPrevious["start"], ssStart + StrLen(ssWord) - ssPrevious["start"])
                    UA_SS_AddProbe(ssProbes, ssJoined, ssPrevious["text"] " " ssWord, ssLineNo, "join")
            }
            ssSearchAt := ssFound + StrLen(ssWord)
            ssPrevious := Map("text", ssWord, "right", ssWordBox["x"] + ssWordBox["w"],
                "h", ssWordBox["h"], "y", ssWordBox["y"], "start", ssStart, "end", ssSearchAt)
            if ssProbes.Length >= 96
                return ssProbes
        }
    }
    return ssProbes
}

UA_SS_Review(ocrData) {
    ssText := "", ssLines := [], ssWordCount := 0
    for ssLine in ocrData["lines"] {
        ssLineText := ssLine["text"]
        if Trim(ssLineText) = ""
            continue
        ssLines.Push(Map("text", ssLineText, "start", StrLen(ssText), "words", ssLine["words"]))
        ssText .= ssLineText Chr(10)
        ssWordCount += ssLine["words"].Length
    }
    if StrLen(ssText) > 16000
        throw Error("Too much text for a quick scan. Select a smaller region.")
    ssScanText := UA_SS_MaskNonProse(ssText)
    if !RegExMatch(ssScanText, "[A-Za-z]")
        return Map("rows", [], "words", ssWordCount, "checked", false, "limited", false)
    ssLanguage := ocrData["language"]
    ssIssues := UA_SC_ReadErrors(ssScanText, ssLanguage, 81)
    ssLimited := ssIssues.Length >= 81
    if ssLimited
        ssIssues.Pop()
    ssRows := [], ssByKey := Map(), ssByKey.CaseSense := false
    for ssIssue in ssIssues {
        ssLineNo := UA_SS_LineForOffset(ssLines, ssIssue["start"])
        ssWord := SubStr(ssText, ssIssue["start"] + 1, ssIssue["length"])
        ssSuggestionText := "", ssKind := "Spelling", ssCopyOptions := []
        for ssSuggestion in ssIssue["options"] {
            if ssSuggestion != "" && !UA_SC_Has(ssCopyOptions, ssSuggestion)
                ssCopyOptions.Push(ssSuggestion)
            if ssSuggestion = "" {
                ssKind := "Possible repetition"
                ssSuggestion := "Remove repeated word"
            } else if InStr(ssSuggestion, " ") && StrLower(StrReplace(ssSuggestion, " ")) = StrLower(ssWord)
                ssKind := "Possible spacing"
            ssSuggestionText .= (ssSuggestionText = "" ? "" : ", ") ssSuggestion
        }
        UA_SS_AddResult(ssRows, ssByKey, ssWord, ssSuggestionText, ssKind, ssLineNo, ssCopyOptions)
    }
    ssAngle := ocrData.Get("angle", 0)
    if !IsNumber(ssAngle)
        ssAngle := 0
    ssProbes := UA_SS_SpacingProbes(ssLines, ssIssues, ssAngle)
    if ssProbes.Length {
        ssProbeText := ""
        for ssProbe in ssProbes {
            ssProbe["start"] := StrLen(ssProbeText)
            ssProbeText .= ssProbe["candidate"] Chr(10)
        }
        ; Batch dictionary checks rather than creating a checker per word.
        ssProbeErrors := UA_SC_ReadErrors(ssProbeText, ssLanguage, 512, false)
        ssValidSplits := Map(), ssValidJoins := []
        if ssProbeErrors.Length < 512 {
            for ssProbe in ssProbes {
                if UA_SS_IssueOverlaps(ssProbeErrors, ssProbe["start"], StrLen(ssProbe["candidate"]))
                    continue
                if ssProbe["kind"] = "join"
                    ssValidJoins.Push(ssProbe)
                else {
                    ssIssueIndex := ssProbe["issueIndex"]
                    if !ssValidSplits.Has(ssIssueIndex)
                        ssValidSplits[ssIssueIndex] := []
                    ssValidSplits[ssIssueIndex].Push(ssProbe)
                }
            }
            ; Ambiguous splits are not presented as definitive corrections.
            for ssIssueIndex, ssChoices in ssValidSplits {
                if ssChoices.Length = 1 {
                    ssProbe := ssChoices[1]
                    UA_SS_AddResult(ssRows, ssByKey, ssProbe["source"], ssProbe["candidate"], "Possible spacing", ssProbe["line"], [ssProbe["candidate"]])
                }
            }
            for ssProbe in ssValidJoins
                UA_SS_AddResult(ssRows, ssByKey, ssProbe["source"], ssProbe["candidate"], "Possible spacing", ssProbe["line"], [ssProbe["candidate"]])
        }
    }
    return Map("rows", ssRows, "words", ssWordCount, "checked", true, "limited", ssLimited)
}

UA_SS_AddResult(rows, byKey, sourceWord, suggestions, kind, lineNo, copyOptions) {
    ssKey := sourceWord Chr(31) suggestions Chr(31) kind
    if byKey.Has(ssKey) {
        ssRow := byKey[ssKey]
        ssRow["count"]++
        if lineNo && !ssRow["lines"].Has(lineNo)
            ssRow["lines"][lineNo] := true
        return
    }
    ssRow := Map("word", sourceWord, "suggestions", suggestions != "" ? suggestions : "Review manually",
        "kind", kind, "count", 1, "lines", Map(), "copyOptions", copyOptions)
    if lineNo
        ssRow["lines"][lineNo] := true
    rows.Push(ssRow)
    byKey[ssKey] := ssRow
}

; Copy only an actual correction, never the display text or a placeholder.
; A single candidate is copied immediately; multiple candidates use the
; shared native popup so the user can choose the exact spelling.
UA_SS_CopySuggestion(rows, listCtrl, rowNumber, *) {
    if rowNumber < 1 || rowNumber > rows.Length
        return
    ssChoices := rows[rowNumber]["copyOptions"]
    if !ssChoices.Length {
        UA_SS_Notify("No copyable suggestion for this issue.", 2000)
        return
    }
    try {
        ssChoice := 1
        if ssChoices.Length > 1 {
            ssLabels := []
            for ssCandidate in ssChoices
                ssLabels.Push(StrReplace(ssCandidate, "&", "&&"))
            ssChoice := UA_Popup_Choose(ssLabels)
        }
        if ssChoice < 1 || ssChoice > ssChoices.Length
            return
        A_Clipboard := ssChoices[ssChoice]
        UA_SS_Notify("Copied: " ssChoices[ssChoice], 1600)
    } catch as ssCopyErr {
        UA_Diag_Record("Text Actions", "Copy screen spelling suggestion", ssCopyErr)
        UA_SS_Notify("Could not copy the suggestion.", 2500)
    }
}

; Compact, modeless read-only results. No original-text editor or Apply action.
UA_SS_ShowResult(report, region, language, scaledDown) {
    global UA_SS_ResultGui
    if !report["checked"] {
        UA_SS_Notify("No checkable English text found. Select clearer text.", 4500)
        return
    }
    if !report["rows"].Length {
        UA_SS_Notify("Screen spelling: no issues detected in " report["words"] " OCR words."
            . (scaledDown ? Chr(10) "Large image reduced; rescan small print if needed." : ""), 4500)
        return
    }
    ssGui := Gui("+AlwaysOnTop +Caption +SysMenu -MinimizeBox -MaximizeBox", "Screen spelling")
    UA_SS_ResultGui := ssGui
    Theme.ApplyWindow(ssGui)
    ssGui.MarginX := 10, ssGui.MarginY := 8
    ssGui.SetFont("s9", "Segoe UI")
    ssGui.AddText("w570", report["rows"].Length " possible issues | " report["words"] " OCR words | " language)
    ssList := ssGui.AddListView("w570 r" Min(8, Max(3, report["rows"].Length)), ["Detected", "Suggestion", "Type", "Line / count"])
    for ssRow in report["rows"] {
        ssLineText := ""
        for ssLineNo in ssRow["lines"]
            ssLineText .= (ssLineText = "" ? "" : ",") ssLineNo
        ssList.Add("", ssRow["word"], ssRow["suggestions"], ssRow["kind"], ssLineText " / " ssRow["count"])
    }
    ssList.ModifyCol(1, 125)
    ssList.ModifyCol(2, 225)
    ssList.ModifyCol(3, 122)
    ssList.ModifyCol(4, 90)
    ssList.OnEvent("DoubleClick", UA_SS_CopySuggestion.Bind(report["rows"]))
    ssList.OnEvent("ContextMenu", UA_SS_CopySuggestion.Bind(report["rows"]))
    ssFooter := "Double-click a row to copy a suggestion. Verify against the screenshot."
    if report["limited"]
        ssFooter .= " More issues exist; scan a smaller area."
    if scaledDown
        ssFooter .= " Large image reduced; rescan small print."
    ssGui.AddText("w570", ssFooter)
    ssGui.OnEvent("Close", UA_SS_CloseResult)
    ssGui.OnEvent("Escape", UA_SS_CloseResult)
    ssGui.Show("Hide AutoSize")
    ssWindowRect := UA_FL_WindowRect(ssGui.Hwnd)
    ssArea := UA_FL_MonitorRect(UA_FL_MonitorFromPoint(region["left"], region["top"]), true)
    if IsObject(ssWindowRect) && IsObject(ssArea) {
        ssW := ssWindowRect["right"] - ssWindowRect["left"]
        ssH := ssWindowRect["bottom"] - ssWindowRect["top"]
        ssX := Max(ssArea["left"], Min(region["left"], ssArea["right"] - ssW))
        ssY := region["bottom"] + 8
        if ssY + ssH > ssArea["bottom"]
            ssY := Max(ssArea["top"], region["top"] - ssH - 8)
        ssGui.Show("NA x" ssX " y" ssY)
    } else
        ssGui.Show("NA")
    Theme.ApplyControls(ssGui)
}

UA_SS_Start(*) {
    global UA_SS_Busy
    if UA_SS_Busy || !UA_ModuleEnabled("Text Actions")
        return false
    UA_SS_Busy := true
    ssWorkDir := "", ssPid := 0
    try {
        UA_SS_CloseResult()
        ssRegion := UA_SS_SelectRegion()
        if !IsObject(ssRegion)
            return false
        ssWorkDir := A_Temp "\UA-ScreenSpell-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" Random(100000, 999999)
        DirCreate(ssWorkDir)
        UA_SS_Capture(ssRegion, ssWorkDir "\capture.png")
        UA_SS_Notify("Scanning screen spelling...", 12000)
        Run(UA_PS_WorkerCommand("screenocr", ssWorkDir), , "Hide", &ssPid)
        ssDeadline := A_TickCount + 18000
        while ProcessExist(ssPid) {
            if A_TickCount >= ssDeadline || GetKeyState("Escape", "P") {
                try ProcessClose(ssPid)
                throw Error("Screen OCR was cancelled or timed out.")
            }
            Sleep(40)
        }
        ssPid := 0
        ssResponsePath := ssWorkDir "\ocr.json"
        if !FileExist(ssResponsePath)
            throw Error("Windows OCR did not respond. Check the trusted PowerShell worker policy.")
        ssOcrData := Json.parse(FileRead(ssResponsePath, "UTF-8"), false, true)
        if !(ssOcrData is Map) || !ssOcrData.Get("ok", false)
            throw Error(ssOcrData is Map ? ssOcrData.Get("error", "Windows OCR failed.") : "Invalid OCR response.")
        ; Delete screenshot and OCR data before displaying any results.
        DirDelete(ssWorkDir, true)
        ssWorkDir := ""
        ssReport := UA_SS_Review(ssOcrData)
        UA_SS_ClearTip()
        UA_SS_ShowResult(ssReport, ssRegion, ssOcrData["language"], ssOcrData.Get("scale", 1) < 1)
        return true
    } catch as ssErr {
        UA_SS_Notify("Screen spelling: " ssErr.Message, 5500)
        return false
    } finally {
        if ssPid
            try ProcessClose(ssPid)
        if ssWorkDir != ""
            try DirDelete(ssWorkDir, true)
        UA_SS_Busy := false
    }
}
