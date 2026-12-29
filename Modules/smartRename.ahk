; Smart Rename: one planner and executor for all entry points.
global UA_SR_Active := 0
global UA_SR_LastBatch := []
global UA_SR_TranslationCache := Map()
global UA_SR_TranslationCacheOrder := []
global UA_SR_CacheLoaded := false
global UA_SR_CacheDirty := false
global UA_SR_TranslationCooldown := 0
global UA_SR_RateLimitDelay := 0
global UA_SR_LastRequest := 0

UA_SR_Options() {
    global UA_MM_ConfigFile
    return Map("recursive", IniRead(UA_MM_ConfigFile, "SmartRename", "Recursive", "1") = "1",
        "strategy", UA_SR_Strategy(IniRead(UA_MM_ConfigFile, "SmartRename", "Strategy", "Balanced")),
        "case", IniRead(UA_MM_ConfigFile, "SmartRename", "Case", "Original"),
        "ruleOverrides", IniRead(UA_MM_ConfigFile, "SmartRename", "RuleOverrides", ""),
        "maxLength", IniRead(UA_MM_ConfigFile, "SmartRename", "MaxLength", "0"),
        "language", IniRead(UA_MM_ConfigFile, "SmartRename", "Language", "en"),
        "separator", IniRead(UA_MM_ConfigFile, "SmartRename", "Separator", "Space"),
        "protected", IniRead(UA_MM_ConfigFile, "SmartRename", "Protected", "UAE,EN,SKU,OL"),
        "remove", IniRead(UA_MM_ConfigFile, "SmartRename", "RemoveWords", ""),
        "parent", IniRead(UA_MM_ConfigFile, "SmartRename", "ParentWords", "0") = "1",
        "preview", IniRead(UA_MM_ConfigFile, "SmartRename", "AutoPreview", "1") = "1",
        "sourceLanguage", IniRead(UA_MM_ConfigFile, "SmartRename", "SourceLanguage", "zh-CN"),
        "consent", IniRead(UA_MM_ConfigFile, "SmartRename", "MyMemoryConsent", "0") = "1")
}

UA_SR_SaveOptions(opts) {
    global UA_MM_ConfigFile
    for pair in [["recursive","Recursive"], ["strategy","Strategy"], ["case","Case"], ["ruleOverrides","RuleOverrides"], ["maxLength","MaxLength"], ["language","Language"],
        ["separator","Separator"], ["protected","Protected"], ["remove","RemoveWords"], ["parent","ParentWords"], ["preview","AutoPreview"], ["sourceLanguage","SourceLanguage"], ["consent","MyMemoryConsent"]]
        IniWrite(opts[pair[1]], UA_MM_ConfigFile, "SmartRename", pair[2])
}

UA_SR_Open(mode := "all", sourceHwnd := 0, selectedOverride := 0) {
    global UA_SR_Active
    if !UA_ModuleEnabled("Folder Management")
        return
    if IsObject(UA_SR_Active) {
        UA_SR_Active.win.Show()
        return
    }
    paths := IsObject(selectedOverride) ? selectedOverride : GetSelectedFilesUniversal(sourceHwnd)
    if !paths.Length && mode != "settings" {
        MsgBox("Select files or folders in Explorer first.", "Smart Rename", 48)
        return
    }
    UA_SR_Active := UA_SR_Window(paths, mode)
    UA_SR_Active.Start()
}

UA_SR_Collect(paths, scope, recursive, tick) {
    out := [], seen := Map()
    for path in paths
        UA_SR_CollectOne(path, scope, recursive, seen, out, tick)
    ; Explicitly selected descendants can appear before OR after their parent
    ; in Explorer. Bucket by path depth so both recursive and shallow batches
    ; always execute descendants first, independently of selection order.
    buckets := Map(), deepest := 0, ordered := []
    for item in out {
        depth := StrSplit(item.path, "\").Length
        if !buckets.Has(depth)
            buckets[depth] := []
        buckets[depth].Push(item)
        deepest := Max(deepest, depth)
    }
    loop deepest {
        depth := deepest - A_Index + 1
        if buckets.Has(depth) {
            for item in buckets[depth]
                ordered.Push(item)
        }
    }
    return ordered
}

UA_SR_CollectOne(path, scope, recursive, seen, out, tick) {
    attrs := FileExist(path)
    if !attrs || InStr(attrs, "L")
        return
    if RegExMatch(path, "i)^(?:[A-Z]:\\?|\\\\[^\\]+\\[^\\]+\\?)$")
        throw Error("Select a folder below the drive or network-share root.")
    path := RTrim(path, "\")
    key := StrLower(path)
    if seen.Has(key)
        return
    seen[key] := true
    tick.Call()
    folder := InStr(attrs, "D") != 0
    if folder && recursive {
        ; Never descend through junctions/symlinks; visit descendants before parents.
        Loop Files, path "\*", "FD"
            UA_SR_CollectOne(A_LoopFileFullPath, scope, true, seen, out, tick)
    }
    if (folder && scope != "Files") || (!folder && scope != "Folders")
        out.Push({path:path, folder:folder})
}

UA_SR_ValidLeaf(name) {
    if name = "" || StrLen(name) > 255 || RegExMatch(name, "[\x00-\x1f<>:" Chr(34) "/\\|?*]")
        return false
    if RegExMatch(name, "[ .]$") || RegExMatch(name, "i)^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$)")
        return false
    return true
}

UA_SR_Protected(word, opts) {
    ; Protect product/model tokens containing both digits and letters, and explicit words.
    for term in StrSplit(opts["protected"], ",") {
        if Trim(term) != "" && StrLower(Trim(term)) = StrLower(word)
            return true
        if InStr(Trim(term), " ") {
            for part in StrSplit(Trim(term), " ") {
                if StrLower(part) = StrLower(word)
                    return true
            }
        }
    }
    if RegExMatch(word, "i)^(?:v(?:er(?:sion)?)?\.?\d+(?:\.\d+)*|\d{3,5}x\d{3,5}|\d{3,4}p)$")
        return false
    return RegExMatch(word, "i)^(?=[a-z0-9.-]*[a-z])(?=[a-z0-9.-]*\d)[a-z0-9.-]+$") != 0
}

UA_SR_Words(textValue) {
    words := [], pos := 1
    while (found := RegExMatch(textValue, "[\p{L}\p{M}\p{N}]+", &match, pos)) {
        words.Push({text:match[0], start:found, len:StrLen(match[0])})
        pos := found + StrLen(match[0])
    }
    return words
}

UA_SR_MarkPhrase(words, phrase, marked, protected := 0, parentOnly := false) {
    terms := UA_SR_Words(phrase)
    if !terms.Length || words.Length < terms.Length
        return
    Loop words.Length - terms.Length + 1 {
        first := A_Index, matches := true
        for offset, term in terms {
            idx := first + offset - 1
            if StrLower(words[idx].text) != StrLower(term.text)
                || (IsObject(protected) && protected.Has(idx))
                || (parentOnly && RegExMatch(words[idx].text, "\d")) {
                matches := false
                break
            }
        }
        if matches {
            Loop terms.Length
                marked[first + A_Index - 1] := true
        }
    }
}

UA_SR_RemoveWords(stem, parentName, opts, sep) {
    words := UA_SR_Words(stem)
    if !words.Length
        return stem
    protected := Map(), removed := Map()
    for term in StrSplit(opts["protected"], ",")
        UA_SR_MarkPhrase(words, Trim(term), protected)
    ; Protect model tokens individually. Ordinary words beside a year/number
    ; are still removable (Movies-2026 -> 2026). Short hyphenated model
    ; prefixes such as SM-A546E and AB-123 stay intact.
    for idx, word in words {
        if UA_SR_Protected(word.text, opts)
            protected[idx] := true
    }
    pos := 1
    while (found := RegExMatch(stem, "i)(?<![\p{L}\p{M}\p{N}])[a-z]{1,4}-[a-z]*\d+[a-z0-9]*(?![\p{L}\p{M}\p{N}])", &match, pos)) {
        finish := found + StrLen(match[0])
        for idx, word in words {
            if word.start >= found && word.start < finish
                protected[idx] := true
        }
        pos := finish
    }
    if opts["parent"] {
        ; Match individual whole tokens, not the entire parent name or substrings.
        ; Explicitly selected redundant-word cleanup is independent of strategy.
        parentSet := Map(), parentSet.CaseSense := "Off"
        for parentWord in UA_SR_Words(parentName)
            parentSet[parentWord.text] := true
        for idx, word in words {
            if parentSet.Has(word.text) && !protected.Has(idx) && !RegExMatch(word.text, "\d")
                removed[idx] := true
        }
    }
    for term in StrSplit(opts.Get("remove", ""), ",")
        UA_SR_MarkPhrase(words, Trim(term), removed, protected)
    if !removed.Count || removed.Count = words.Length
        return stem
    ; Only rebuild across removed tokens; preserve untouched punctuation and model names.
    output := "", previous := 0
    for idx, word in words {
        if removed.Has(idx)
            continue
        if !previous {
            if idx = 1
                output := SubStr(stem, 1, word.start - 1)
        } else if idx = previous + 1 {
            previousEnd := words[previous].start + words[previous].len
            output .= SubStr(stem, previousEnd, word.start - previousEnd)
        } else
            output .= sep
        output .= word.text
        previous := idx
    }
    if previous = words.Length
        output .= SubStr(stem, words[previous].start + words[previous].len)
    return output
}

UA_SR_AncestorNames(parentPath) {
    ; Strip the volume identifier (including UNC server/share). Only actual
    ; ancestor folder names participate; never the filename or proposed paths.
    pathText := RTrim(StrReplace(parentPath, "/", "\"), "\")
    pathText := RegExReplace(pathText, "i)^\\\\\?\\UNC\\", "\\")
    pathText := RegExReplace(pathText, "i)^\\\\\?\\(?=[A-Z]:)", "")
    if SubStr(pathText, 1, 2) = "\\"
        return RegExReplace(pathText, "^\\\\[^\\]+\\[^\\]+(?:\\|$)", "")
    return RegExReplace(pathText, "i)^[A-Z]:(?:\\|$)", "")
}

UA_SR_NameParts(item) {
    SplitPath(RTrim(item.path, "\"), &original, &parentPath, &ext, &stem)
    if item.folder || stem = ""
        stem := original, ext := ""
    parentName := RegExReplace(RTrim(parentPath, "\"), "^.*\\", "")
    return {original:original, parent:parentPath, parentName:parentName,
        ancestorNames:UA_SR_AncestorNames(parentPath), stem:stem, ext:ext}
}

UA_SR_AddText(stem, opts) {
    extra := opts.Get("addText", "")
    if extra = ""
        return stem
    switch opts.Get("addPosition", "Beginning") {
        case "Beginning":
            return extra stem
        case "End":
            return stem extra
        case "Character position":
            raw := opts.Get("addIndex", "1")
            if !RegExMatch(raw, "^\d+$") || StrLen(raw) > 4 || Integer(raw) < 1
                throw Error("Enter a character position of 1 or greater.")
            idx := Min(Integer(raw), StrLen(stem) + 1)
            ; Avoid breaking a UTF-16 surrogate pair.
            if idx > 1 && idx <= StrLen(stem) && Ord(SubStr(stem, idx, 1)) >= 0xDC00
                && Ord(SubStr(stem, idx, 1)) <= 0xDFFF
                idx++
            return SubStr(stem, 1, idx - 1) extra SubStr(stem, idx)
    }
    return stem
}

UA_SR_Strategy(value) {
    return value = "Clean" ? "Light" : (value = "Light" || value = "Balanced" || value = "Aggressive" ? value : "Balanced")
}

UA_SR_Rules(opts) {
    strategy := UA_SR_Strategy(opts["strategy"])
    rules := Map("duplicates", true, "allDuplicates", strategy = "Aggressive",
        "junk", strategy != "Light", "resolutions", strategy != "Light", "versions", strategy != "Light",
        "filler", strategy = "Aggressive", "numbers", false, "dates", false, "brackets", false)
    for entry in StrSplit(opts.Get("ruleOverrides", ""), ",") {
        pair := StrSplit(entry, "=")
        if pair.Length = 2 && rules.Has(pair[1]) && (pair[2] = "0" || pair[2] = "1")
            rules[pair[1]] := pair[2] = "1"
    }
    return rules
}

UA_SR_DateOnly(textValue) {
    ; Preserve date/time-only and numeric-only names, including common month
    ; abbreviations and ISO/compact dates. Explicit text insertion still works.
    value := Trim(textValue)
    return RegExMatch(value, "^[\d\s_.:()-]+$") != 0
        || (RegExMatch(value, "\d") && RegExMatch(value,
            "i)^(?:(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?|am|pm)|[\d\s_.:()-])+$"))
}

UA_SR_Kind(word) {
    if RegExMatch(word, "i)^(?:\d{3,5}x\d{3,5}|\d{3,4}p)$")
        return "resolution"
    if RegExMatch(word, "i)^v(?:er(?:sion)?)?\.?\d+(?:\.\d+)*$")
        return "version"
    if RegExMatch(word, "^(?:19|20)\d{2}(?:[-.](?:0?[1-9]|1[0-2])[-.](?:0?[1-9]|[12]\d|3[01])|(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01]))$")
        return "date"
    if RegExMatch(word, "i)^(?:final|draft|copy|preview|export|rendered)$")
        return "junk"
    if RegExMatch(word, "i)^(?:file|image|photo|picture|item|product|the|and|of|for|with)$")
        return "filler"
    if RegExMatch(word, "^\d+$")
        return "number"
    return "name"
}

UA_SR_Case(textValue, opts) {
    casing := opts.Get("case", "Original")
    if casing = "Original"
        return textValue
    pos := 1, output := "", first := true
    while (found := RegExMatch(textValue, "[\p{L}\p{M}\p{N}]+(?:[.-][\p{L}\p{M}\p{N}]+)*", &match, pos)) {
        output .= SubStr(textValue, pos, found - pos)
        word := match[0]
        if !UA_SR_Protected(word, opts) {
            switch casing {
                case "Uppercase": word := StrUpper(word)
                case "Lowercase": word := StrLower(word)
                case "Title Case": word := StrTitle(word)
                case "Sentence case": word := first ? StrUpper(SubStr(word, 1, 1)) StrLower(SubStr(word, 2)) : StrLower(word)
            }
        }
        output .= word
        first := false
        pos := found + StrLen(match[0])
    }
    return output SubStr(textValue, pos)
}

UA_SR_Chunks(stem) {
    chunks := [], pos := 1
    ; Keep internal single hyphens and dots (model codes, dates, versions).
    while (found := RegExMatch(stem, "(?:[^\s_-]|(?<!-)-(?!-))+", &match, pos)) {
        word := match[0]
        if !RegExMatch(word, "^[-]+$")
            chunks.Push({text:word, start:found, len:StrLen(word)})
        pos := found + StrLen(word)
    }
    return chunks
}

UA_SR_JoinChunks(stem, chunks, kept, sep, originalSep) {
    output := "", prev := 0
    for idx in kept {
        word := chunks[idx]
        if prev {
            gapStart := chunks[prev].start + chunks[prev].len
            gap := SubStr(stem, gapStart, word.start - gapStart)
            if originalSep {
                if idx != prev + 1
                    gap := RegExMatch(gap, "^[\s_-]+", &separatorMatch) ? separatorMatch[0] : " "
                if gap = ""
                    gap := " "
                output .= gap
            } else
                output .= sep
        }
        output .= word.text
        prev := idx
    }
    return output
}

UA_SR_BracketCleanup(stem, opts) {
    ; Remove only complete bracket groups, never a group containing a protected
    ; identifier. Unmatched brackets remain untouched.
    output := "", pos := 1
    while (found := RegExMatch(stem, "\([^()]*\)|\[[^\[\]]*\]|\{[^{}]*\}", &match, pos)) {
        output .= SubStr(stem, pos, found - pos)
        keep := false
        for word in UA_SR_Words(match[0]) {
            if UA_SR_Protected(word.text, opts) {
                keep := true
                break
            }
        }
        if keep
            output .= match[0]
        pos := found + StrLen(match[0])
    }
    return Trim(output SubStr(stem, pos), " _-")
}

UA_SR_Transform(stem, parentName, mode, opts) {
    sep := opts["separator"] = "Underscore" ? "_" : opts["separator"] = "Hyphen" ? "-" : " "
    if mode = "replace" {
        if opts["find"] = ""
            throw Error("Enter text to find.")
        return UA_SR_AddText(Trim(StrReplace(stem, opts["find"], opts["replace"], false), " "), opts)
    }
    originalStem := stem
    rules := UA_SR_Rules(opts)
    ; Legacy saved Clean launcher now uses the Light preset.
    if mode = "clean" {
        legacyOpts := opts.Clone(), legacyOpts["strategy"] := "Light", legacyOpts["ruleOverrides"] := ""
        rules := UA_SR_Rules(legacyOpts)
    }
    originalSep := opts["separator"] = "Original"
    ; Preserve pure date/number labels before optional path/word rules. Explicit
    ; removals remain available, but automatic metadata removal cannot erase
    ; the sole identity of an item.
    dateOnly := UA_SR_DateOnly(stem)
    stem := UA_SR_RemoveWords(stem, parentName, opts, sep)
    if dateOnly
        return UA_SR_AddText(stem, opts)
    ; Keep a protected token intact even if it occurs inside brackets.
    if rules["brackets"] {
        candidate := UA_SR_BracketCleanup(stem, opts)
        if candidate != "" && !UA_SR_DateOnly(candidate) && UA_SR_Words(candidate).Length
            stem := candidate
    }
    chunks := UA_SR_Chunks(stem), kept := [], seen := Map(), meaningful := 0
    for item in chunks {
        kind := UA_SR_Kind(item.text)
        if kind = "name" || UA_SR_Protected(item.text, opts)
            meaningful++
        else if kind = "filler"
            meaningful++
    }
    for idx, item in chunks {
        word := item.text, key := StrLower(word), kind := UA_SR_Kind(word)
        protectedWord := UA_SR_Protected(word, opts)
        ; Metadata is removable only if a real descriptive name will remain.
        ; Short ordinary titles do not lose meaningful generic words.
        if !protectedWord && meaningful > 0 {
            if (kind = "junk" && rules["junk"] && idx > 1)
                || (kind = "resolution" && rules["resolutions"])
                || (kind = "version" && rules["versions"] && idx = chunks.Length)
                || (kind = "date" && rules["dates"])
                || (kind = "number" && rules["numbers"])
                || (kind = "filler" && rules["filler"] && meaningful >= 3)
                continue
        }
        if !protectedWord && rules["duplicates"] && (rules["allDuplicates"] ? seen.Has(key)
            : (kept.Length && StrLower(chunks[kept[kept.Length]].text) = key))
            continue
        kept.Push(idx), seen[key] := true
    }
    joined := UA_SR_JoinChunks(stem, chunks, kept, sep, originalSep)
    if joined = "" || (UA_SR_DateOnly(joined) && !UA_SR_DateOnly(stem))
        joined := stem
    ; Do not truncate arbitrary characters or protected identifiers. A maximum
    ; is a safety target: remove trailing unprotected whole tokens only.
    limit := opts.Get("maxLength", "0")
    if RegExMatch(limit, "^\d{1,3}$") && Integer(limit) > 0 && StrLen(joined) > Integer(limit) {
        limit := Integer(limit)
        shorten := UA_SR_Chunks(joined), keepShort := []
        for idx, item in shorten
            keepShort.Push(idx)
        shortened := joined
        while keepShort.Length > 1 && StrLen(shortened) > limit {
            tail := shorten[keepShort[keepShort.Length]].text
            if UA_SR_Protected(tail, opts) || UA_SR_Kind(tail) = "date" || UA_SR_Kind(tail) = "number"
                break
            keepShort.Pop()
            shortened := UA_SR_JoinChunks(joined, shorten, keepShort, sep, originalSep)
        }
        if StrLen(shortened) <= limit
            joined := shortened
        else
            throw Error("Maximum length would cut a protected or essential name.")
    }
    return UA_SR_AddText(UA_SR_Case(joined, opts), opts)
}

UA_SR_Csv(path) {
    if !FileExist(path)
        throw Error("Select a CSV mapping file.")
    mapping := Map(), mapping.CaseSense := "Off"
    lineNo := 0
    for line in StrSplit(FileRead(path, "UTF-8"), Chr(10), Chr(13)) {
        if Trim(line) = ""
            continue
        lineNo++, fields := []
        Loop Parse, line, "CSV"
            fields.Push(A_LoopField)
        if fields.Length < 2
            throw Error("CSV row " lineNo " needs two columns.")
        if lineNo = 1
            continue
        oldName := Trim(fields[1]), newName := Trim(fields[2])
        if !UA_SR_ValidLeaf(oldName) || !UA_SR_ValidLeaf(newName)
            throw Error("Invalid filename in CSV row " lineNo ". Use names, not paths.")
        if mapping.Has(oldName)
            throw Error("Duplicate CSV source name: " oldName)
        mapping[oldName] := newName
    }
    if !mapping.Count
        throw Error("CSV has no mappings after its header.")
    return mapping
}

class UA_SR_TransportError extends Error {
}

class UA_SR_RateLimitError extends Error {
    __New(retryAfter := "") {
        super.__New("MyMemory returned HTTP 429.")
        this.retryAfter := retryAfter
    }
}

class UA_SR_QuotaError extends Error {
}

UA_SR_PowerShellHttp(phrase, sourceLanguage, targetLanguage, tick) {
    workDir := A_Temp "\UA-Rename-Http-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" Random(100000,999999)
    DirCreate(workDir)
    workerPid := 0
    try {
        ; The command line contains no filename text. Only a short-lived request file.
        FileAppend(phrase, workDir "\request.txt", "UTF-8-RAW")
        FileAppend(sourceLanguage, workDir "\source-language.txt", "UTF-8-RAW")
        FileAppend(targetLanguage, workDir "\language.txt", "UTF-8-RAW")
        Run(UA_PS_TranslationCommand(workDir), , "Hide", &workerPid)
        started := A_TickCount
        while ProcessExist(workerPid) {
            tick.Call()
            if A_TickCount - started > 40000
                throw UA_SR_TransportError("PowerShell translation timed out.")
            Sleep(50)
        }
        if FileExist(workDir "\response.json")
            return FileRead(workDir "\response.json", "UTF-8")
        if FileExist(workDir "\error.txt") {
            detail := StrSplit(FileRead(workDir "\error.txt", "UTF-8"), "`n", "`r", 2)
            if detail[1] = "HTTP 429"
                throw UA_SR_RateLimitError(detail.Length = 2 ? detail[2] : "")
            if InStr(detail[1], "Network error:") = 1
                throw UA_SR_TransportError("PowerShell translation: " detail[1])
            throw Error("PowerShell translation: " detail[1])
        }
        if FileExist(workDir "\launch-error.txt")
            throw UA_SR_TransportError("PowerShell launch: " FileRead(workDir "\launch-error.txt", "UTF-8"))
        throw UA_SR_TransportError("PowerShell exited without a response or diagnostic; check PowerShell restrictions and worker file.")
    } finally {
        if workerPid && ProcessExist(workerPid) {
            try ProcessClose(workerPid)
            try ProcessWaitClose(workerPid, 1)
        }
        try FileDelete(workDir "\request.txt")
        try FileDelete(workDir "\language.txt")
        try FileDelete(workDir "\source-language.txt")
        try FileDelete(workDir "\response.json")
        try FileDelete(workDir "\error.txt")
        try FileDelete(workDir "\launch-error.txt")
        try DirDelete(workDir)
    }
}

UA_SR_MyMemoryResponse(raw) {
    if StrLen(raw) > 250000
        throw Error("MyMemory response was unexpectedly large.")
    data := Json.parse(raw, false, true)
    if !(data is Map)
        throw Error("Unexpected MyMemory response.")
    status := data.Get("responseStatus", 0)
    detail := data.Get("responseDetails", "")
    if data.Get("quotaFinished", false) || (Type(detail) = "String" && RegExMatch(detail, "i)quota|daily limit|available free translations"))
        throw UA_SR_QuotaError("MyMemory daily allowance exhausted; retry after quota resets.")
    if status = 429
        throw UA_SR_RateLimitError()
    if status != 200
        throw Error("MyMemory response status " status ".")
    payload := data.Get("responseData", 0)
    if !(payload is Map) || Type(payload.Get("translatedText", 0)) != "String"
        throw Error("Unexpected MyMemory translation data.")
    value := payload["translatedText"]
    if RegExMatch(value, "i)^\s*MYMEMORY WARNING")
        throw UA_SR_QuotaError("MyMemory returned a quota warning instead of a translation.")
    value := UA_SR_DecodeEntities(value)
    value := Trim(RegExReplace(value, "[<>:" Chr(34) "/\\|?*\x00-\x1f]", " "))
    if value = ""
        throw Error("Translation returned an empty name.")
    return value
}

UA_SR_DecodeEntities(value) {
    for pair in [["&quot;", Chr(34)], ["&apos;", "'"], ["&#39;", "'"], ["&lt;", "<"], ["&gt;", ">"], ["&nbsp;", " "]]
        value := StrReplace(value, pair[1], pair[2], true)
    pos := 1
    while (found := RegExMatch(value, "i)&#(x[0-9a-f]{1,6}|\d{1,7});", &entity, pos)) {
        entityCodePoint := SubStr(entity[1], 1, 1) = "x" ? Integer("0x" SubStr(entity[1], 2)) : Integer(entity[1])
        if entityCodePoint > 0 && entityCodePoint <= 0x10FFFF && !(entityCodePoint >= 0xD800 && entityCodePoint <= 0xDFFF) {
            replacement := Chr(entityCodePoint)
            value := SubStr(value, 1, found - 1) replacement SubStr(value, found + StrLen(entity[0]))
            pos := found + StrLen(replacement)
        } else
            pos := found + StrLen(entity[0])
    }
    return StrReplace(value, "&amp;", "&", true)
}

UA_SR_RetryAfterSeconds(value) {
    value := Trim(value)
    if RegExMatch(value, "^\d{1,9}$")
        return Integer(value)
    if value = ""
        return 0
    utc := Buffer(16, 0)
    if !DllCall("wininet\InternetTimeToSystemTimeW", "Str", value, "Ptr", utc, "UInt", 0, "Int")
        return 0
    timestamp := Format("{:04}{:02}{:02}{:02}{:02}{:02}", NumGet(utc, 0, "UShort"),
        NumGet(utc, 2, "UShort"), NumGet(utc, 6, "UShort"), NumGet(utc, 8, "UShort"),
        NumGet(utc, 10, "UShort"), NumGet(utc, 12, "UShort"))
    try return Max(0, DateDiff(timestamp, A_NowUTC, "Seconds"))
    return 0
}

UA_SR_CooldownMessage(remaining) {
    return "Local cooldown from an earlier HTTP 429; no request sent. Retry in " remaining "s."
}

UA_SR_RequestTranslation(phrase, sourceLanguage, targetLanguage, network, tick) {
    global UA_SR_TranslationCooldown, UA_SR_RateLimitDelay, UA_SR_LastRequest
    if network["blocked"] != ""
        throw Error(network["blocked"])
    remaining := Ceil((UA_SR_TranslationCooldown - A_TickCount) / 1000)
    if remaining > 0 {
        network["blocked"] := UA_SR_CooldownMessage(remaining)
        throw Error(network["blocked"])
    }
    if StrPut(phrase, "UTF-8") - 1 > 500
        throw Error("Translation segment exceeds MyMemory's 500-byte limit.")
    try {
        while A_TickCount - UA_SR_LastRequest < 250 {
            tick.Call()
            Sleep(25)
        }
        UA_SR_LastRequest := A_TickCount
        raw := UA_SR_PowerShellHttp(phrase, sourceLanguage, targetLanguage, tick)
        translated := UA_SR_MyMemoryResponse(raw)
        network["active"] := "MyMemory"
        network["failures"] := 0
        UA_SR_RateLimitDelay := 0
        return translated
    } catch as err {
        network["failures"] += 1
        if err is UA_SR_QuotaError
            network["blocked"] := err.Message
        else if err is UA_SR_RateLimitError {
            UA_SR_RateLimitDelay := UA_SR_RateLimitDelay ? Min(300, UA_SR_RateLimitDelay * 2) : 30
            delay := Max(UA_SR_RateLimitDelay, UA_SR_RetryAfterSeconds(err.retryAfter))
            UA_SR_TranslationCooldown := A_TickCount + delay * 1000
            network["blocked"] := "MyMemory returned HTTP 429. Retry in " delay "s."
        } else if RegExMatch(err.Message, "i)\b(?:HTTP|status)\s+403\b")
            network["blocked"] := "MyMemory denied the request (403); check the daily allowance."
        else if network["failures"] >= 3
            network["blocked"] := "Translation paused after repeated failures. " err.Message
        if network["blocked"] != ""
            throw Error(network["blocked"])
        throw err
    }
}

UA_SR_CachePath() {
    localRoot := EnvGet("LOCALAPPDATA")
    return (localRoot != "" ? localRoot : A_AppData) "\UnifiedAssist\SmartRename\MyMemoryCache.json"
}

UA_SR_CacheKey(phrase, sourceLanguage, targetLanguage) {
    return sourceLanguage "|" targetLanguage "|" phrase
}

UA_SR_CacheLoad() {
    global UA_SR_CacheLoaded
    if UA_SR_CacheLoaded
        return
    UA_SR_CacheLoaded := true
    cachePath := UA_SR_CachePath()
    try {
        if !FileExist(cachePath) || FileGetSize(cachePath) > 16777216
            return
        entries := Json.parse(FileRead(cachePath, "UTF-8"), false, true)
        if !(entries is Array)
            return
        for entry in entries {
            if entry is Array && entry.Length = 2 && Type(entry[1]) = "String"
                && Type(entry[2]) = "String" && entry[1] != "" && entry[2] != ""
                UA_SR_CacheRemember(entry[1], entry[2], false)
        }
    } catch as err {
        try UA_Diag_Record("Smart Rename", "Load translation cache", err)
    }
}

UA_SR_CacheRemember(key, value, dirty := true) {
    global UA_SR_TranslationCache, UA_SR_TranslationCacheOrder, UA_SR_CacheDirty
    if !UA_SR_TranslationCache.Has(key) {
        if UA_SR_TranslationCacheOrder.Length >= 8192
            UA_SR_TranslationCache.Delete(UA_SR_TranslationCacheOrder.RemoveAt(1))
        UA_SR_TranslationCacheOrder.Push(key)
    }
    UA_SR_TranslationCache[key] := value
    if dirty
        UA_SR_CacheDirty := true
}

UA_SR_CacheSave() {
    global UA_SR_TranslationCache, UA_SR_TranslationCacheOrder, UA_SR_CacheDirty
    if !UA_SR_CacheDirty
        return
    entries := []
    for key in UA_SR_TranslationCacheOrder
        entries.Push([key, UA_SR_TranslationCache[key]])
    try {
        UA_Config_Write(UA_SR_CachePath(), entries)
        UA_SR_CacheDirty := false
    } catch as err {
        try UA_Diag_Record("Smart Rename", "Save translation cache", err)
    }
}

UA_SR_TranslatePhrase(phrase, sourceLanguage, targetLanguage, tick, network) {
    global UA_SR_TranslationCache
    if phrase = "" || sourceLanguage = targetLanguage
        return phrase
    UA_SR_CacheLoad()
    key := UA_SR_CacheKey(phrase, sourceLanguage, targetLanguage)
    if !UA_SR_TranslationCache.Has(key) {
        translated := UA_SR_RequestTranslation(phrase, sourceLanguage, targetLanguage, network, tick)
        UA_SR_CacheRemember(key, translated)
    }
    return UA_SR_TranslationCache[key]
}

UA_SR_SourceWord(word, sourceLanguage) {
    switch sourceLanguage {
        case "zh-CN", "zh-TW":
            return RegExMatch(word, "\p{Han}") != 0
        case "ja":
            return RegExMatch(word, "[\p{Han}\p{Hiragana}\p{Katakana}]") != 0
        case "ko":
            return RegExMatch(word, "\p{Hangul}") != 0
        case "ar":
            return RegExMatch(word, "\p{Arabic}") != 0
        default:
            return RegExMatch(word, "\p{Latin}") != 0
    }
}

UA_SR_Translate(stem, opts, tick, network) {
    result := "", phrase := "", pos := 1
    sourceLanguage := opts.Get("sourceLanguage", "zh-CN")
    ; Group source-language words, preserving unrelated script and model codes.
    ; Protected words, model codes, numbers and separators stay in the name.
    pattern := "[\p{L}\p{M}\d]+(?:[.'’\-][\p{L}\p{M}\d]+)*"
    while (found := RegExMatch(stem, pattern, &match, pos)) {
        gap := SubStr(stem, pos, found - pos)
        word := match[0]
        pos := found + StrLen(word)
        if !UA_SR_SourceWord(word, sourceLanguage) || UA_SR_Protected(word, opts) {
            result .= UA_SR_TranslatePhrase(phrase, sourceLanguage, opts["language"], tick, network) gap word
            phrase := ""
        } else if phrase != "" && RegExMatch(gap, "^ +$") {
            phrase .= gap word
        } else {
            result .= UA_SR_TranslatePhrase(phrase, sourceLanguage, opts["language"], tick, network) gap
            phrase := word
        }
    }
    return result UA_SR_TranslatePhrase(phrase, sourceLanguage, opts["language"], tick, network) SubStr(stem, pos)
}

UA_SR_ConfirmTranslation(opts) {
    global UA_MM_ConfigFile
    if opts["consent"]
        return true
    response := MsgBox("MyMemory will receive filename text (not file contents or paths). "
        "Only translate names you are permitted to share." Chr(10) Chr(10)
        "Yes: remember permission. No: allow this preview only. Cancel: stop.",
        "Translate Names", "YesNoCancel")
    if response = "Yes" {
        opts["consent"] := true
        IniWrite(1, UA_MM_ConfigFile, "SmartRename", "MyMemoryConsent")
    }
    return response != "Cancel"
}

UA_SR_Validate(rows) {
    destinations := Map()
    for row in rows {
        row.dest := ""
        row.status := row.error != "" ? row.error : "Ready"
        if !row.enabled {
            row.status := "Excluded"
            continue
        }
        if row.error != ""
            continue
        if row.name == row.original {
            row.status := "Unchanged"
            continue
        }
        if !FileExist(row.path) || InStr(FileExist(row.path), "L") {
            row.status := "Source missing or link"
            continue
        }
        if !UA_SR_ValidLeaf(row.name) {
            row.status := "Invalid name"
            continue
        }
        row.dest := row.parent "\" row.name
        if StrLen(row.dest) >= 260 {
            row.status := "Path too long"
            continue
        }
        key := StrLower(row.dest)
        if FileExist(row.dest) && StrLower(row.path) != key
            row.status := "Target exists"
        if destinations.Has(key) {
            destinations[key].status := "Duplicate target"
            row.status := "Duplicate target"
        } else
            destinations[key] := row
    }
}

UA_SR_Move(source, destination) {
    if !FileExist(source) || InStr(FileExist(source), "L")
        throw Error("Source missing or is a link: " source)
    if source == destination
        return
    ; MoveFileW never replaces an existing target. No directory merging.
    if StrLower(source) = StrLower(destination) {
        ; Use a temporary sibling for case-only changes; never overwrite.
        SplitPath(source, , &parentPath)
        loop 20 {
            tempPath := parentPath "\.UA-Rename-" A_TickCount "-" Random(100000, 999999)
            if !FileExist(tempPath)
                break
        }
        if !DllCall("Kernel32\MoveFileW", "Str", source, "Str", tempPath, "Int")
            throw OSError()
        if !DllCall("Kernel32\MoveFileW", "Str", tempPath, "Str", destination, "Int") {
            failure := OSError()
            if !DllCall("Kernel32\MoveFileW", "Str", tempPath, "Str", source, "Int")
                throw Error("Case-only rename could not be restored. Item remains at: " tempPath)
            throw failure
        }
        return
    }
    if FileExist(destination)
        throw Error("Target already exists: " destination)
    if !DllCall("Kernel32\MoveFileW", "Str", source, "Str", destination, "Int")
        throw OSError()
}

UA_SR_Undo(*) {
    global UA_SR_LastBatch, UA_SR_Active
    if IsObject(UA_SR_Active) && UA_SR_Active.busy
        return
    if !UA_SR_LastBatch.Length {
        MsgBox("No rename batch is available in this session.", "Smart Rename")
        return
    }
    if MsgBox("Reverse the last rename batch? Existing names will never be overwritten.",
        "Undo Rename", "YesNo") != "Yes"
        return
    failures := 0
    while UA_SR_LastBatch.Length {
        item := UA_SR_LastBatch[UA_SR_LastBatch.Length]
        try UA_SR_Move(item.dest, item.source)
        catch as err {
            UA_Diag_Record("Folder Management", "Undo rename", err)
            failures++
            ; Stop: descendants may depend on restoring this parent's path.
            break
        }
        UA_SR_LastBatch.Pop()
    }
    MsgBox(failures ? "Undo stopped at a conflict. Resolve it and retry." : "Rename batch reversed.", "Smart Rename")
}

class UA_SR_Window {
    __New(paths, mode) {
        this.paths := paths, this.mode := mode, this.opts := UA_SR_Options()
        this.rows := [], this.busy := false, this.cancelled := false
        this.applied := false, this.lastYield := A_TickCount
        this.layoutMode := "", this.windowShown := false
        this.clientWidth := 758, this.clientHeight := 690
        this.overrides := Map(), this.previewTimer := ObjBindMethod(this, "AutoPreview")
        this.pendingPreview := false
        this.operations := ["simplify", "translate", "replace", "csv"]
        this.win := g := Gui("+Resize", mode = "settings" ? "Smart Rename Settings" : "Smart Rename")
        Theme.ApplyWindow(g)
        g.SetFont("s9", "Segoe UI")
        g.MarginX := 14, g.MarginY := 12
        this.source := g.AddText("xm w730", paths.Length " selected item(s). Selected folders themselves are included.")
        this.browseBtn := g.AddButton("xm y+5 w115", "Choose folder...")
        this.browseBtn.OnEvent("Click", ObjBindMethod(this, "Browse"))
        this.scope := g.AddDropDownList("x+8 w115 Choose3", ["Files", "Folders", "Both"])
        this.recurse := g.AddCheckbox("x+12 yp+4 " (this.opts["recursive"] ? "Checked" : ""), "Include subfolders")
        this.opLabel := g.AddText("xm y+12 w730", "Operation")
        this.op := g.AddDropDownList("xm y+4 w220 Choose1", ["Simplify Names", "Translate Names", "Find && Replace", "Rename from CSV"])
        for idx, opName in this.operations {
            if mode = opName
                this.op.Choose(idx)
        }
        this.strategy := g.AddDropDownList("x+8 w115 Choose2", ["Light", "Balanced", "Aggressive"])
        try this.strategy.Choose(mode = "clean" ? "Light" : this.opts["strategy"])
        this.advancedBtn := g.AddButton("x+8 w125", "Advanced...")
        this.advancedBtn.OnEvent("Click", ObjBindMethod(this, "OpenAdvanced"))
        this.advancedWin := 0
        this.language := g.AddDropDownList("x+8 w90 Choose1", ["en", "ar", "zh-CN", "zh-TW", "fr", "de", "es", "ja", "ko"])
        try this.language.Choose(this.opts["language"])
        this.separator := g.AddDropDownList("x+8 w115 Choose1", ["Space", "Underscore", "Hyphen", "Original"])
        try this.separator.Choose(this.opts["separator"])
        this.parent := g.AddCheckbox("xm y+9 " (this.opts["parent"] ? "Checked" : ""), "Remove words already in folder path")
        this.autoBox := g.AddCheckbox("x+18 " (this.opts["preview"] ? "Checked" : ""), "Automatic preview")
        this.sourceLanguageLabel := g.AddText("xm y+8 w120", "Source language")
        this.sourceLanguage := g.AddDropDownList("x+8 yp-3 w135 Choose1", ["zh-CN", "zh-TW", "en", "ar", "fr", "de", "es", "ja", "ko"])
        try this.sourceLanguage.Choose(this.opts["sourceLanguage"])
        this.consentBox := g.AddCheckbox("x+12 yp+3 " (this.opts["consent"] ? "Checked" : ""), "Remember translation permission")
        this.protectedLabel := g.AddText("xm y+8", "Protected words (comma separated)")
        this.protected := g.AddEdit("xm y+3 w730", this.opts["protected"])
        this.removeLabel := g.AddText("xm y+8", "Remove words / phrases (comma separated)")
        this.removeBox := g.AddEdit("xm y+3 w730", this.opts["remove"])
        this.addLabel := g.AddText("xm y+8", "Add text (include spaces or separators if needed)")
        this.addBox := g.AddEdit("xm y+3 w400")
        this.addPosition := g.AddDropDownList("x+8 w165 Choose1", ["Beginning", "End", "Character position"])
        this.addIndex := g.AddEdit("x+8 w60 Number", "1")
        this.findLabel := g.AddText("xm y+8", "Find (literal, case-insensitive) / replace with (empty = remove)")
        this.find := g.AddEdit("xm y+3 w355")
        this.replace := g.AddEdit("x+8 w355")
        this.csv := g.AddButton("xm y+8 w150", "Select CSV...")
        this.csv.OnEvent("Click", ObjBindMethod(this, "SelectCsv"))
        this.csvFile := ""
        this.csvLabel := g.AddText("x+8 yp+5 w555", "CSV: old name, new name (header required)")
        this.strategyLabel := g.AddText("xm w110", "Strategy")
        this.languageLabel := g.AddText("xm w110", "Target language")
        this.separatorLabel := g.AddText("xm w110", "Separator")
        this.status := g.AddText("xm y+10 w730 h32", "Preview changes before applying. Double-click a proposed name to edit it.")
        this.list := g.AddListView("xm y+4 w730 h245 Checked -Multi NoSortHdr", ["Original name", "Proposed name", "Parent folder", "Status"])
        this.list.ModifyCol(1, 190), this.list.ModifyCol(2, 190), this.list.ModifyCol(3, 220), this.list.ModifyCol(4, 120)
        this.list.OnEvent("DoubleClick", ObjBindMethod(this, "Edit"))
        this.preview := g.AddButton("xm y+10 w100", "Translate")
        this.applyBtn := g.AddButton("x+8 w110", "Apply Changes")
        this.applyBtn.Enabled := false
        this.saveBtn := g.AddButton("x+8 w115", "Save Defaults")
        this.undo := g.AddButton("x+8 w100", "Undo Last")
        this.closeBtn := g.AddButton("x+8 w90", "Close")
        this.preview.OnEvent("Click", ObjBindMethod(this, "Build", false))
        this.applyBtn.OnEvent("Click", ObjBindMethod(this, "Apply", false))
        this.saveBtn.OnEvent("Click", ObjBindMethod(this, "Save"))
        this.undo.OnEvent("Click", UA_SR_Undo)
        this.closeBtn.OnEvent("Click", ObjBindMethod(this, "Close"))
        g.OnEvent("Close", ObjBindMethod(this, "Close"))
        g.OnEvent("Escape", ObjBindMethod(this, "Close"))
        g.OnEvent("Size", ObjBindMethod(this, "OnResize"))
        this.textInputs := [this.find, this.replace, this.protected, this.removeBox, this.addBox, this.addIndex]
        for control in this.textInputs {
            control.OnEvent("Change", ObjBindMethod(this, "TextChanged"))
            control.OnEvent("LoseFocus", ObjBindMethod(this, "TextFinished"))
        }
        this.strategy.OnEvent("Change", ObjBindMethod(this, "StrategyChanged"))
        for control in [this.scope, this.op, this.language, this.separator, this.addPosition, this.sourceLanguage]
            control.OnEvent("Change", ObjBindMethod(this, "Invalidate"))
        for control in [this.recurse, this.parent, this.autoBox, this.consentBox]
            control.OnEvent("Click", ObjBindMethod(this, "Invalidate"))
        Theme.ApplyControls(g)
    }
    Layout(mode) {
        this.layoutMode := mode
        full := this.mode = "all" || this.mode = "settings"
        ; Both entry points share the same operation controls and layout.
        ; Move the preview up to follow the visible options without gaps.
        this.opLabel.Visible := full, this.op.Visible := full
        this.saveBtn.Visible := full
        if !full
            this.win.Title := Map("simplify", "Simplify Names","translate","Translate Names",
                "replace","Find & Replace","csv","Rename from CSV")[mode]
        for control in [this.strategyLabel, this.strategy, this.advancedBtn, this.languageLabel, this.language,
            this.separatorLabel, this.separator, this.parent, this.autoBox, this.sourceLanguageLabel,
            this.sourceLanguage, this.consentBox, this.protectedLabel, this.protected, this.findLabel,
            this.find, this.replace, this.csv, this.csvLabel, this.removeLabel, this.removeBox,
            this.addLabel, this.addBox, this.addPosition, this.addIndex]
            control.Visible := false
        if full {
            this.opLabel.Move(14, 82, 730)
            this.op.Move(14, 104, 220)
        }
        top := full ? 142 : 82
        if mode = "simplify" {
            this.strategyLabel.Move(14, top + 4, 110)
            this.strategy.Move(130, top, 135)
            this.strategyLabel.Visible := true, this.strategy.Visible := true
            this.separatorLabel.Move(290, top + 4, 100)
            this.separator.Move(396, top, 135)
            this.advancedBtn.Move(550, top, 125)
            this.advancedBtn.Visible := true
            this.separatorLabel.Visible := true, this.separator.Visible := true
            top += 35
            this.parent.Move(14, top, 440)
            this.parent.Visible := true
            top += 30
        } else if mode = "translate" {
            this.languageLabel.Move(14, top + 4, 110)
            this.language.Move(130, top, 135)
            this.sourceLanguageLabel.Move(290, top + 4, 125)
            this.sourceLanguage.Move(422, top, 135)
            this.languageLabel.Visible := true, this.language.Visible := true
            this.sourceLanguageLabel.Visible := true, this.sourceLanguage.Visible := true
            top += 35
            this.consentBox.Move(14, top, 730)
            this.consentBox.Visible := true
            top += 30
        } else if mode = "replace" {
            this.findLabel.Move(14, top, 730)
            this.find.Move(14, top + 23, 355)
            this.replace.Move(377, top + 23, 355)
            this.findLabel.Visible := true, this.find.Visible := true, this.replace.Visible := true
            top += 58
        } else if mode = "csv" {
            this.csv.Move(14, top, 150)
            this.csvLabel.Move(174, top + 4, 555)
            this.csv.Visible := true, this.csvLabel.Visible := true
            top += 35
        }
        if mode = "simplify" || mode = "translate" {
            this.protectedLabel.Move(14, top, 730)
            this.protected.Move(14, top + 23, 730)
            this.protectedLabel.Visible := true, this.protected.Visible := true
            top += 58
        }
        if mode = "simplify" {
            this.removeLabel.Move(14, top, 730)
            this.removeBox.Move(14, top + 23, 730)
            this.removeLabel.Visible := true, this.removeBox.Visible := true
            top += 58
        }
        if mode != "csv" {
            this.addLabel.Move(14, top, 730)
            this.addBox.Move(14, top + 23, 400)
            this.addPosition.Move(422, top + 23, 165)
            this.addIndex.Move(595, top + 23, 65)
            this.addLabel.Visible := true, this.addBox.Visible := true, this.addPosition.Visible := true
            this.addIndex.Visible := this.addPosition.Text = "Character position"
            top += 58
        }
        ; Put the preview preference on the common source row, available in
        ; all local operations, including compact Find & Replace and CSV.
        this.autoBox.Move(480, 42, 250)
        this.autoBox.Visible := mode != "translate"
        this.contentTop := top
        this.RefreshPreviewButton()
        this.ResizeContent()
    }
    StrategyChanged(*) {
        this.opts["ruleOverrides"] := ""
        this.Invalidate()
    }
    OpenAdvanced(*) {
        if this.busy || IsObject(this.advancedWin)
            return
        SetTimer(this.previewTimer, 0)
        this.ReadOptions()
        rules := UA_SR_Rules(this.opts)
        ag := Gui("+Owner" this.win.Hwnd, "Advanced naming rules")
        this.advancedWin := ag
        Theme.ApplyWindow(ag)
        ag.MarginX := 16, ag.MarginY := 14
        ag.SetFont("s9", "Segoe UI")
        ag.AddText("xm w440", "Fine-tune the selected preset. Date-only and numeric-only names are protected.")
        controls := Map()
        for pair in [["duplicates","Remove duplicate words"], ["allDuplicates","Remove non-consecutive duplicates too"],
            ["junk","Remove common junk words"], ["resolutions","Remove resolutions"], ["versions","Remove version suffixes"],
            ["filler","Remove generic descriptive words"], ["numbers","Remove standalone numbers"], ["dates","Remove recognized dates"],
            ["brackets","Remove bracketed text"]] {
            controls[pair[1]] := ag.AddCheckbox("xm y+7 " (rules[pair[1]] ? "Checked" : ""), pair[2])
        }
        ag.AddText("xm y+12", "Letter case")
        caseBox := ag.AddDropDownList("xm y+4 w180 Choose1", ["Original","Title Case","Uppercase","Lowercase","Sentence case"])
        try caseBox.Choose(this.opts["case"])
        ag.AddText("xm y+12", "Maximum name length (0 = unlimited, excludes extension)")
        maxBox := ag.AddEdit("xm y+4 w100 Number", this.opts["maxLength"])
        ag.AddButton("xm y+14 w110 Default", "Apply Rules").OnEvent("Click",
            (*) => this.CommitAdvanced(controls, caseBox, maxBox))
        ag.AddButton("x+8 w100", "Cancel").OnEvent("Click", (*) => this.CancelAdvanced())
        ag.OnEvent("Close", (*) => this.CancelAdvanced())
        ag.OnEvent("Escape", (*) => this.CancelAdvanced())
        this.win.Opt("+Disabled")
        Theme.ApplyControls(ag)
        ag.Show("AutoSize")
    }
    CommitAdvanced(controls, caseBox, maxBox) {
        raw := maxBox.Value
        if !RegExMatch(raw, "^\d{1,3}$") || Integer(raw) > 255 {
            MsgBox("Enter a maximum length from 0 to 255.", "Advanced naming rules", 48)
            return
        }
        encoded := ""
        for key, control in controls
            encoded .= (encoded = "" ? "" : ",") key "=" (!!control.Value)
        this.opts["ruleOverrides"] := encoded
        this.opts["case"] := caseBox.Text
        this.opts["maxLength"] := raw
        this.CloseAdvanced()
        this.Invalidate()
    }
    CancelAdvanced(*) {
        this.CloseAdvanced()
        if this.pendingPreview
            this.SchedulePreview()
    }
    CloseAdvanced(*) {
        if IsObject(this.advancedWin) {
            this.win.Opt("-Disabled")
            this.advancedWin.Destroy()
            this.advancedWin := 0
            this.win.Show()
        }
    }
    RefreshPreviewButton() {
        mode := this.operations[this.op.Value]
        this.preview.Text := mode = "translate" ? "Translate" : "Preview"
        this.preview.Visible := mode = "translate" || !this.autoBox.Value
    }
    OnResize(guiObj, minMax, width, height) {
        if minMax = -1 || !this.HasOwnProp("contentTop")
            return
        this.clientWidth := width, this.clientHeight := height
        this.ResizeContent()
    }
    ResizeContent() {
        wide := Max(730, this.clientWidth - 28)
        top := this.contentTop
        bottom := this.clientHeight - 45
        this.source.Move(14, 12, wide)
        for control in [this.protectedLabel, this.protected, this.removeLabel, this.removeBox, this.addLabel, this.findLabel] {
            if control.Visible {
                control.GetPos(&cx, &cy)
                control.Move(cx, cy, wide)
            }
        }
        if this.find.Visible {
            this.find.GetPos(, &cy)
            half := Floor((wide - 8) / 2)
            this.find.Move(14, cy, half), this.replace.Move(22 + half, cy, half)
        }
        if this.addBox.Visible {
            this.addBox.GetPos(, &cy)
            fieldWidth := wide - 255
            this.addBox.Move(14, cy, fieldWidth)
            this.addPosition.Move(22 + fieldWidth, cy, 165)
            this.addIndex.Move(195 + fieldWidth, cy, 65)
        }
        this.status.Move(14, top, wide, 32)
        this.list.Move(14, top + 36, wide, Max(95, bottom - top - 46))
        ; Give both names most of the extra space rather than adding horizontal scroll.
        nameWidth := Floor((wide - 295) / 2)
        this.list.ModifyCol(1, nameWidth), this.list.ModifyCol(2, nameWidth)
        this.list.ModifyCol(3, 165), this.list.ModifyCol(4, 115)
        x := 14
        if this.preview.Visible {
            this.preview.Move(x, bottom, 100), x += 108
        }
        this.applyBtn.Move(x, bottom, 110), x += 118
        if this.saveBtn.Visible {
            this.saveBtn.Move(x, bottom, 115), x += 123
        }
        this.undo.Move(x, bottom, 100), x += 108
        this.closeBtn.Move(x, bottom, 90)
    }
    Start() {
        this.Layout(this.operations[this.op.Value])
        this.win.Opt("+MinSize758x" (this.mode = "all" || this.mode = "settings" ? 640 : Max(390, this.contentTop + 190)))
        this.clientHeight := this.mode = "all" || this.mode = "settings" ? 690 : this.contentTop + 335
        this.ResizeContent()
        this.win.Show("w758 h" this.clientHeight)
        this.windowShown := true
        if this.paths.Length && this.operations[this.op.Value] = "simplify" {
            ; Initial preview is useful even in manual mode; never auto-apply.
            this.Build(false)
        } else
            this.Invalidate()
    }
    RememberRows() {
        if this.applied || !this.rows.Length
            return
        this.ReadChecks()
        for row in this.rows {
            key := StrLower(row.path)
            if !row.enabled || row.HasOwnProp("manual")
                this.overrides[key] := {enabled:row.enabled, manual:row.HasOwnProp("manual"), name:row.name}
            else if this.overrides.Has(key)
                this.overrides.Delete(key)
        }
    }
    TextChanged(*) {
        if this.busy || this.applied
            return
        ; Never rebuild layout or disable an edit box on a keystroke.
        SetTimer(this.previewTimer, 0)
        this.pendingPreview := true
        this.applyBtn.Enabled := false
        this.RefreshPreviewButton()
        this.status.Text := this.operations[this.op.Value] = "translate" ? "Click Translate when finished editing."
            : this.autoBox.Value ? "Finish editing (Tab or click outside) to refresh the preview."
            : "Changes pending. Click Preview when ready."
    }
    TextFinished(*) {
        if this.pendingPreview && !this.busy
            this.SchedulePreview()
    }
    IsEditingText() {
        focused := 0
        try focused := this.win.FocusedCtrl
        if !IsObject(focused)
            return false
        for control in this.textInputs {
            if control.Hwnd = focused.Hwnd
                return true
        }
        return false
    }
    SchedulePreview() {
        SetTimer(this.previewTimer, 0)
        mode := this.operations[this.op.Value]
        if mode = "translate" {
            this.status.Text := "Click Translate to refresh the results."
            return
        }
        if !this.paths.Length || (mode = "csv" && this.csvFile = "") {
            this.status.Text := mode = "csv" ? "Select a CSV mapping file." : "Choose a source folder."
            return
        }
        if !this.autoBox.Value {
            this.status.Text := "Changes pending. Click Preview when ready."
            return
        }
        SetTimer(this.previewTimer, -150)
    }
    Invalidate(*) {
        if this.busy
            return
        SetTimer(this.previewTimer, 0)
        this.pendingPreview := true
        this.applyBtn.Enabled := false
        mode := this.operations[this.op.Value]
        ; Only operation changes require a new layout. Position/toggle changes
        ; affect a single control or the preview button, not the edit fields.
        if this.layoutMode != mode
            this.Layout(mode)
        else {
            this.addIndex.Visible := mode != "csv" && this.addPosition.Text = "Character position"
            oldVisible := this.preview.Visible
            this.RefreshPreviewButton()
            if oldVisible != this.preview.Visible
                this.ResizeContent()
        }
        if this.applied {
            this.status.Text := "Batch applied. Choose a new source or reopen Smart Rename."
            return
        }
        this.SchedulePreview()
    }
    AutoPreview() {
        if this.busy || this.applied || IsObject(this.advancedWin) || !this.pendingPreview || !this.autoBox.Value
            return
        if this.operations[this.op.Value] = "translate" || this.IsEditingText()
            return
        this.Build(false)
    }
    Browse(*) {
        if this.busy
            return
        path := DirSelect()
        if path != "" {
            this.paths := [path], this.applied := false, this.overrides := Map(), this.rows := []
            this.list.Delete()
            this.source.Text := path " (folder itself included)"
            this.Invalidate()
        }
    }
    SelectCsv(*) {
        path := FileSelect(1, , "CSV rename mapping", "CSV (*.csv)")
        if path != "" {
            this.csvFile := path, this.csvLabel.Text := path
            this.Invalidate()
        }
    }
    ReadOptions() {
        this.opts["recursive"] := !!this.recurse.Value
        this.opts["strategy"] := this.strategy.Text
        this.opts["language"] := this.language.Text
        this.opts["separator"] := this.separator.Text
        this.opts["protected"] := this.protected.Value
        this.opts["remove"] := this.removeBox.Value
        this.opts["addText"] := this.addBox.Value
        this.opts["addPosition"] := this.addPosition.Text
        this.opts["addIndex"] := this.addIndex.Value
        this.opts["parent"] := !!this.parent.Value
        this.opts["preview"] := !!this.autoBox.Value
        this.opts["sourceLanguage"] := this.sourceLanguage.Text
        this.opts["consent"] := !!this.consentBox.Value
        this.opts["find"] := this.find.Value, this.opts["replace"] := this.replace.Value
    }
    Save(*) {
        if this.busy
            return
        this.ReadOptions()
        UA_SR_SaveOptions(this.opts)
        this.status.Text := "Defaults saved."
    }
    Tick() {
        if A_TickCount - this.lastYield >= 20 {
            Sleep(-1)
            this.lastYield := A_TickCount
        }
        if this.cancelled
            throw Error("Cancelled")
    }
    SetBusy(value) {
        this.busy := value
        for control in [this.browseBtn, this.scope, this.op, this.strategy, this.advancedBtn, this.language, this.separator, this.find, this.replace,
            this.protected, this.removeBox, this.addBox, this.addPosition, this.addIndex, this.recurse, this.parent, this.autoBox, this.csv, this.preview, this.saveBtn, this.undo, this.list,
            this.sourceLanguage, this.consentBox]
            control.Enabled := !value
        this.applyBtn.Enabled := false
        this.closeBtn.Text := value ? "Cancel" : "Close"
    }
    Build(direct := false, *) {
        if this.busy || this.applied || !this.paths.Length
            return
        SetTimer(this.previewTimer, 0)
        this.RememberRows()
        this.ReadOptions()
        mode := this.operations[this.op.Value]
        previousRows := []
        completed := Map()
        if mode = "translate" {
            if this.opts["sourceLanguage"] = this.opts["language"] {
                this.status.Text := "Choose different source and target languages."
                return
            }
            if !UA_SR_ConfirmTranslation(this.opts)
                return
            this.consentBox.Value := this.opts["consent"]
            if !this.pendingPreview && this.preview.Text = "Retry" {
                previousRows := this.rows
                for row in previousRows {
                    if row.error = ""
                        completed[StrLower(row.path)] := row.name
                }
            }
        }
        this.pendingPreview := false
        if mode = "replace" && this.opts["find"] = "" {
            this.rows := [], this.list.Delete(), this.applyBtn.Enabled := false
            this.status.Text := "Enter text to find."
            return
        }
        network := Map("active", "", "failures", 0, "blocked", "")
        failedTranslations := 0, firstTranslationError := ""
        this.applied := false
        this.rows := [], this.list.Delete(), this.cancelled := false
        this.SetBusy(true)
        this.status.Text := "Scanning selected items..."
        try {
            mapping := mode = "csv" ? UA_SR_Csv(this.csvFile) : Map()
            items := UA_SR_Collect(this.paths, this.scope.Text, this.opts["recursive"], ObjBindMethod(this, "Tick"))
            for item in items {
                this.Tick()
                parts := UA_SR_NameParts(item)
                original := parts.original, parentPath := parts.parent, parentName := parts.ancestorNames
                stem := parts.stem, ext := parts.ext
                if original = ""
                    continue
                key := StrLower(item.path)
                override := this.overrides.Get(key, 0)
                proposed := original, issue := ""
                try {
                    if IsObject(override) && override.manual {
                        proposed := override.name
                    } else if completed.Has(key) {
                        proposed := completed[key]
                    } else if mode = "csv" {
                        if mapping.Has(original)
                            proposed := mapping[original]
                    } else {
                        changed := mode = "translate" ? UA_SR_Translate(stem, this.opts, ObjBindMethod(this, "Tick"), network)
                            : UA_SR_Transform(stem, parentName, mode, this.opts)
                        if mode = "translate"
                            changed := UA_SR_AddText(changed, this.opts)
                        proposed := changed (ext != "" ? "." ext : "")
                    }
                } catch as err {
                    if this.cancelled
                        throw err
                    issue := err.Message
                    if mode = "translate" {
                        failedTranslations++
                        if firstTranslationError = ""
                            firstTranslationError := issue
                    }
                }
                if !(proposed == original) || issue != "" || IsObject(override) {
                    row := {path:item.path, parent:parentPath, original:original, name:proposed,
                        enabled:IsObject(override) ? override.enabled : true, error:issue, status:"", dest:""}
                    if IsObject(override) && override.manual
                        row.manual := true
                    this.rows.Push(row)
                }
                if Mod(A_Index, 20) = 0
                    this.status.Text := "Preparing " A_Index " / " items.Length "..."
            }
            UA_SR_Validate(this.rows)
            this.Render()
            this.RefreshPreviewButton()
            if failedTranslations
                this.preview.Text := "Retry"
            summary := items.Length " scanned; " this.rows.Length " preview row(s)."
            if failedTranslations
                summary .= " " failedTranslations " need translation. " (network["blocked"] != "" ? network["blocked"] : firstTranslationError)
            else if network["active"] != ""
                summary .= " Provider: " network["active"] "."
            this.status.Text := summary
        } catch as err {
            this.rows := previousRows
            this.Render()
            this.status.Text := "Preview stopped: " err.Message
        } finally {
            if mode = "translate"
                UA_SR_CacheSave()
            this.SetBusy(false)
            this.applyBtn.Enabled := !this.pendingPreview && this.rows.Length > 0
        }
        if direct && this.rows.Length && !this.cancelled {
            this.Apply(true)
        }
    }
    Render() {
        ; Avoid repainting the whole ListView once per added row.
        listHwnd := this.list.Hwnd
        DllCall("SendMessageW", "Ptr", listHwnd, "UInt", 0x000B, "Ptr", 0, "Ptr", 0)
        try {
            this.list.Delete()
            for row in this.rows
                this.list.Add(row.enabled ? "Check" : "", row.original, row.name, row.parent, row.status)
        } finally {
            DllCall("SendMessageW", "Ptr", listHwnd, "UInt", 0x000B, "Ptr", 1, "Ptr", 0)
            DllCall("RedrawWindow", "Ptr", listHwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0185)
        }
    }
    ReadChecks() {
        for row in this.rows
            row.enabled := false
        idx := 0
        while idx := this.list.GetNext(idx, "Checked")
            this.rows[idx].enabled := true
    }
    Edit(control, idx) {
        if this.busy || this.applied || !this.applyBtn.Enabled || !idx
            return
        this.ReadChecks()
        row := this.rows[idx]
        answer := InputBox("Enter the complete new name, including any extension.", "Edit proposed name", "w470 h130", row.name)
        if answer.Result = "OK" {
            row.name := answer.Value, row.error := "", row.manual := true
            UA_SR_Validate(this.rows)
            this.Render()
        }
    }
    Apply(direct := false, *) {
        global UA_SR_LastBatch
        if this.busy || this.applied || this.pendingPreview || !this.rows.Length
            return
        this.ReadChecks()
        UA_SR_Validate(this.rows)
        ready := 0
        for row in this.rows
            ready += row.status = "Ready" ? 1 : 0
        if !ready {
            this.Render()
            this.status.Text := "No valid selected changes."
            return
        }
        if !direct && MsgBox("Apply " ready " valid rename(s)? Conflicting entries will be skipped.",
            "Smart Rename", "YesNo") != "Yes"
            return
        this.cancelled := false, done := [], failed := 0
        this.SetBusy(true)
        try {
            for row in this.rows {
                this.Tick()
                if row.status != "Ready"
                    continue
                try {
                    UA_SR_Move(row.path, row.dest)
                    done.Push({source:row.path, dest:row.dest})
                    row.status := "Done"
                } catch as err {
                    row.status := "Failed: " err.Message, failed++
                    UA_Diag_Record("Folder Management", "Rename " row.path, err)
                }
            }
        } catch {
            this.cancelled := true
        } finally {
            if done.Length {
                UA_SR_LastBatch := done
                this.applied := true
            }
            this.Render()
            this.SetBusy(false)
            this.applyBtn.Enabled := false
            this.status.Text := done.Length " renamed; " failed " failed; " (this.rows.Length - done.Length - failed) " skipped/pending."
        }
    }
    Close(*) {
        global UA_SR_Active
        if this.busy {
            this.cancelled := true
            return
        }
        SetTimer(this.previewTimer, 0)
        this.CloseAdvanced()
        this.win.Destroy()
        UA_SR_Active := 0
    }
}
