; Native Windows spelling check — on demand, no external service or keylogging.
; COM interfaces: ISpellCheckerFactory, ISpellChecker, IEnumSpellingError,
; ISpellingError and IEnumString (Windows 8+).
global UA_SC_Gui := 0
global UA_SC_List := 0
global UA_SC_Choices := 0
global UA_SC_Preview := 0
global UA_SC_Status := 0
global UA_SC_Issues := []
global UA_SC_Original := ""
global UA_SC_SourceHwnd := 0
global UA_SC_SourcePid := 0
global UA_SC_SourceFocus := 0
global UA_SC_DirectApply := 0

UA_SC_Guid(value) {
    guid := Buffer(16, 0)
    hr := DllCall("ole32\CLSIDFromString", "WStr", value, "Ptr", guid.Ptr, "Int")
    if hr < 0
        throw Error("Invalid spell checker interface GUID.")
    return guid
}

UA_SC_Suggest(spellChecker, word, limit := 5) {
    items := [], stringEnum := 0
    try {
        ComCall(5, spellChecker, "WStr", word, "Ptr*", &stringEnum)
        if !stringEnum
            return items
        loop limit {
            stringPtr := 0, fetched := 0
            try {
                hr := ComCall(3, stringEnum, "UInt", 1, "Ptr*", &stringPtr, "UInt*", &fetched)
                if hr = 1 || !fetched || !stringPtr
                    break
                suggestion := StrGet(stringPtr, "UTF-16")
                if suggestion != "" && suggestion != word && !UA_SC_Has(items, suggestion)
                    items.Push(suggestion)
            } finally {
                if stringPtr
                    DllCall("ole32\CoTaskMemFree", "Ptr", stringPtr)
            }
        }
        return items
    } finally {
        if stringEnum
            ObjRelease(stringEnum)
    }
}

UA_SC_Has(items, value) {
    for item in items
        if item = value
            return true
    return false
}

UA_SC_ReadErrors(text, language := "en-US", maxIssues := 80, includeSuggestions := true) {
    ; The Windows service runs only when the user explicitly invokes Check Spelling.
    ; Always balance COM references and the matching CoInitializeEx call.
    initialized := false, factory := 0, checker := 0, spellErrorEnum := 0
    hr := DllCall("ole32\CoInitializeEx", "Ptr", 0, "UInt", 2, "Int")
    if hr >= 0
        initialized := true
    else if hr != -2147417850 ; RPC_E_CHANGED_MODE: COM already initialized differently
        throw Error("Could not initialize Windows spell checking (HRESULT " Format("0x{:08X}", hr & 0xFFFFFFFF) ").")
    try {
        classId := UA_SC_Guid("{7AB36653-1796-484B-BDFA-E74F1DB7C1DC}")
        interfaceId := UA_SC_Guid("{8E018A9D-2415-4677-BF08-794EA61F94BB}")
        hr := DllCall("ole32\CoCreateInstance", "Ptr", classId.Ptr, "Ptr", 0,
            "UInt", 1, "Ptr", interfaceId.Ptr, "Ptr*", &factory, "Int")
        if hr < 0 || !factory
            throw Error("Windows Spell Checking is unavailable on this computer.")
        supported := 0
        ComCall(4, factory, "WStr", language, "Int*", &supported) ; IsSupported
        if !supported
            throw Error("Windows has no spelling dictionary for " language ". Install the language's spelling features in Windows Settings.")
        ComCall(5, factory, "WStr", language, "Ptr*", &checker) ; CreateSpellChecker
        if !checker
            throw Error("Could not create the Windows spell checker.")
        ComCall(4, checker, "WStr", text, "Ptr*", &spellErrorEnum) ; Check
        if !spellErrorEnum
            return []
        results := []
        Loop maxIssues {
            errorPtr := 0
            hr := ComCall(3, spellErrorEnum, "Ptr*", &errorPtr) ; IEnumSpellingError.Next
            if hr = 1 || !errorPtr
                break
            try {
                start := 0, length := 0, action := 0
                ComCall(3, errorPtr, "UInt*", &start)
                ComCall(4, errorPtr, "UInt*", &length)
                ComCall(5, errorPtr, "Int*", &action)
                if length < 1 || start + length > StrLen(text) || action = 0
                    continue
                word := SubStr(text, start + 1, length)
                candidates := []
                if includeSuggestions && action = 2 { ; CORRECTIVE_ACTION_REPLACE
                    replacementPtr := 0
                    try {
                        ComCall(6, errorPtr, "Ptr*", &replacementPtr)
                        if replacementPtr {
                            fixed := StrGet(replacementPtr, "UTF-16")
                            if fixed != "" && fixed != word
                                candidates.Push(fixed)
                        }
                    } finally {
                        if replacementPtr
                            DllCall("ole32\CoTaskMemFree", "Ptr", replacementPtr)
                    }
                }
                if includeSuggestions && (action = 1 || (action = 2 && !candidates.Length)) {
                    for suggestion in UA_SC_Suggest(checker, word)
                        if !UA_SC_Has(candidates, suggestion)
                            candidates.Push(suggestion)
                }
                if action = 3
                    candidates.Push("") ; CORRECTIVE_ACTION_DELETE
                results.Push(Map("start", start, "length", length, "word", word,
                    "options", candidates, "selected", candidates.Length ? 2 : 1))
            } finally {
                ObjRelease(errorPtr)
            }
        }
        ; Native Check returns ordered offsets, but keep rendering safe if a
        ; provider reports overlapping or unexpected spans.
        return results
    } finally {
        if spellErrorEnum
            ObjRelease(spellErrorEnum)
        if checker
            ObjRelease(checker)
        if factory
            ObjRelease(factory)
        if initialized
            DllCall("ole32\CoUninitialize")
    }
}

UA_SC_Output(original, issues) {
    output := "", pos := 1
    for issue in issues {
        start := issue["start"] + 1
        length := issue["length"]
        if start < pos || length < 1 || start + length - 1 > StrLen(original)
            continue
        output .= SubStr(original, pos, start - pos)
        selection := issue["selected"]
        output .= (selection > 1 && selection <= issue["options"].Length + 1
            ? issue["options"][selection - 1] : SubStr(original, start, length))
        pos := start + length
    }
    return output SubStr(original, pos)
}

UA_SC_Show(hwnd := 0) {
    global UA_SC_Gui, UA_SC_List, UA_SC_Choices, UA_SC_Preview, UA_SC_Status
    global UA_SC_Issues, UA_SC_Original, UA_SC_SourceHwnd, UA_SC_SourcePid, UA_SC_SourceFocus
    if !UA_ModuleEnabled("Text Actions")
        return false
    if IsObject(UA_SC_Gui) {
        UA_SC_Gui.Show()
        return true
    }
    if !hwnd
        hwnd := WinExist("A")
    return UA_SC_ShowText(UA_TX_GetSelectedText(hwnd), hwnd)
}

; The note editor can provide text and a guarded direct replacement callback.
UA_SC_ShowText(text, hwnd, directApply := 0) {
    global UA_SC_Gui, UA_SC_List, UA_SC_Choices, UA_SC_Preview, UA_SC_Status
    global UA_SC_Issues, UA_SC_Original, UA_SC_SourceHwnd, UA_SC_SourcePid, UA_SC_SourceFocus, UA_SC_DirectApply
    if !UA_ModuleEnabled("Text Actions")
        return false
    if IsObject(UA_SC_Gui) {
        if UA_SC_SourceHwnd != hwnd
            return UA_Item_Notify("Close the current spelling review before starting another.")
        UA_SC_Gui.Show()
        return true
    }
    if text = ""
        return UA_Item_Notify("Select text before choosing Check Spelling.")
    if StrLen(text) > 16000
        return UA_Item_Notify("Select 16,000 characters or fewer to check spelling.")
    try issues := UA_SC_ReadErrors(text)
    catch as err {
        UA_Diag_Record("Text Actions", "Windows spell checker", err)
        MsgBox(err.Message, "Check Spelling", 48)
        return false
    }
    if !issues.Length
        return UA_Item_Notify("Windows found no spelling issues in the selected text.")
    if !WinExist("ahk_id " hwnd)
        return UA_Item_Notify("The source window closed while checking spelling.")
    UA_SC_Issues := issues, UA_SC_Original := text
    UA_SC_SourceHwnd := hwnd, UA_SC_SourcePid := WinGetPID("ahk_id " hwnd)
    UA_SC_SourceFocus := directApply ? 0 : UA_TS_Focus(hwnd)
    UA_SC_DirectApply := directApply
    g := UA_SC_Gui := Gui(directApply ? "+Owner" hwnd : "", "Check Spelling")
    Theme.ApplyWindow(g)
    g.MarginX := 14, g.MarginY := 14
    g.SetFont("s9", "Segoe UI")
    g.AddText("xm w650", "Windows spelling suggestions (English, US). Review before replacing; project names may be flagged.")
    UA_SC_List := g.AddListView("xm y+9 w650 h185 -Multi", ["Word", "Replacement", "Position"])
    UA_SC_List.ModifyCol(1, 190), UA_SC_List.ModifyCol(2, 320), UA_SC_List.ModifyCol(3, 100)
    UA_SC_List.OnEvent("ItemSelect", UA_SC_RowSelect)
    UA_SC_List.OnEvent("Click", (control, row, *) => row ? UA_SC_SelectRow(row) : 0)
    for issue in issues
        UA_SC_List.Add("", issue["word"], UA_SC_ReplacementLabel(issue), issue["start"] + 1)
    g.AddText("xm y+9", "Choose correction for selected row")
    UA_SC_Choices := g.AddDropDownList("x+10 w310")
    UA_SC_Choices.OnEvent("Change", UA_SC_ChangeChoice)
    g.AddText("xm y+11", "Corrected text preview")
    UA_SC_Preview := g.AddEdit("xm y+6 w650 h160 ReadOnly Multi +VScroll c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
    UA_SC_Status := g.AddText("xm y+9 w650 h38 c" Theme.Get("TextSecondary"),
        "No text is changed until you choose Apply. Ignore any incorrect suggestions.")
    g.AddButton("xm y+8 w147 h31 Default", directApply ? "Apply corrections" : "Apply to selection").OnEvent("Click", UA_SC_Apply)
    g.AddButton("x+8 w135 h31", "Copy corrected text").OnEvent("Click", UA_SC_Copy)
    g.AddButton("x+8 w92 h31", "Cancel").OnEvent("Click", UA_SC_Close)
    g.OnEvent("Close", UA_SC_Close), g.OnEvent("Escape", UA_SC_Close)
    UA_SC_RefreshPreview()
    Theme.ApplyControls(g)
    g.Show("w680")
    UA_SC_List.Modify(1, "Select Focus Vis")
    UA_SC_SelectRow(1)
    return true
}

UA_SC_ReplacementLabel(issue) {
    selection := issue["selected"]
    if selection < 2
        return "(Ignore)"
    value := issue["options"][selection - 1]
    return value = "" ? "(Delete word)" : value
}

UA_SC_SelectRow(row) {
    global UA_SC_Issues, UA_SC_Choices
    if row < 1 || row > UA_SC_Issues.Length
        return
    issue := UA_SC_Issues[row], values := ["Ignore"]
    for suggestion in issue["options"]
        values.Push(suggestion = "" ? "Delete word" : suggestion)
    UA_SC_Choices.Delete()
    UA_SC_Choices.Add(values)
    UA_SC_Choices.Value := issue["selected"]
}

UA_SC_RowSelect(control, row, selected) {
    if selected
        UA_SC_SelectRow(row)
}

UA_SC_ChangeChoice(*) {
    global UA_SC_List, UA_SC_Choices, UA_SC_Issues
    row := UA_SC_List.GetNext()
    if !row || row > UA_SC_Issues.Length
        return
    UA_SC_Issues[row]["selected"] := UA_SC_Choices.Value
    UA_SC_List.Modify(row, "Col2", UA_SC_ReplacementLabel(UA_SC_Issues[row]))
    UA_SC_RefreshPreview()
}

UA_SC_RefreshPreview() {
    global UA_SC_Preview, UA_SC_Original, UA_SC_Issues
    if IsObject(UA_SC_Preview)
        UA_SC_Preview.Value := UA_SC_Output(UA_SC_Original, UA_SC_Issues)
}

UA_SC_Copy(*) {
    global UA_SC_Original, UA_SC_Issues, UA_SC_Status
    A_Clipboard := UA_SC_Output(UA_SC_Original, UA_SC_Issues)
    UA_SC_Status.Text := "Corrected text copied to clipboard."
}

UA_SC_Apply(*) {
    global UA_SC_SourceHwnd, UA_SC_SourcePid, UA_SC_SourceFocus, UA_SC_Original, UA_SC_Issues, UA_SC_Status, UA_SC_Gui, UA_SC_DirectApply
    updated := UA_SC_Output(UA_SC_Original, UA_SC_Issues)
    if updated = UA_SC_Original {
        UA_SC_Status.Text := "No corrections selected. Choose a suggestion or Cancel."
        return false
    }
    hwnd := UA_SC_SourceHwnd
    try {
        if !WinExist("ahk_id " hwnd) || WinGetPID("ahk_id " hwnd) != UA_SC_SourcePid
            throw Error("The original application is no longer available.")
        if IsObject(UA_SC_DirectApply) {
            UA_SC_DirectApply.Call(updated)
            UA_SC_Close()
            return true
        }
        UA_SC_Gui.Hide()
        WinActivate("ahk_id " hwnd)
        if !WinWaitActive("ahk_id " hwnd, , 1) || UA_TS_PasswordField(hwnd)
            throw Error("Cannot safely focus the original text field.")
        if UA_SC_SourceFocus && UA_TS_Focus(hwnd) != UA_SC_SourceFocus
            throw Error("The original text field changed.")
        ; Re-read and compare the selection; never replace stale or different text.
        if UA_TX_GetSelectedText(hwnd) != UA_SC_Original
            throw Error("The selected text changed. No replacement was made.")
        SendText(updated)
        UA_SC_Close()
        return true
    } catch as err {
        if IsObject(UA_SC_Gui)
            UA_SC_Gui.Show()
        UA_SC_Status.Text := err.Message
        UA_Diag_Record("Text Actions", "Apply checked spelling", err)
        return false
    }
}

UA_SC_Close(*) {
    global UA_SC_Gui, UA_SC_List, UA_SC_Choices, UA_SC_Preview, UA_SC_Status
    global UA_SC_Issues, UA_SC_Original, UA_SC_SourceHwnd, UA_SC_SourcePid, UA_SC_SourceFocus, UA_SC_DirectApply
    if IsObject(UA_SC_Gui)
        try UA_SC_Gui.Destroy()
    UA_SC_Gui := 0, UA_SC_List := 0, UA_SC_Choices := 0, UA_SC_Preview := 0, UA_SC_Status := 0
    UA_SC_Issues := [], UA_SC_Original := "", UA_SC_SourceHwnd := 0
    UA_SC_SourcePid := 0, UA_SC_SourceFocus := 0, UA_SC_DirectApply := 0
}
