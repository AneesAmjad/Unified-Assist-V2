; Quick Lookup — on-demand native dictionary results and external web/AI handoff.
; No embedded browser, paid AI API or background lookup activity.
global UA_QL_Gui := 0
global UA_QL_Query := 0
global UA_QL_Status := 0
global UA_QL_Results := 0
global UA_QL_Request := 0
global UA_QL_RequestStarted := 0

UA_QL_Show(hwnd := 0, *) {
    global UA_QL_Gui, UA_QL_Query, UA_QL_Status, UA_QL_Results
    if !UA_ModuleEnabled("Quick Lookup")
        return false
    selected := UA_TX_GetSelectedText(hwnd, 1600)
    if IsObject(UA_QL_Gui) {
        changed := selected != "" && selected != UA_QL_Query.Value
        if changed {
            UA_QL_Query.Value := selected
            UA_QL_ResetResults()
        }
        UA_QL_Gui.Show()
        UA_QL_Query.Focus()
        if changed && UA_QL_CanAutoSearch(selected)
            UA_QL_Open(1)
        return true
    }
    g := UA_QL_Gui := Gui(, "Quick Lookup")
    Theme.ApplyWindow(g)
    g.MarginX := 14, g.MarginY := 14
    g.SetFont("s9", "Segoe UI")
    g.AddText("xm w525", "Select text or enter a word, phrase, or question.")
    UA_QL_Query := g.AddEdit("xm y+8 w525 h48 Multi +VScroll c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Input"), selected)
    ; Provider buttons execute directly. No dropdown, second confirmation or
    ; embedded browser is needed for the existing external providers.
    g.AddButton("xm y+12 w128 h31 Default", "Dictionary").OnEvent("Click", UA_QL_Open.Bind(1))
    g.AddButton("x+6 w96 h31", "Web").OnEvent("Click", UA_QL_Open.Bind(2))
    g.AddButton("x+6 w137 h31", "ChatGPT").OnEvent("Click", UA_QL_Open.Bind(3))
    g.AddButton("x+6 w146 h31", "Gemini").OnEvent("Click", UA_QL_Open.Bind(4))
    UA_QL_Status := g.AddText("xm y+11 w525 h35 c" Theme.Get("TextSecondary"), "")
    g.AddText("xm y+7 w525", "Dictionary results")
    UA_QL_Results := g.AddEdit("xm y+5 w525 h355 ReadOnly Multi +VScroll c"
        Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
    g.OnEvent("Close", UA_QL_Close)
    g.OnEvent("Escape", UA_QL_Close)
    UA_QL_ResetResults()
    Theme.ApplyControls(g)
    g.Show("w555")
    UA_QL_Query.Focus()
    if UA_QL_CanAutoSearch(selected)
        UA_QL_Open(1)
    return true
}

; Automatic network lookup is limited to an explicit short text selection.
UA_QL_CanAutoSearch(selected) {
    selected := Trim(selected)
    return selected != "" && StrLen(selected) <= 80
        && !InStr(selected, "`n") && !InStr(selected, "`r")
}

UA_QL_ResetResults() {
    global UA_QL_Status, UA_QL_Results
    UA_QL_CancelRequest()
    if IsObject(UA_QL_Status)
        UA_QL_Status.Text := "Dictionary results appear below. Other providers open in your default browser."
    if IsObject(UA_QL_Results)
        UA_QL_Results.Value := "Select a term to look up automatically, or type a word and click Dictionary."
}

UA_QL_Encode(value) {
    ; UTF-8 percent encoding for query strings. Never concatenate raw user text.
    size := StrPut(value, "UTF-8")
    bytes := Buffer(size, 0)
    StrPut(value, bytes, "UTF-8")
    encoded := ""
    loop size - 1 {
        byte := NumGet(bytes, A_Index - 1, "UChar")
        if (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
            || (byte >= 0x30 && byte <= 0x39) || byte = 45 || byte = 46
            || byte = 95 || byte = 126
            encoded .= Chr(byte)
        else
            encoded .= "%" Format("{:02X}", byte)
    }
    return encoded
}

UA_QL_Url(provider, query) {
    switch provider {
        case 1:
            return "https://api.dictionaryapi.dev/api/v2/entries/en/" UA_QL_Encode(query)
        case 2:
            return query = "" ? "https://www.google.com/" : "https://www.google.com/search?q=" UA_QL_Encode(query)
        case 3:
            return "https://chatgpt.com/"
        case 4:
            return "https://gemini.google.com/"
        default:
            throw ValueError("Unknown Quick Lookup provider.")
    }
}

UA_QL_Open(provider := 1, *) {
    global UA_QL_Query, UA_QL_Status
    if !UA_ModuleEnabled("Quick Lookup")
        return false
    query := Trim(UA_QL_Query.Value)
    if StrLen(query) > 1600 {
        UA_QL_Status.Text := "Query is too long (maximum 1,600 characters)."
        return false
    }
    try {
        if provider = 1 {
            if query = "" {
                UA_QL_Status.Text := "Enter or select a word before searching the dictionary."
                return false
            }
            if StrLen(query) > 80 || InStr(query, Chr(10)) || InStr(query, Chr(13)) {
                UA_QL_Status.Text := "Dictionary lookup expects a word or short term (80 characters maximum)."
                return false
            }
            return UA_QL_StartDictionary(query)
        }
        UA_QL_CancelRequest()
        if provider >= 3 && query != ""
            A_Clipboard := query
        Run(UA_QL_Url(provider, query))
        UA_QL_Status.Text := provider >= 3
            ? (query != "" ? "Opened the AI website. Paste the copied query with Ctrl+V." : "Opened the AI website.")
            : "Web search opened in your default browser."
        return true
    } catch as err {
        UA_QL_Status.Text := "Could not open the search: " err.Message
        UA_Diag_Record("Quick Lookup", "Open provider", err)
        return false
    }
}

UA_QL_Close(*) {
    global UA_QL_Gui, UA_QL_Query, UA_QL_Status, UA_QL_Results
    UA_QL_CancelRequest()
    if IsObject(UA_QL_Gui)
        try UA_QL_Gui.Destroy()
    UA_QL_Gui := 0, UA_QL_Query := 0, UA_QL_Status := 0, UA_QL_Results := 0
}

; Requests start on a Dictionary button click or once when a short selection opens.
; MSXML downloads asynchronously; the timer polls readyState.
UA_QL_StartDictionary(query) {
    global UA_QL_Request, UA_QL_RequestStarted, UA_QL_Status, UA_QL_Results
    UA_QL_CancelRequest()
    try {
        lookupHttp := ComObject("Msxml2.ServerXMLHTTP.6.0")
        lookupHttp.setTimeouts(2000, 2000, 4000, 4000)
        lookupHttp.open("GET", UA_QL_Url(1, query), true)
        lookupHttp.setRequestHeader("Accept", "application/json")
        lookupHttp.send()
        UA_QL_Request := lookupHttp
        UA_QL_RequestStarted := A_TickCount
        UA_QL_Status.Text := "Looking up " query "..."
        UA_QL_Results.Value := "Fetching dictionary definitions..."
        SetTimer(UA_QL_CheckResponse, 150)
        return true
    } catch as err {
        UA_QL_CancelRequest()
        UA_QL_Status.Text := "Dictionary lookup could not start."
        UA_QL_Results.Value := "Check your internet connection or use Web search."
        UA_Diag_Record("Quick Lookup", "Start dictionary lookup", err)
        return false
    }
}

UA_QL_CheckResponse() {
    global UA_QL_Request, UA_QL_RequestStarted, UA_QL_Gui, UA_QL_Status, UA_QL_Results
    if !IsObject(UA_QL_Request) {
        SetTimer(UA_QL_CheckResponse, 0)
        return
    }
    if A_TickCount - UA_QL_RequestStarted > 8000 {
        UA_QL_CancelRequest()
        UA_QL_Status.Text := "Dictionary lookup timed out."
        UA_QL_Results.Value := "Check your connection or use Web search."
        return
    }
    try {
        if UA_QL_Request.readyState != 4
            return
        lookupStatus := UA_QL_Request.status
        lookupBody := lookupStatus = 200 ? UA_QL_Request.responseText : ""
        UA_QL_CancelRequest()
        if !IsObject(UA_QL_Gui)
            return
        if lookupStatus = 404 {
            UA_QL_Status.Text := "No dictionary entry found."
            UA_QL_Results.Value := "Try another spelling, or use Web search for names and longer phrases."
            return
        }
        if lookupStatus != 200
            throw Error("Dictionary provider returned HTTP " lookupStatus ".")
        if StrLen(lookupBody) > 250000
            throw Error("Dictionary response was unexpectedly large.")
        dictionaryEntries := Json.parse(lookupBody, false, true)
        UA_QL_Results.Value := UA_QL_FormatDictionary(dictionaryEntries)
        UA_QL_Status.Text := "Dictionary result loaded. Select text in the results box to copy it."
    } catch as err {
        UA_QL_CancelRequest()
        if IsObject(UA_QL_Results) {
            UA_QL_Status.Text := "Could not load dictionary definitions."
            UA_QL_Results.Value := "The provider may be unavailable. Try Web search."
        }
        UA_Diag_Record("Quick Lookup", "Read dictionary response", err)
    }
}

UA_QL_CancelRequest(*) {
    global UA_QL_Request, UA_QL_RequestStarted
    SetTimer(UA_QL_CheckResponse, 0)
    if IsObject(UA_QL_Request) {
        lookupHttp := UA_QL_Request
        UA_QL_Request := 0
        try lookupHttp.abort()
    }
    UA_QL_Request := 0, UA_QL_RequestStarted := 0
}

; Collect de-duplicated related words from both meaning and definition data.
UA_QL_DictionaryRelated(entries, kind, limit := 10) {
    terms := [], seen := Map()
    for entry in entries {
        if !(entry is Map)
            continue
        for meaning in entry.Get("meanings", []) {
            if !(meaning is Map)
                continue
            UA_QL_AddRelated(terms, seen, meaning.Get(kind, []), limit)
            for definition in meaning.Get("definitions", []) {
                if definition is Map
                    UA_QL_AddRelated(terms, seen, definition.Get(kind, []), limit)
            }
        }
    }
    return terms
}

UA_QL_AddRelated(terms, seen, candidates, limit) {
    if !(candidates is Array)
        return
    for candidate in candidates {
        if Type(candidate) != "String"
            continue
        term := Trim(candidate)
        if term = "" || seen.Has(StrLower(term))
            continue
        seen[StrLower(term)] := true
        if terms.Length < limit
            terms.Push(term)
    }
}

UA_QL_RelatedLabel(terms) {
    if !terms.Length
        return "Not listed"
    label := ""
    for term in terms
        label .= (label = "" ? "" : ", ") term
    return label
}

; Show word relationships before definitions, as native read-only plain text.
UA_QL_FormatDictionary(dictionaryEntries) {
    if !(dictionaryEntries is Array)
        return "No definitions available."
    content := "", foundEntry := false
    for entry in dictionaryEntries {
        if !(entry is Map)
            continue
        content := entry.Get("word", "Dictionary result")
        phonetic := entry.Get("phonetic", "")
        if phonetic = "" {
            for phoneticEntry in entry.Get("phonetics", []) {
                if phoneticEntry is Map && phoneticEntry.Get("text", "") != "" {
                    phonetic := phoneticEntry["text"]
                    break
                }
            }
        }
        if phonetic != ""
            content .= "   " phonetic
        foundEntry := true
        break
    }
    if !foundEntry
        return "No definitions available."
    synonyms := UA_QL_DictionaryRelated(dictionaryEntries, "synonyms")
    antonyms := UA_QL_DictionaryRelated(dictionaryEntries, "antonyms")
    content .= "`n`nSynonyms: " UA_QL_RelatedLabel(synonyms)
    content .= "`nAntonyms: " UA_QL_RelatedLabel(antonyms)
    content .= "`n`nDefinitions"
    displayed := 0
    for entry in dictionaryEntries {
        if !(entry is Map)
            continue
        for meaning in entry.Get("meanings", []) {
            if !(meaning is Map)
                continue
            partOfSpeech := meaning.Get("partOfSpeech", "")
            if partOfSpeech != ""
                content .= "`n`n" StrTitle(partOfSpeech)
            for definition in meaning.Get("definitions", []) {
                if !(definition is Map) || definition.Get("definition", "") = ""
                    continue
                displayed++
                content .= "`n" displayed ". " definition["definition"] "`n"
                if definition.Get("example", "") != ""
                    content .= "   Example: " definition["example"] "`n"
                if displayed >= 8
                    break
            }
            if displayed >= 8
                break
        }
        if displayed >= 8
            break
    }
    if displayed = 0
        content .= "`nNo definitions available for this term."
    return SubStr(RTrim(content, "`n") "`n`nSource: Free Dictionary API / Wiktionary contributors", 1, 6000)
}
