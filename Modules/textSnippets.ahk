; Immediate literal-trigger detection and native word-ending autocorrections.
; Standard Edit and RichEdit controls get a verified atomic
; text edit; other fields use a precompiled Windows input batch. No clipboard
; pasting, Event/Play fallback, or forms on the inline insertion path.
global UA_TS_Entries := []
global UA_TS_Runtime := Map()
global UA_TS_Predicates := Map()
global UA_TS_Registered := []
global UA_TS_Packets := Map()
global UA_TS_Ready := false
global UA_TS_LoadError := ""
global UA_TS_Gui := 0
global UA_TS_List := 0
global UA_TS_Search := 0
global UA_TS_Tabs := 0
global UA_TS_Status := 0
global UA_TS_Rows := []
global UA_TS_Building := false
global UA_TS_Editor := 0
global UA_TS_EditId := ""
global UA_TS_Trigger := 0
global UA_TS_Body := 0
global UA_TS_Kind := 0
global UA_TS_Enabled := 0
global UA_TS_Apps := 0
global UA_TS_ExcludeApps := 0
global UA_TS_EditStatus := 0
global UA_TS_Suggestion := 0
global UA_TS_SuggestionInput := 0

UA_TS_GetLegacyPath() => UA_GetConfigPath("Snippets.json")

UA_TS_GetDataDir() {
    legacy := UA_TS_GetLegacyPath()
    SplitPath(legacy, , &directory)
    return directory "\TextSnippets"
}

UA_TS_GetSavePath() => UA_TS_GetDataDir() "\Library.json"

UA_TS_Init() {
    global UA_TS_Ready, UA_TS_Entries, UA_TS_LoadError
    if UA_TS_Ready
        return
    UA_TS_Ready := true
    path := UA_TS_GetSavePath()
    try {
        migrate := !FileExist(path) && FileExist(UA_TS_GetLegacyPath())
        if migrate
            path := UA_TS_GetLegacyPath()
        if !FileExist(path) {
            UA_TS_Commit([])
            return
        }
        data := Json.parse(FileRead(path, "UTF-8"), false, true)
        if !(data is Map) || !(data.Get("entries", 0) is Array)
            throw ValueError("Unsupported Snippets.json format.")
        version := data.Get("version", 0)
        if version != 1 && version != 2
            throw ValueError("Unsupported Snippets.json version.")
        ; v1 normalized legacy dot-ended corrections. v2 preserves literal punctuation.
        entries := UA_TS_Validate(data["entries"], version = 1)
        if migrate {
            ; Write the new library only after reading and validating the old
            ; one. Leave the original at the root as a migration backup.
            UA_TS_Commit(entries)
        } else {
            UA_TS_Register(entries)
            UA_TS_Entries := entries
        }
    } catch as err {
        ; Never leave a partially registered library active after startup fails.
        UA_TS_Register([])
        UA_TS_LoadError := err.Message
        UA_Diag_Record("Text Snippets", "Load snippet library", err)
    }
}

UA_TS_Enable(*) {
    UA_TS_Init()
    Hotstring("Reset")
}

UA_TS_Disable(*) {
    UA_TS_DismissSuggestion()
    Hotstring("Reset")
}

UA_TS_Validate(Entries, MigrateLegacyCorrections := false) {
    if !(Entries is Array)
        throw ValueError("Snippet entries must be an array.")
    ids := Map(), triggers := Map(), normalized := []
    for entry in Entries {
        if !(entry is Map)
            throw ValueError("Each snippet must be an object.")
        id := entry.Get("id", ""), trigger := Trim(entry.Get("trigger", ""))
        kind := entry.Get("kind", "inline"), text := entry.Get("text", "")
        if id = "" || ids.Has(id)
            throw ValueError("Snippet IDs must be present and unique.")
        if MigrateLegacyCorrections && kind = "correction"
            trigger := RTrim(trigger, ".")
        ; Dynamic AHK hotstrings support punctuation, including colons. The
        ; engine's real limits are non-empty, printable triggers of <= 40 chars.
        if trigger = "" || StrLen(trigger) > 40 || RegExMatch(trigger, "[\x00-\x1F\x7F]")
            throw ValueError("Triggers must contain 1–40 printable characters on a single line.")
        if triggers.Has(StrLower(trigger))
            throw ValueError("Duplicate trigger: " trigger ". Each trigger can belong to only one snippet or correction.")
        ; Immediate inline expansion means a shorter trigger consumes the text
        ; before a longer one can complete; reject that ambiguous combination.
        if kind = "inline" || kind = "suggestion" {
            for prior in normalized {
                if prior["kind"] != "inline" && prior["kind"] != "suggestion"
                    continue
                earlier := StrLower(prior["trigger"]), incoming := StrLower(trigger)
                if InStr(incoming, earlier) = 1 || InStr(earlier, incoming) = 1
                    throw ValueError("Inline and suggestion triggers cannot be prefixes of each other: " prior["trigger"] " / " trigger ".")
            }
        }
        if kind != "inline" && kind != "correction" && kind != "suggestion"
            throw ValueError("Choose Inline snippet, Correction, or Suggestion.")
        if Trim(text) = "" || StrLen(text) > 4000
            throw ValueError("Replacement text must contain 1 to 4000 characters.")
        if kind = "correction" && UA_TS_HasFields(text)
            throw ValueError("Corrections use literal replacement text. Use Inline snippet for automatic fields.")
        apps := UA_TS_CleanApps(entry.Get("apps", []))
        excludeApps := UA_TS_CleanApps(entry.Get("excludeApps", []))
        normalized.Push(Map("id", id, "trigger", trigger, "kind", kind, "text", text,
            "enabled", !!entry.Get("enabled", true), "apps", apps, "excludeApps", excludeApps))
        ids[id] := true, triggers[StrLower(trigger)] := true
    }
    return normalized
}

UA_TS_CleanApps(Apps) {
    if !(Apps is Array)
        throw ValueError("App restrictions must be an array of executable names.")
    cleanApps := [], seenApps := Map()
    for app in Apps {
        if !(app is String)
            throw ValueError("App restrictions must contain executable names.")
        app := StrLower(Trim(app))
        if !RegExMatch(app, "^[a-z0-9_. -]+\.exe$")
            throw ValueError("Use executable names for app restrictions, for example notepad.exe.")
        if !seenApps.Has(app) {
            cleanApps.Push(app)
            seenApps[app] := true
        }
    }
    return cleanApps
}

UA_TS_HasFields(Text) => RegExMatch(Text, "\{\{(?:date|time|clipboard)\}\}")

UA_TS_Spec(Trigger, CaseSensitive := true) {
    ; Keep the trigger intact until the single erase+insert batch succeeds.
    return ":*?0B0" (CaseSensitive ? "C" : "C1") "P1ZS0:" Trigger
}

UA_TS_Register(Entries) {
    global UA_TS_Runtime, UA_TS_Predicates, UA_TS_Registered, UA_TS_Packets
    UA_TS_DismissSuggestion()
    for registration in UA_TS_Registered {
        HotIf(registration["predicate"])
        try Hotstring(registration["spec"],, "Off")
        finally HotIf()
    }
    UA_TS_Registered := [], UA_TS_Runtime := Map(), UA_TS_Packets := Map()
    for entry in Entries
        UA_TS_Runtime[entry["id"]] := entry
    for entry in Entries {
        id := entry["id"]
        if !UA_TS_Predicates.Has(id)
            UA_TS_Predicates[id] := UA_TS_Active.Bind(id)
        predicate := UA_TS_Predicates[id]
        variants := []
        if entry["kind"] = "correction" {
            variants.Push(Map("trigger", StrLower(entry["trigger"]), "case", "exact", "sensitive", true))
            variants.Push(Map("trigger", StrUpper(SubStr(entry["trigger"], 1, 1)) StrLower(SubStr(entry["trigger"], 2)), "case", "title", "sensitive", true))
            variants.Push(Map("trigger", StrUpper(entry["trigger"]), "case", "upper", "sensitive", true))
        }
        if entry["kind"] != "correction"
            variants.Push(Map("trigger", entry["trigger"], "case", "exact", "sensitive", true))
        packets := Map()
        for variant in variants {
            caseMode := variant["case"]
            if entry["kind"] != "suggestion" && !UA_TS_HasFields(entry["text"]) && !packets.Has(caseMode)
                packets[caseMode] := UA_TS_InputPacket(UA_TS_ApplyCase(entry["text"], caseMode), StrLen(entry["trigger"]))
            ; Corrections wait for a word-ending character; inline snippets
            ; expand immediately after the exact trigger, with or without a dot.
            spec := entry["kind"] = "correction" ? ":*0?0B0CP1ZS0:" variant["trigger"] : UA_TS_Spec(variant["trigger"], variant["sensitive"])
            replacement := entry["kind"] = "suggestion" ? UA_TS_Suggest.Bind(id, variant["trigger"]) : UA_TS_Expand.Bind(id, caseMode, variant["trigger"], variant["sensitive"])
            HotIf(predicate)
            try Hotstring(spec, replacement, entry["enabled"] ? "On" : "Off")
            finally HotIf()
            UA_TS_Registered.Push(Map("predicate", predicate, "spec", spec))
        }
        UA_TS_Packets[id] := packets
    }
    Hotstring("Reset")
}

UA_TS_Active(Id, *) {
    global UA_TS_Runtime, UA_TS_Gui, UA_TS_Editor, UA_Settings_Gui, UA_QAP_Editor, UA_HC_Editor
    if !UA_ModuleEnabled("Text Snippets") || !UA_TS_Runtime.Has(Id) || UA_LE_IsEditing()
        return false
    entry := UA_TS_Runtime[Id]
    if !entry["enabled"]
        return false
    for editor in [UA_TS_Gui, UA_TS_Editor, UA_Settings_Gui, UA_QAP_Editor, UA_HC_Editor] {
        if IsObject(editor) {
            try {
                if WinActive("ahk_id " editor.Hwnd)
                    return false
            }
        }
    }
    hwnd := WinExist("A")
    if !hwnd || UA_TS_PasswordField(hwnd)
        return false
    if entry["apps"].Length || entry["excludeApps"].Length {
        try process := StrLower(WinGetProcessName("ahk_id " hwnd))
        catch
            return false
        ; Exclusions always win, even when the same app is explicitly included.
        for app in entry["excludeApps"]
            if app = process
                return false
        if entry["apps"].Length {
            for app in entry["apps"]
                if app = process
                    return true
            return false
        }
    }
    return true
}

UA_TS_Focus(Hwnd) {
    threadId := DllCall("GetWindowThreadProcessId", "Ptr", Hwnd, "Ptr", 0, "UInt")
    info := Buffer(A_PtrSize = 8 ? 72 : 48, 0)
    NumPut("UInt", info.Size, info)
    if !DllCall("GetGUIThreadInfo", "UInt", threadId, "Ptr", info)
        return 0
    return NumGet(info, A_PtrSize = 8 ? 16 : 12, "Ptr")
}

UA_TS_PasswordField(Hwnd) {
    focus := UA_TS_Focus(Hwnd)
    if !focus
        return false
    try return InStr(StrLower(WinGetClass("ahk_id " focus)), "edit")
        && (DllCall("GetWindowLongPtr", "Ptr", focus, "Int", -16, "Ptr") & 0x20) ; ES_PASSWORD
    catch
        return false
}

UA_TS_Resolve(Text, ClipboardText := unset) {
    resolved := StrReplace(Text, "{{date}}", FormatTime(, "yyyy-MM-dd"))
    resolved := StrReplace(resolved, "{{time}}", FormatTime(, "HH:mm"))
    ; Substitute clipboard last: its contents are literal, never templates.
    if InStr(resolved, "{{clipboard}}")
        resolved := StrReplace(resolved, "{{clipboard}}", IsSet(ClipboardText) ? ClipboardText : A_Clipboard)
    if StrLen(resolved) > 4000
        throw ValueError("Clipboard content exceeds the 4000-character inline limit. The trigger was left intact.")
    return resolved
}

UA_TS_ApplyCase(Text, Mode) {
    if Mode = "upper"
        return StrUpper(Text)
    if Mode = "title"
        return StrUpper(SubStr(Text, 1, 1)) SubStr(Text, 2)
    return Text
}

UA_TS_InputPacket(Text, Backspaces) {
    ; Normalize line breaks for a standard Enter in text controls. Unicode
    ; packets send punctuation as characters, never shortcuts or key syntax.
    text := StrReplace(StrReplace(Text, "`r`n", "`n"), "`r", "`n")
    stride := A_PtrSize = 8 ? 40 : 28
    unionOffset := A_PtrSize = 8 ? 8 : 4
    extraOffset := A_PtrSize = 8 ? 24 : 16
    count := (Backspaces + StrLen(text)) * 2
    inputs := Buffer(count * stride, 0)
    unicode := Buffer(StrPut(text, "UTF-16") * 2, 0)
    StrPut(text, unicode, "UTF-16")
    loop Backspaces + StrLen(text) {
        eventIndex := A_Index
        isErase := eventIndex <= Backspaces
        code := isErase ? 8 : NumGet(unicode, (eventIndex - Backspaces - 1) * 2, "UShort")
        isKey := isErase || code = 10 || code = 9
        for up in [false, true] {
            offset := ((eventIndex - 1) * 2 + (up ? 1 : 0)) * stride
            NumPut("UInt", 1, inputs, offset) ; INPUT_KEYBOARD
            NumPut("UShort", isKey ? (isErase ? 8 : (code = 9 ? 9 : 13)) : 0, inputs, offset + unionOffset)
            NumPut("UShort", isKey ? 0 : code, inputs, offset + unionOffset + 2)
            NumPut("UInt", (isKey ? 0 : 4) | (up ? 2 : 0), inputs, offset + unionOffset + 4)
            ; AutoHotkey's shared SendLevel(0) marker (keyboard_mouse.h).
            ; Inserted text is ignored by AHK hotstrings in every instance.
            NumPut("UPtr", 0xFFC3D44D, inputs, offset + extraOffset)
        }
    }
    return Map("buffer", inputs, "count", count, "stride", stride, "text", text)
}

UA_TS_RichOpen(hwnd) {
    pid := 0
    DllCall("GetWindowThreadProcessId", "Ptr", hwnd, "UInt*", &pid)
    process := DllCall("OpenProcess", "UInt", 0x38, "Int", false, "UInt", pid, "Ptr")
    if !process
        throw Error("The editor does not allow verified RichEdit insertion. The trigger was left intact.")
    context := Map("hwnd", hwnd, "process", process, "structure", 0, "raw", 0)
    context["structure"] := DllCall("VirtualAllocEx", "Ptr", process, "Ptr", 0, "UPtr", 64, "UInt", 0x3000, "UInt", 4, "Ptr")
    if !context["structure"] {
        UA_TS_RichClose(context)
        throw Error("Could not allocate the editor's message buffer.")
    }
    return context
}

UA_TS_RichClose(context) {
    for key in ["raw", "structure"]
        if context[key]
            DllCall("VirtualFreeEx", "Ptr", context["process"], "Ptr", context[key], "UPtr", 0, "UInt", 0x8000)
    DllCall("CloseHandle", "Ptr", context["process"])
}

UA_TS_RichSend(context, message, wParam, lParam) {
    result := 0
    if !DllCall("SendMessageTimeoutW", "Ptr", context["hwnd"], "UInt", message, "Ptr", wParam, "Ptr", lParam,
        "UInt", 3, "UInt", 200, "UPtr*", &result, "Ptr")
        throw Error("The editor did not respond to a verified text edit.")
    return result
}

UA_TS_RichSelection(context, message, selection, readBack := false) {
    remote := context["structure"] + 32
    if !DllCall("WriteProcessMemory", "Ptr", context["process"], "Ptr", remote, "Ptr", selection, "UPtr", selection.Size, "Ptr", 0)
        throw Error("Could not prepare the editor selection.")
    UA_TS_RichSend(context, message, 0, remote)
    if readBack && !DllCall("ReadProcessMemory", "Ptr", context["process"], "Ptr", remote, "Ptr", selection, "UPtr", selection.Size, "Ptr", 0)
        throw Error("Could not verify the editor selection.")
}

UA_TS_RichPrefix(context, caret) {
    raw := Buffer((caret + 1) * 2, 0), request := Buffer(32, 0)
    context["raw"] := DllCall("VirtualAllocEx", "Ptr", context["process"], "Ptr", 0, "UPtr", raw.Size, "UInt", 0x3000, "UInt", 4, "Ptr")
    if !context["raw"]
        throw Error("Could not allocate the editor text buffer.")
    NumPut("UInt", raw.Size, "UInt", 4, "UInt", 1200, request)
    if !DllCall("WriteProcessMemory", "Ptr", context["process"], "Ptr", context["structure"], "Ptr", request, "UPtr", request.Size, "Ptr", 0)
        throw Error("Could not prepare the editor text request.")
    copied := UA_TS_RichSend(context, 0x45E, context["structure"], context["raw"]) ; EM_GETTEXTEX, GT_RAWTEXT
    if !DllCall("ReadProcessMemory", "Ptr", context["process"], "Ptr", context["raw"], "Ptr", raw, "UPtr", raw.Size, "Ptr", 0)
        throw Error("Could not verify the editor text.")
    return copied > 0 ? StrGet(raw, Min(copied, caret), "UTF-16") : ""
}

UA_TS_ReplaceNative(Focus, Trigger, Text, CaseSensitive) {
    if !Focus
        return 0
    className := StrLower(WinGetClass("ahk_id " Focus))
    rich := InStr(className, "richedit")
    if className != "edit" && !InStr(className, ".edit.") && !rich
        return 0 ; Browser/custom fields use the Windows input batch.
    context := rich ? UA_TS_RichOpen(Focus) : 0
    try {
        start := Buffer(4, 0), finish := Buffer(4, 0)
        if rich {
            selection := Buffer(8, 0)
            UA_TS_RichSelection(context, 0x434, selection, true) ; EM_EXGETSEL
            caret := NumGet(selection, 4, "Int")
            if caret < 0 || NumGet(selection, 0, "Int") != caret || caret > 2000000
                return 2
            ; RAWTEXT preserves RichEdit's internal paragraph/object positions.
            ; WM_GETTEXT expands CR to CRLF and cannot be indexed by cpMax safely.
            prefix := UA_TS_RichPrefix(context, caret)
        } else {
            DllCall("SendMessageW", "Ptr", Focus, "UInt", 0xB0, "Ptr", start, "Ptr", finish, "Ptr") ; EM_GETSEL
            caret := NumGet(finish, 0, "UInt")
            if NumGet(start, 0, "UInt") != caret
                return 2
            prefix := SubStr(ControlGetText(Focus), 1, caret)
        }
        position := InStr(prefix, Trigger, CaseSensitive, -1)
        if !position {
            partial := SubStr(Trigger, 1, -1), tail := SubStr(prefix, -StrLen(partial))
            waiting := partial != "" && (CaseSensitive ? tail == partial : StrLower(tail) = StrLower(partial))
            return waiting ? 3 : 2 ; The final WM_CHAR may still be pending in another process.
        }
        if caret - position > 128
            return 2 ; Never erase unrelated text when focus/caret changed.
        if position > 1 && RegExMatch(SubStr(prefix, position - 1, 1), "[\p{L}\p{N}_]")
            return 2
        suffixLength := caret - (position - 1 + StrLen(Trigger))
        replacement := StrReplace(StrReplace(Text, "`r`n", "`n"), "`r", "`n")
        replacement := StrReplace(replacement, "`n", rich ? "`r" : "`r`n")
        ; Replace only the verified trigger, preserving any type-ahead after it.
        ; EM_REPLACESEL inserts the entire text as one undoable edit operation.
        if rich {
            NumPut("Int", position - 1, "Int", position - 1 + StrLen(Trigger), selection)
            UA_TS_RichSelection(context, 0x437, selection) ; EM_EXSETSEL
        } else
            DllCall("SendMessageW", "Ptr", Focus, "UInt", 0xB1, "Ptr", position - 1, "Ptr", position - 1 + StrLen(Trigger), "Ptr")
        DllCall("SendMessageW", "Ptr", Focus, "UInt", 0xC2, "Ptr", 1, "WStr", replacement, "Ptr")
        if suffixLength {
            newCaret := position - 1 + StrLen(replacement) + suffixLength
            if rich {
                NumPut("Int", newCaret, "Int", newCaret, selection)
                UA_TS_RichSelection(context, 0x437, selection)
            } else
                DllCall("SendMessageW", "Ptr", Focus, "UInt", 0xB1, "Ptr", newCaret, "Ptr", newCaret, "Ptr")
        }
        return 1
    } finally {
        if rich
            UA_TS_RichClose(context)
    }
}

; Suggestion triggers leave typed text untouched. A short-lived InputHook watches
; only while the hint is showing; it never stores typing or blocks other keys.
UA_TS_Suggest(Id, Trigger, *) {
    global UA_TS_Suggestion, UA_TS_SuggestionInput, UA_TS_Runtime
    if !UA_TS_Active(Id)
        return
    UA_TS_DismissSuggestion()
    hwnd := WinExist("A")
    focus := UA_TS_Focus(hwnd)
    UA_TS_Suggestion := Map("id", Id, "trigger", Trigger, "hwnd", hwnd, "focus", focus, "started", A_TickCount)
    try {
        ih := InputHook("V")
        ih.KeyOpt("{All}", "N")
        ih.OnKeyDown := UA_TS_SuggestionKey.Bind(Id)
        UA_TS_SuggestionInput := ih
        ih.Start()
        preview := RegExReplace(UA_TS_Runtime[Id]["text"], "\s+", " ")
        preview := SubStr(preview, 1, 72) (StrLen(preview) > 72 ? "..." : "")
        CoordMode("ToolTip", "Screen")
        CoordMode("Caret", "Screen")
        if CaretGetPos(&x, &y)
            ToolTip(preview "   [Tab]", x, y + 24, 19)
        else
            ToolTip(preview "   [Tab]",,, 19)
        SetTimer(UA_TS_SuggestionWatch, 150)
    } catch as err {
        UA_TS_DismissSuggestion()
        UA_Diag_Record("Text Snippets", "Show suggestion", err)
    }
}

UA_TS_SuggestionActive(*) {
    global UA_TS_Suggestion, UA_TS_Runtime
    if !(UA_TS_Suggestion is Map)
        return false
    item := UA_TS_Suggestion
    if A_TickCount - item["started"] > 4500 || !UA_TS_Runtime.Has(item["id"])
        || !UA_ModuleEnabled("Text Snippets")
        return false
    try return WinActive("ahk_id " item["hwnd"]) && UA_TS_Focus(item["hwnd"]) = item["focus"]
    catch
        return false
}

UA_TS_SuggestionKey(Id, ih, vk, sc) {
    global UA_TS_Suggestion
    ; Tab is handled exclusively by the conditional hotkey, so it must not
    ; dismiss the suggestion before the hotkey can accept it.
    if vk != 9 && UA_TS_Suggestion is Map && UA_TS_Suggestion["id"] = Id
        UA_TS_DismissSuggestion()
}

UA_TS_SuggestionWatch(*) {
    if !UA_TS_SuggestionActive()
        UA_TS_DismissSuggestion()
}

UA_TS_DismissSuggestion(*) {
    global UA_TS_Suggestion, UA_TS_SuggestionInput
    UA_TS_Suggestion := 0
    SetTimer(UA_TS_SuggestionWatch, 0)
    if IsObject(UA_TS_SuggestionInput)
        try UA_TS_SuggestionInput.Stop()
    UA_TS_SuggestionInput := 0
    ToolTip(,,, 19)
}

UA_TS_AcceptSuggestion(*) {
    global UA_TS_Suggestion
    if !UA_TS_SuggestionActive() {
        UA_TS_DismissSuggestion()
        return
    }
    item := UA_TS_Suggestion
    UA_TS_DismissSuggestion()
    UA_TS_Insert(item["id"], "exact", item["trigger"], true, item["hwnd"], item["focus"])
}

UA_TS_Expand(Id, CaseMode := "exact", Trigger := "", CaseSensitive := false, *) {
    global UA_TS_Runtime
    ending := UA_TS_Runtime.Has(Id) && UA_TS_Runtime[Id]["kind"] = "correction" ? A_EndChar : ""
    hwnd := WinExist("A"), focus := UA_TS_Focus(hwnd)
    className := focus ? StrLower(WinGetClass("ahk_id " focus)) : ""
    if className = "edit" || InStr(className, ".edit.") || InStr(className, "richedit") {
        ; Let the final character's WM_CHAR reach the control before verifying the
        ; trigger. The queued edit preserves subsequent type-ahead as well.
        SetTimer(UA_TS_Insert.Bind(Id, CaseMode, Trigger, CaseSensitive, hwnd, focus, ending), -1, 1)
    } else
        UA_TS_Insert(Id, CaseMode, Trigger, CaseSensitive, hwnd, focus, ending)
}

UA_TS_Insert(Id, CaseMode, Trigger, CaseSensitive, Hwnd, Focus, Ending := "", Attempt := 0) {
    global UA_TS_Runtime, UA_TS_Packets
    if !UA_TS_Runtime.Has(Id)
        return
    entry := UA_TS_Runtime[Id]
    if !entry["enabled"] || !UA_ModuleEnabled("Text Snippets")
        return
    wasCritical := A_IsCritical
    Critical("On") ; Selection + replacement must not interleave with another expansion.
    try {
        packet := UA_TS_Packets[Id].Has(CaseMode) ? UA_TS_Packets[Id][CaseMode] : UA_TS_InputPacket(UA_TS_Resolve(entry["text"]), StrLen(entry["trigger"]))
        if !WinActive("ahk_id " Hwnd) || UA_TS_Focus(Hwnd) != Focus
            return
        nativeResult := UA_TS_ReplaceNative(Focus, Trigger != "" ? Trigger : entry["trigger"], packet["text"], CaseSensitive)
        if nativeResult = 3 && Attempt < 6 {
            SetTimer(UA_TS_Insert.Bind(Id, CaseMode, Trigger, CaseSensitive, Hwnd, Focus, Ending, Attempt + 1), -10, 1)
            return
        }
        if nativeResult
            return
        ; B0 leaves the ending character in the target. The fallback erases
        ; word + ending together, then restores the ending after the correction.
        if entry["kind"] = "correction"
            packet := UA_TS_InputPacket(packet["text"] Ending, StrLen(Trigger) + StrLen(Ending))
        ; Bypass AHK's fallback to Event when other AHK hooks are installed.
        ; Windows inserts this array serially, without interleaved user input.
        sent := DllCall("SendInput", "UInt", packet["count"], "Ptr", packet["buffer"], "Int", packet["stride"], "UInt")
        if sent != packet["count"]
            throw Error("The application rejected inline input (possibly elevated).")
    } catch as err
        UA_Diag_Record("Text Snippets", "Expand " entry["trigger"], err)
    finally Critical(wasCritical)
}

UA_TS_Commit(Entries) {
    global UA_TS_Entries, UA_TS_LoadError
    if UA_TS_LoadError != ""
        throw Error("Saved text library could not be loaded. Fix the TextSnippets library file and restart before saving: " UA_TS_LoadError)
    normalized := UA_TS_Validate(Entries), previous := UA_TS_Entries
    path := UA_TS_GetSavePath(), temp := path ".tmp"
    try {
        directory := UA_TS_GetDataDir()
        if !DirExist(directory)
            DirCreate(directory)
        if FileExist(temp)
            FileDelete(temp)
        FileAppend(Json.stringify(Map("version", 2, "entries", normalized)), temp, "UTF-8")
        UA_TS_Register(normalized)
        FileMove(temp, path, true)
        UA_TS_Entries := normalized
    } catch as err {
        UA_TS_Register(previous)
        try FileDelete(temp)
        throw err
    }
}

UA_TS_Show(*) {
    global UA_TS_Gui, UA_TS_Search, UA_TS_Tabs, UA_TS_List, UA_TS_Status
    UA_TS_Init()
    if IsObject(UA_TS_Gui) {
        UA_TS_Gui.Show()
        return
    }
    g := UA_TS_Gui := Gui(, "Text Snippets")
    Theme.ApplyWindow(g)
    g.MarginX := 14, g.MarginY := 14
    g.Add("Text", "xm w800", "Snippets expand immediately. Corrections fix typos after a word ending. Suggestions accept with Tab.")
    UA_TS_Tabs := g.Add("Tab3", "xm y+12 w800 h42 Choose1 c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Background"), ["Snippets", "Corrections", "Suggestions"])
    UA_TS_Tabs.OnEvent("Change", UA_TS_Populate)
    ; Tabs select the library view; the shared search and list stay outside
    ; native tab pages so selection, search and actions remain stable.
    UA_TS_Tabs.UseTab()
    UA_TS_Search := g.Add("Edit", "xm y+10 w800 h28 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
    UA_TS_Search.OnEvent("Change", UA_TS_Populate)
    UA_TS_List := g.Add("ListView", "xm y+12 w800 h300 Checked -Multi NoSortHdr", ["Trigger", "Replacement", "Apps"])
    UA_TS_List.OnEvent("DoubleClick", (*) => UA_TS_EditSelected())
    UA_TS_List.OnEvent("ItemCheck", UA_TS_ToggleEntry)
    g.Add("Button", "xm y+14 w135 h30", "Add inline snippet").OnEvent("Click", (*) => UA_TS_Edit())
    g.Add("Button", "x+7 w132 h30", "Add correction").OnEvent("Click", (*) => UA_TS_Edit(0, "correction"))
    g.Add("Button", "x+7 w133 h30", "Add suggestion").OnEvent("Click", (*) => UA_TS_Edit(0, "suggestion"))
    g.Add("Button", "x+7 w75 h30", "Edit").OnEvent("Click", UA_TS_EditSelected)
    g.Add("Button", "x+7 w75 h30", "Delete").OnEvent("Click", UA_TS_DeleteSelected)
    g.Add("Button", "x+7 w145 h30", "Open saved library").OnEvent("Click", (*) => Run('explorer.exe "' UA_TS_GetDataDir() '"'))
    UA_TS_Status := g.Add("Text", "xm y+14 w800 h40")
    g.OnEvent("Close", UA_TS_Close)
    g.OnEvent("Escape", UA_TS_Close)
    UA_TS_Populate()
    g.Show()
    Theme.ApplyControls(g)
    Theme.ApplyTabControl(UA_TS_Tabs.Hwnd)
}

UA_TS_Close(*) {
    global UA_TS_Gui, UA_TS_List, UA_TS_Search, UA_TS_Tabs, UA_TS_Status, UA_TS_Rows
    if IsObject(UA_TS_Gui)
        try UA_TS_Gui.Destroy()
    UA_TS_Gui := 0
    ; GuiCtrl objects remain IsObject() after Destroy(); clear stale handles.
    UA_TS_List := 0, UA_TS_Search := 0, UA_TS_Tabs := 0, UA_TS_Status := 0, UA_TS_Rows := []
}

UA_TS_ActiveKind() {
    global UA_TS_Tabs
    if !IsObject(UA_TS_Tabs)
        return "inline"
    return ["inline", "correction", "suggestion"][Max(1, Min(3, UA_TS_Tabs.Value))]
}

UA_TS_Populate(*) {
    global UA_TS_Gui, UA_TS_List, UA_TS_Search, UA_TS_Entries, UA_TS_Rows, UA_TS_Building, UA_TS_Status, UA_TS_LoadError
    if !IsObject(UA_TS_Gui) || !IsObject(UA_TS_List)
        return
    UA_TS_Building := true
    UA_TS_List.Opt("-Redraw")
    try {
        UA_TS_List.Delete(), UA_TS_Rows := []
        query := StrLower(Trim(UA_TS_Search.Value))
        selectedKind := UA_TS_ActiveKind()
        for entry in UA_TS_Entries {
            if entry["kind"] != selectedKind
                continue
            if query != "" && !InStr(StrLower(entry["trigger"] " " entry["text"] " " entry["kind"] " " UA_TS_Join(entry["apps"]) " " UA_TS_Join(entry["excludeApps"])), query)
                continue
            preview := RegExReplace(entry["text"], "\s+", " ")
            UA_TS_List.Add(entry["enabled"] ? "Check" : "", entry["trigger"], SubStr(preview, 1, 100), UA_TS_AppScope(entry))
            UA_TS_Rows.Push(entry["id"])
        }
        for column, width in [170, 400, 215]
            UA_TS_List.ModifyCol(column, width)
        UA_TS_Status.Text := UA_TS_LoadError != "" ? "Could not load library: " UA_TS_LoadError : UA_TS_Rows.Length " shown (" UA_TS_Entries.Length " total). Changes apply immediately."
    } finally {
        UA_TS_List.Opt("+Redraw")
        UA_TS_Building := false
    }
}

UA_TS_Join(Values) {
    text := ""
    for index, value in Values
        text .= (index > 1 ? ", " : "") value
    return text
}

UA_TS_AppScope(entry) {
    included := entry["apps"].Length ? UA_TS_Join(entry["apps"]) : "All apps"
    if entry["excludeApps"].Length
        return included " except " UA_TS_Join(entry["excludeApps"])
    return included
}

UA_TS_Find(Id) {
    global UA_TS_Entries
    for entry in UA_TS_Entries
        if entry["id"] = Id
            return entry
    return 0
}

UA_TS_EditSelected(*) {
    global UA_TS_List, UA_TS_Rows
    row := UA_TS_List.GetNext()
    if row && row <= UA_TS_Rows.Length
        UA_TS_Edit(UA_TS_Find(UA_TS_Rows[row]))
}

UA_TS_SelectedText(limit) {
    hwnd := WinExist("A")
    if !hwnd || UA_TS_PasswordField(hwnd)
        return ""
    try {
        source := Map("hwnd", hwnd, "pid", WinGetPID("ahk_id " hwnd))
        ; Reuse Quick Capture's selection reader and clipboard restoration.
        return UA_QC_ReadSelectedText(source, limit)
    } catch as err {
        UA_Diag_Record("Text Snippets", "Read selected text", err)
        return ""
    }
}

UA_TS_QuickAdd(*) {
    if !UA_ModuleEnabled("Text Snippets")
        return
    text := UA_TS_SelectedText(4001)
    if StrLen(text) > 4000 {
        MsgBox("Selected text exceeds the 4000-character snippet limit.", "Text Snippets", 48)
        return
    }
    UA_TS_Edit(0, "suggestion", text)
}

UA_TS_QuickCorrect(*) {
    if !UA_ModuleEnabled("Text Snippets")
        return
    typo := Trim(UA_TS_SelectedText(41))
    if StrLen(typo) > 40 || (typo != "" && RegExMatch(typo, "\s")) {
        MsgBox("Select a single mistyped word (up to 40 characters).", "Text Snippets", 48)
        return
    }
    UA_TS_Edit(0, "correction", "", typo)
}

UA_TS_Edit(Entry := 0, Kind := "inline", SelectedText := "", SelectedTrigger := "") {
    global UA_TS_Editor, UA_TS_EditId, UA_TS_Trigger, UA_TS_Body, UA_TS_Kind, UA_TS_Enabled, UA_TS_Apps, UA_TS_ExcludeApps, UA_TS_EditStatus
    if IsObject(UA_TS_Editor)
        UA_TS_Editor.Destroy()
    UA_TS_EditId := IsObject(Entry) ? Entry["id"] : ""
    g := UA_TS_Editor := Gui(, IsObject(Entry) ? "Edit text trigger" : "Add text trigger")
    Theme.ApplyWindow(g)
    g.MarginX := 14, g.MarginY := 14
    g.Add("Text", "xm w620", "Type")
    UA_TS_Kind := g.Add("DropDownList", "xm y+5 w250", ["Inline snippet", "Correction", "Suggestion"])
    kindValue := IsObject(Entry) ? Entry["kind"] : Kind
    UA_TS_Kind.Value := kindValue = "correction" ? 2 : kindValue = "suggestion" ? 3 : 1
    g.Add("Text", "xm y+12 w620", "Inline: automatic. Correction: word ending and case-preserving. Suggestion: Tab to accept.")
    triggerLabel := g.Add("Text", "xm y+10", "Trigger")
    UA_TS_Trigger := g.Add("Edit", "xm y+5 w620 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"), IsObject(Entry) ? Entry["trigger"] : SelectedTrigger)
    bodyLabel := g.Add("Text", "xm y+12", "Replacement text")
    UA_TS_Kind.OnEvent("Change", (*) => UpdateLabels())
    UpdateLabels() {
        triggerLabel.Text := UA_TS_Kind.Value = 2 ? "Mistyped word" : "Trigger"
        bodyLabel.Text := UA_TS_Kind.Value = 2 ? "Correct spelling" : "Replacement text"
    }
    UpdateLabels()
    UA_TS_Body := g.Add("Edit", "xm y+5 w620 h210 WantTab c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"), IsObject(Entry) ? Entry["text"] : SelectedText)
    g.Add("Text", "xm y+8 w620", "Inline fields: {{date}}, {{time}}, {{clipboard}}. Other text is literal. Corrections preserve typed capitalization.")
    g.Add("Text", "xm y+10", "Only in these apps (optional; comma-separated .exe names)")
    UA_TS_Apps := g.Add("Edit", "xm y+5 w620 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"), IsObject(Entry) ? UA_TS_Join(Entry["apps"]) : "")
    g.Add("Text", "xm y+10", "Exclude in these apps (optional; comma-separated .exe names; exclusion takes priority)")
    UA_TS_ExcludeApps := g.Add("Edit", "xm y+5 w620 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"), IsObject(Entry) ? UA_TS_Join(Entry["excludeApps"]) : "")
    UA_TS_Enabled := g.Add("CheckBox", "xm y+12", "Enabled")
    UA_TS_Enabled.Value := IsObject(Entry) ? Entry["enabled"] : true
    g.Add("Button", "xm y+12 w110 h30", "Save").OnEvent("Click", UA_TS_SaveEditor)
    g.Add("Button", "x+10 w110 h30", "Cancel").OnEvent("Click", UA_TS_CloseEditor)
    UA_TS_EditStatus := g.Add("Text", "xm y+10 w620 h44")
    g.OnEvent("Close", UA_TS_CloseEditor)
    g.OnEvent("Escape", UA_TS_CloseEditor)
    Theme.ApplyControls(g)
    g.Show()
    UA_TS_Trigger.Focus()
}

UA_TS_CloseEditor(*) {
    global UA_TS_Editor, UA_TS_EditStatus
    if IsObject(UA_TS_Editor)
        try UA_TS_Editor.Destroy()
    UA_TS_Editor := 0, UA_TS_EditStatus := 0
}

UA_TS_SaveEditor(*) {
    global UA_TS_Entries, UA_TS_EditId, UA_TS_Trigger, UA_TS_Body, UA_TS_Kind, UA_TS_Enabled, UA_TS_Apps, UA_TS_ExcludeApps, UA_TS_EditStatus
    id := UA_TS_EditId != "" ? UA_TS_EditId : A_Now "_" A_TickCount "_" Random(1000, 9999)
    apps := []
    for app in StrSplit(UA_TS_Apps.Value, ",")
        if Trim(app) != ""
            apps.Push(Trim(app))
    excludeApps := []
    for app in StrSplit(UA_TS_ExcludeApps.Value, ",")
        if Trim(app) != ""
            excludeApps.Push(Trim(app))
    entry := Map("id", id, "trigger", UA_TS_Trigger.Value, "kind", UA_TS_Kind.Value = 2 ? "correction" : UA_TS_Kind.Value = 3 ? "suggestion" : "inline",
        "text", UA_TS_Body.Value, "enabled", !!UA_TS_Enabled.Value, "apps", apps, "excludeApps", excludeApps)
    entries := []
    for existing in UA_TS_Entries
        if existing["id"] != id
            entries.Push(existing)
    entries.Push(entry)
    try UA_TS_Commit(entries)
    catch as err {
        UA_Diag_Record("Text Snippets", "Save snippet", err)
        ; Keep the editor open for validation/registration errors, but do not
        ; crash when a previously closed GUI has destroyed its status control.
        if IsObject(UA_TS_EditStatus)
            try UA_TS_EditStatus.Text := err.Message
        return
    }
    savedKind := entry["kind"]
    UA_TS_CloseEditor()
    ; Keep the newly saved item visible even when its kind was changed.
    global UA_TS_Tabs
    if IsObject(UA_TS_Tabs)
        UA_TS_Tabs.Value := savedKind = "correction" ? 2 : savedKind = "suggestion" ? 3 : 1
    ; A saved entry must not be reported as failed because its manager was closed.
    try UA_TS_Populate()
    catch as err
        UA_Diag_Record("Text Snippets", "Refresh snippet library", err)
}

UA_TS_ToggleEntry(Ctrl, Row, Checked) {
    global UA_TS_Building, UA_TS_Rows, UA_TS_Entries, UA_TS_Status
    if UA_TS_Building || Row < 1 || Row > UA_TS_Rows.Length
        return
    existing := UA_TS_Find(UA_TS_Rows[Row])
    if !IsObject(existing) || existing["enabled"] = !!Checked
        return
    entries := []
    for entry in UA_TS_Entries {
        copy := entry.Clone()
        if copy["id"] = UA_TS_Rows[Row]
            copy["enabled"] := !!Checked
        entries.Push(copy)
    }
    try UA_TS_Commit(entries)
    catch as err {
        UA_TS_Populate()
        UA_TS_Status.Text := err.Message
    }
}

UA_TS_DeleteSelected(*) {
    global UA_TS_List, UA_TS_Rows, UA_TS_Entries, UA_TS_Status
    row := UA_TS_List.GetNext()
    if !row || row > UA_TS_Rows.Length
        return
    entries := []
    for entry in UA_TS_Entries
        if entry["id"] != UA_TS_Rows[row]
            entries.Push(entry)
    try {
        UA_TS_Commit(entries)
        UA_TS_Populate()
    } catch as err
        UA_TS_Status.Text := err.Message
}


; Active only for a pending suggestion. All other Tab presses are untouched.
#HotIf UA_TS_SuggestionActive()
Tab::UA_TS_AcceptSuggestion()
~LButton::UA_TS_DismissSuggestion()
~RButton::UA_TS_DismissSuggestion()
#HotIf
