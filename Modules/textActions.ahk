; Text Actions — explicit transformations of selected text.
; Uses Quick Capture's clipboard-preserving reader; no background key capture.

UA_TX_GetSelectedText(hwnd := 0, maxChars := 0) {
    if !hwnd
        hwnd := WinExist("A")
    if !hwnd || !WinActive("ahk_id " hwnd)
        return ""
    try {
        if UA_TS_PasswordField(hwnd)
            return ""
        ; Standard edit controls can read their actual selection without Copy.
        txFocus := UA_TS_Focus(hwnd)
        if txFocus {
            try {
                txClass := StrLower(WinGetClass("ahk_id " txFocus))
                if txClass = "edit" || InStr(txClass, "richedit") {
                    txSelected := EditGetSelectedText(txFocus)
                    if maxChars > 0
                        txSelected := SubStr(txSelected, 1, maxChars)
                    return txSelected
                }
            }
        }
        ; Browser/Electron/custom editors still need their own Copy command.
        ; Give asynchronous clipboard providers time to respond.
        for txModifier in ["LWin", "RWin", "Ctrl", "Alt", "Shift"]
            if GetKeyState(txModifier, "P") && !KeyWait(txModifier, "T0.5")
                return ""
        return UA_QC_ReadSelectedText(Map("hwnd", hwnd, "pid", WinGetPID("ahk_id " hwnd)), maxChars, 0.65)
    } catch as err {
        UA_Diag_Record("Text Actions", "Read selected text", err)
        return ""
    }
}

UA_TX_Run(mode, hwnd := 0) {
    if !UA_ModuleEnabled("Text Actions")
        return false
    try {
        if !hwnd
            hwnd := WinExist("A")
        selected := UA_TX_GetSelectedText(hwnd)
        if selected = ""
            return UA_Item_Notify("Select some text first.")
        if StrLen(selected) > 16000
            return UA_Item_Notify("Selection is too large to replace safely (16,000 characters maximum).")
        replacement := UA_TX_Transform(mode, selected)
        ; AutoHotkey '=' ignores letter case; exact comparison is required here.
        if replacement == selected
            return UA_Item_Notify("No changes needed.")
        if !WinActive("ahk_id " hwnd) || UA_TS_PasswordField(hwnd)
            return false
        ; Unicode SendText replaces the current selection without changing the
        ; user's clipboard. Undo remains the responsibility of the target app.
        SendText(replacement)
        return true
    } catch as err {
        UA_Diag_Record("Text Actions", "Transform " mode, err)
        return UA_Item_Notify("Text action failed: " err.Message)
    }
}

UA_TX_Transform(mode, text) {
    normalized := StrReplace(StrReplace(text, "`r`n", "`n"), "`r", "`n")
    switch mode {
        case "upper":
            return StrUpper(text)
        case "lower":
            return StrLower(text)
        case "title":
            return StrTitle(text)
        case "sentence":
            return UA_TX_SentenceCase(text)
        case "whitespace":
            normalized := RegExReplace(normalized, "[ `t]+", " ")
            normalized := RegExReplace(normalized, "m)^ +", "")
            normalized := RegExReplace(normalized, "m) +$", "")
            return Trim(normalized, " `t`n")
        case "markdown_inline":
            tick := Chr(96)
            fence := InStr(text, tick) ? tick tick : tick
            return fence text fence
        case "markdown_code":
            tick := Chr(96), fence := tick tick tick
            while InStr(text, fence)
                fence .= tick
            return fence "`n" Trim(normalized, "`n") "`n" fence
        case "markdown_list":
            result := ""
            for line in StrSplit(normalized, "`n") {
                line := Trim(line, " `t")
                if line = ""
                    continue
                line := RegExReplace(line, "^[-*]\s+", "")
                result .= (result = "" ? "" : "`n") "- " line
            }
            return result
        case "saved_corrections":
            return UA_TX_ApplySavedCorrections(text)
        default:
            throw ValueError("Unknown Text Action: " mode)
    }
}

UA_TX_SentenceCase(text) {
    txResult := StrLower(text), txPos := 1
    while RegExMatch(txResult, "(?:^|[.!?]\s+|\R)\s*[\p{Ps}\p{Pi}\x22\x27]*(\p{L})", &txMatch, txPos) {
        txStart := txMatch.Pos(1), txLength := txMatch.Len(1)
        txUpper := StrUpper(txMatch[1])
        txResult := SubStr(txResult, 1, txStart - 1) txUpper SubStr(txResult, txStart + txLength)
        txPos := txStart + StrLen(txUpper)
    }
    return txResult
}

; Uses only approved, enabled, app-eligible corrections already in Text
; Assistance. This is not a spellchecker and never guesses unknown words.
UA_TX_ApplySavedCorrections(text) {
    global UA_TS_Entries
    if !UA_ModuleEnabled("Text Snippets")
        return text
    UA_TS_Init()
    replacements := Map()
    for entry in UA_TS_Entries {
        if entry["kind"] != "correction" || !entry["enabled"]
            continue
        if !RegExMatch(entry["trigger"], "^\p{L}+$") || !UA_TS_Active(entry["id"])
            continue
        replacements[StrLower(entry["trigger"])] := entry["text"]
    }
    if !replacements.Count
        return text
    result := "", position := 1
    while RegExMatch(text, "\p{L}+", &match, position) {
        word := match[0], start := match.Pos(0)
        result .= SubStr(text, position, start - position)
        correction := replacements.Get(StrLower(word), word)
        if !(correction == word) {
            if StrUpper(word) == word
                correction := StrUpper(correction)
            else if SubStr(word, 1, 1) == StrUpper(SubStr(word, 1, 1))
                correction := UA_TS_ApplyCase(correction, "title")
        }
        result .= correction
        position := start + StrLen(word)
    }
    return result SubStr(text, position)
}

; One optional configurable hotkey can expose all Text Actions without adding
; eight global shortcuts. Existing Action Palette actions stay available.
UA_TX_ShowMenu(hwnd := 0, *) {
    if !UA_ModuleEnabled("Text Actions")
        return false
    if !hwnd
        hwnd := WinExist("A")
    if !hwnd || !WinExist("ahk_id " hwnd)
        return UA_Item_Notify("Select text in an application first.")
    if UA_TS_PasswordField(hwnd)
        return false
    sourcePid := WinGetPID("ahk_id " hwnd)
    txFocus := UA_TS_Focus(hwnd)
    txLabels := ["UPPERCASE", "lowercase", "Title Case", "Sentence case", "Clean whitespace",
        "Markdown inline code", "Markdown code block", "Markdown bullet list", "Apply saved typo corrections",
        "", "Check spelling (Windows)", "Check screen spelling (OCR)"]
    txModes := ["upper", "lower", "title", "sentence", "whitespace", "markdown_inline",
        "markdown_code", "markdown_list", "saved_corrections", "", "spellcheck", "screen_spellcheck"]
    if UA_ModuleEnabled("Text Cleanup") {
        txLabels.Push("Text Cleanup...")
        txModes.Push("cleanup")
    }
    try {
        txChoice := UA_Popup_Choose(txLabels)
        if txChoice > 0 && txChoice <= txModes.Length && txModes[txChoice] != ""
            return UA_TX_MenuChoose(txModes[txChoice], hwnd, sourcePid, txFocus)
    } catch as err {
        UA_Diag_Record("Text Actions", "Open menu", err)
        return UA_Item_Notify("Text actions menu failed: " err.Message)
    }
    return false
}

UA_TX_MenuChoose(mode, hwnd, sourcePid, txFocus := 0) {
    if !WinExist("ahk_id " hwnd) || WinGetPID("ahk_id " hwnd) != sourcePid
        return false
    if !WinActive("ahk_id " hwnd)
        WinActivate("ahk_id " hwnd)
    if !WinWaitActive("ahk_id " hwnd, , 1)
        return false
    if txFocus && txFocus != hwnd && UA_TS_Focus(hwnd) != txFocus
        && DllCall("user32\GetAncestor", "Ptr", txFocus, "UInt", 2, "Ptr") = hwnd
        try ControlFocus(txFocus)
    if UA_TS_PasswordField(hwnd)
        return false
    if mode = "screen_spellcheck"
        return UA_SS_Start()
    if mode = "cleanup"
        return UA_TC_Open(hwnd)
    return mode = "spellcheck" ? UA_SC_Show(hwnd) : UA_TX_Run(mode, hwnd)
}
