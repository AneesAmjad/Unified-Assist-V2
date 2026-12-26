; Text Cleanup: local, explicit preview workspace. Log grouping is conservative:
; only recognized event headers are grouped, and entire known stack traces form the key.
global UA_TC_Window := 0

UA_TC_Normalize(value) {
    return StrReplace(StrReplace(value, Chr(13) Chr(10), Chr(10)), Chr(13), Chr(10))
}

UA_TC_Presets() {
    return Map("Smart Log Cleanup", ["smart", "group", "structured", "stacks", "timings", "smart_http", "smart_retries", "smart_summary", "ansi", "trailing", "redact", "mask_uuid", "mask_email", "mask_ip", "mask_mac"],
        "AI-ready Logs", ["ansi", "blank", "trailing", "group", "redact", "structured", "blocks", "stacks", "timings", "routine", "commands", "paths"],
        "Exact Log Cleanup", ["ansi", "blank", "trailing", "exact_events"],
        "General Text", ["blank", "whitespace", "duplicates"],
        "Code Cleanup", ["ansi", "trailing"], "Errors and Warnings", ["ansi", "blank", "trailing", "group", "redact", "errors", "structured", "blocks", "stacks", "timings"],
        "Maximum Logs", ["ansi", "blank", "trailing", "group", "redact", "structured", "blocks", "stacks", "timings", "progress", "paths", "routine", "commands"],
        "Privacy Masking", ["redact", "mask_paths", "mask_email", "mask_ip", "mask_mac", "mask_uuid"],
        "Custom", [])
}

UA_TC_Operations() {
    return [["ansi", "Remove ANSI terminal formatting"], ["blank", "Remove empty lines"],
        ["trailing", "Trim trailing spaces (preserve indentation)"], ["whitespace", "Collapse spaces and tabs"],
        ["duplicates", "Remove exact duplicate lines"], ["exact_events", "Group exact log events"],
        ["group", "Group similar log events"], ["timestamps", "Remove leading log timestamps"],
        ["errors", "Filter log levels"], ["redact", "Mask common credentials"],
        ["nonlatin", "Remove non-Latin letters"], ["corrections", "Apply saved typo corrections"],
        ["smart", "Smart log mode (preserve evidence)"], ["smart_http", "Aggregate HTTP requests"], ["smart_retries", "Group retry attempts"], ["smart_summary", "Include cleanup summary"], ["structured", "Recognize and compact JSON logs"], ["blocks", "Collapse repeated complete blocks"],
        ["stacks", "Share identical stack tails"], ["timings", "Group timings (retain min/max)"],
        ["progress", "Collapse progress updates"], ["paths", "Shorten repeated source paths"],
        ["routine", "Summarize routine CI output"], ["commands", "Compact repeated commands"],
        ["mask_paths", "Mask absolute filesystem paths"], ["mask_email", "Mask email addresses"],
        ["mask_ip", "Mask IPv4 / IPv6 addresses"], ["mask_mac", "Mask MAC addresses"], ["mask_uuid", "Mask UUIDs"]]
}

UA_TC_TimestampPattern() {
    return "^\s*\[?(?:\d{4}[-/]\d{2}[-/]\d{2}[T ]\d{2}:\d{2}:\d{2}(?:[.,]\d+)?(?:Z|[+-]\d{2}:?\d{2})?|\d{2}:\d{2}:\d{2}(?:[.,]\d+)?)\]?(?=\s|$)\s*"
}

UA_TC_StripTimestamp(lineText) => RegExReplace(lineText, UA_TC_TimestampPattern(), "")

UA_TC_LevelNames() {
    return ["trace", "debug", "info", "log", "warn", "error", "fatal", "unknown"]
}

UA_TC_DefaultLevels() {
    return Map("warn", true, "error", true, "fatal", true, "unknown", true)
}

UA_TC_NormalizeLevel(rawSeverity) {
    switch StrLower(rawSeverity) {
        case "trace", "trc": return "trace"
        case "debug", "dbg": return "debug"
        case "info", "inf", "information", "notice": return "info"
        case "log": return "log"
        case "warn", "warning", "wrn": return "warn"
        case "error", "err": return "error"
        case "fatal", "critical", "crit", "panic": return "fatal"
        default: return ""
    }
}

UA_TC_Level(lineText) {
    headerText := UA_TC_StripTimestamp(lineText)
    if RegExMatch(headerText, "i)^\s*(?:--- FAIL:|FAIL(?:\s|$)|\[ELIFECYCLE\]|ELIFECYCLE\b|Local CI failed:)")
        return "error"
    if RegExMatch(headerText, "^\s*(?:ok\s+\S+\s+(?:\d+(?:\.\d+)?s|\(cached\))|\?\s+\S+\s+\[no test files\]|--- PASS:|PASS\s*$)")
        return "info"
    if RegExMatch(headerText, "i)^\s*(?:[✔✓]\s+)?(?:Container|Network|Volume)\s+\S+\s+(?:Created|Started|Healthy|Removed|Stopped)\s+\d+(?:\.\d+)?s\s*$")
        return "info"
    if RegExMatch(headerText, "i)^\s*(?:>\s*)?docker\s+(?:run|compose)\s+")
        return "log"
    ; Recognize common Docker Compose and browser console prefixes.
    headerText := RegExReplace(headerText, "^\s*[\w.-]+\s+\|\s+", "")
    headerText := UA_TC_StripTimestamp(headerText)
    headerText := RegExReplace(headerText, "i)^\s*\S+\.(?:js|mjs|cjs|ts|tsx|jsx)(?:\?[^:\s]*)?:\d+(?::\d+)?\s+", "")
    if RegExMatch(headerText, "i)^\s*\[?(FATAL|CRITICAL|CRIT|PANIC|ERROR|ERR|WARNING|WARN|WRN|INFO|INF|INFORMATION|NOTICE|LOG|DEBUG|DBG|TRACE|TRC)\]?(?=[:\s]|$)", &levelMatch) {
        if RegExMatch(headerText, "i)\b(?:status(?:Code|_code)?|httpStatus)\s*[:= ]\s*[45]\d{2}(?=\D|$)")
            return "error"
        return UA_TC_NormalizeLevel(levelMatch[1])
    }
    if RegExMatch(headerText, "i)^(?:Uncaught\b|Unhandled(?:PromiseRejection)?\b|[A-Za-z]+Error:)")
        return "error"
    if RegExMatch(headerText, "i)^(?:[^\s]+:\d+(?::\d+)?\s+)?(?:WebSocket connection\b.*failed|Failed to load resource\b|(?:GET|POST|PUT|DELETE|PATCH|HEAD)\s+.*\b[45]\d\d\b)")
        return "error"
    if RegExMatch(headerText, "i)^(?:[^\s]+:\d+(?::\d+)?\s+)?(?:Warning:|Error:)")
        return InStr(headerText, "Warning:", false) ? "warn" : "error"
    if RegExMatch(headerText, "i)(?:^|\s)(?:level|severity)=(?:\x22)?(fatal|critical|crit|panic|error|err|warn(?:ing)?|wrn|info|inf|information|notice|log|debug|dbg|trace|trc)(?=\x22|\s|$)", &logfmtLevel)
        return UA_TC_NormalizeLevel(logfmtLevel[1])
    if RegExMatch(headerText, "i)^(?:npm|pnpm|yarn)\s+(ERR!|WARN|error|warn)(?=[:\s]|$)", &packageLevel)
        return SubStr(StrLower(packageLevel[1]), 1, 3) = "err" ? "error" : "warn"
    if RegExMatch(headerText, "i)^(?:panic:|fatal error:|error TS\d+:|(?:[^\r\n]+?\s+)?(?:failed to solve:|ERROR:))")
        return "error"
    if RegExMatch(headerText, "i)^\s*(?:GET|POST|PUT|DELETE|PATCH|HEAD|OPTIONS)\s+\S+\s+([1-5]\d{2})(?=\s|$)", &httpLevel)
        return Integer(httpLevel[1]) >= 400 ? "error" : "info"
    return ""
}

UA_TC_IsHeader(lineText) {
    return UA_TC_Level(lineText) != "" || RegExMatch(lineText, UA_TC_TimestampPattern()) != 0
        || RegExMatch(lineText, "i)^\S+\.(?:js|mjs|cjs|ts|tsx|jsx)(?:\?[^:\s]*)?:\d+(?::\d+)?\s+\S") != 0
        || RegExMatch(lineText, "i)^\s*(?:#\d+\s+\S|(?:Container|Network|Volume)\s+\S+\s+(?:Creating|Created|Starting|Started|Healthy|Waiting|Stopping|Stopped|Removing|Removed)\b|(?:GET|POST|PUT|DELETE|PATCH|HEAD|OPTIONS)\s+\S+\s+(?:[1-5]\d{2}|net::ERR_\w+)\b|(?:npm|pnpm|yarn)\s+(?:ERR!|WARN|error|warn)\b)") != 0
}

UA_TC_IsContinuation(lineText) {
    ; Do not treat arbitrary indented content as a stack frame or merge code.
    return RegExMatch(lineText, "i)^\s+(?:at\s+\S|File\s+[" Chr(34) "']|Caused by:|\.\.\. \d+ more\b|\+\s|~{2,}|\^+|\+\s*(?:CategoryInfo|FullyQualifiedErrorId)\s*:)")
        || RegExMatch(lineText, "i)^\s*(?:Caused by:\s+\S|at\s+\S.*:\d+|Specifically:|Text:|Line:|File:|----\s+\S|(?:▶\s*)?\d{2,}:\s+\S|Show call stack\b|At\s+.+:\d+\s+char:\d+|CategoryInfo\s*:|FullyQualifiedErrorId\s*:|The script was not reloaded\b|The program will exit\b|For more details, read the documentation\b|goroutine\s+\d+\s+\[[^\]]+\]:|created by\s+\S|[^\s]+\.(?:go|py):\d+(?:\s+\+0x[0-9a-f]+)?\s*$|[\w.$<>]+\s+@\s+\S+:\d+)")
}

UA_TC_MaskSecrets(value) {
    ; Best-effort masking, including credentials in connection URI userinfo.
    value := RegExReplace(value, "i)(\b(?:postgres(?:ql)?|mysql|mariadb|mongodb(?:\+srv)?|redis(?:s)?|amqps?|https?)://)[^\s/@\x22'<>]+@", "$1[REDACTED]@")
    value := RegExReplace(value, "i)(\b(?:Authorization\s*[:=]\s*)?Bearer\s+)[A-Za-z0-9._~+/=-]+", "$1[REDACTED]")
    value := RegExReplace(value, "i)(\bAuthorization\s*[:=]\s*Basic\s+)[A-Za-z0-9+/=]+", "$1[REDACTED]")
    value := RegExReplace(value, "\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b", "[REDACTED_JWT]")
    value := RegExReplace(value, "i)([?&](?:token|access_token|refresh_token|api_key|apikey|password|secret)=)[^&\s\x22'<>]+", "$1[REDACTED]")
    credentialPrefix := "i)(\b(?:password|passwd|api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|jwt[_-]?secret|session[_-]?secret|db[_-]?password|database[_-]?password|secret|token)\b[\x22']?\s*[:=]\s*)"
    value := RegExReplace(value, credentialPrefix "(\x22)(?:\\.|[^\x22\\\r\n])*(\x22)", "$1$2[REDACTED]$3")
    value := RegExReplace(value, credentialPrefix "(')[^'\r\n]*(')", "$1$2[REDACTED]$3")
    value := RegExReplace(value, credentialPrefix "(?![\x22'])[^\s,;}&]+", "$1[REDACTED]")
    return value
}

; Privacy aliases are stable within a single output, never written to disk
; and never accompanied by a legend containing the original identifiers.
UA_TC_MaskPattern(value, pattern, category, aliases, &maskCount, validator := 0) {
    resultText := "", scanPos := 1
    while (foundAt := RegExMatch(value, pattern, &maskMatch, scanPos)) {
        matchedText := maskMatch[0]
        resultText .= SubStr(value, scanPos, foundAt - scanPos)
        if IsObject(validator) && !validator.Call(matchedText)
            resultText .= matchedText
        else {
            if !aliases.Has(matchedText)
                aliases[matchedText] := category "_" (aliases.Count + 1)
            resultText .= aliases[matchedText]
            maskCount++
        }
        scanPos := foundAt + StrLen(matchedText)
    }
    return resultText SubStr(value, scanPos)
}

UA_TC_ValidIP(candidateIP) {
    ; InetPton validates numeric addresses without DNS/network access.
    ipFamily := InStr(candidateIP, ":") ? 23 : 2
    ipBuffer := Buffer(16, 0)
    return DllCall("Ws2_32\InetPtonW", "Int", ipFamily, "WStr", candidateIP, "Ptr", ipBuffer.Ptr, "Int") = 1
}

UA_TC_MaskIdentifiers(value, options) {
    maskCount := 0
    if options.Get("mask_paths", false) {
        ; Mask full absolute paths, retaining source line/column suffixes.
        ; Quoted Windows paths may contain spaces. For unquoted paths, allow
        ; spaces only in directory components followed by another separator.
        ; Recognize JSON-escaped Windows separators and common POSIX roots.
        pathPatterns := [
            "i)(?<=\x22)(?:[A-Z]:\\{1,2}|\\{2,4}[^\\/\r\n\x22]+\\{1,2})[^\r\n\x22:<>|?*]+(?=\x22)",
            "i)(?<=')(?:[A-Z]:\\{1,2}|\\{2,4}[^\\/\r\n']+\\{1,2})[^\r\n':<>|?*]+(?=')",
            "i)(?<![\w/\\])(?:[A-Z]:\\{1,2}|\\{2,4}[^\\/\r\n\x22'<>|]+\\{1,2})(?:[^\\/\r\n\x22'<>|:=?*,;]+\\{1,2})*[^\\/\s\x22'<>|:=?*,;]*",
            "(?<![\w:/])/(?:home|Users|root|tmp|var|etc|opt|srv|mnt|media|usr|repo|app|workspace|workspaces|build|data|run|proc|sys|dev|private|Volumes)(?:/[^/\s\x22'<>|:,;]*)*(?![\w/])"
        ]
        pathAliases := Map(), pathAliases.CaseSense := true
        for pathPattern in pathPatterns
            value := UA_TC_MaskPattern(value, pathPattern, "PATH", pathAliases, &maskCount)
    }
    if options.Get("mask_email", false) {
        emailAliases := Map(), emailAliases.CaseSense := true
        value := UA_TC_MaskPattern(value, "i)(?<![\w.+%\-])[A-Z0-9.!#$%&'*+/=?^_\x60{|}~-]+@[A-Z0-9](?:[A-Z0-9.-]*[A-Z0-9])?\.[A-Z]{2,63}(?![\w-])", "EMAIL", emailAliases, &maskCount)
    }
    if options.Get("mask_mac", false) {
        macAliases := Map(), macAliases.CaseSense := false
        value := UA_TC_MaskPattern(value, "i)(?<![0-9a-f:])(?:[0-9a-f]{2}(?::[0-9a-f]{2}){5}|[0-9a-f]{2}(?:-[0-9a-f]{2}){5})(?![0-9a-f:])", "MAC", macAliases, &maskCount)
    }
    if options.Get("mask_ip", false) {
        ipAliases := Map(), ipAliases.CaseSense := false
        ; Validate candidate IPv6 first, including compressed and mapped forms.
        value := UA_TC_MaskPattern(value, "i)(?<![\w:.])(?:[0-9a-f]{0,4}:){2,7}(?:\d{1,3}(?:\.\d{1,3}){3}|[0-9a-f]{1,4})?(?![\w:]|\.\d)", "IP", ipAliases, &maskCount, UA_TC_ValidIP)
        value := UA_TC_MaskPattern(value, "(?<![\w.])\d{1,3}(?:\.\d{1,3}){3}(?!\w|\.\d)", "IP", ipAliases, &maskCount, UA_TC_ValidIP)
    }
    if options.Get("mask_uuid", false) {
        uuidAliases := Map(), uuidAliases.CaseSense := false
        value := UA_TC_MaskPattern(value, "i)(?<![0-9a-f])\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b", "UUID", uuidAliases, &maskCount)
    }
    return Map("text", value, "count", maskCount)
}

UA_TC_EventKey(eventText, similar) {
    if !similar
        return eventText
    eventText := UA_TC_StripTimestamp(eventText)
    ; Normalize explicitly labeled correlation IDs only. Never normalize
    ; status codes, paths, error types, filenames, line numbers or arbitrary integers.
    return RegExReplace(eventText, "i)(\b(?:request[_ -]?id|trace[_ -]?id|correlation[_ -]?id)\b[\x22']?\s*[:=]\s*[\x22']?)(?:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|[0-9a-f]{16,64})(?=[\x22'\s,;}|]|$)", "$1{ID}")
}

; JSON uses the existing parser for validation, then compacts only whitespace
; outside strings. Preserve raw number precision, escaping and field order.
UA_TC_JsonRecord(rawText) {
    if !RegExMatch(rawText, "^\s*\{") || StrLen(rawText) > 65536
        return 0
    try logObject := Json.parse(rawText, false, true)
    catch
        return 0
    if !(logObject is Map)
        return 0
    if !logObject.Has("msg") && !logObject.Has("message") && !logObject.Has("level")
        && !logObject.Has("severity") && !logObject.Has("error") && !logObject.Has("err")
        && !logObject.Has("exception") && !(logObject.Has("method") && (logObject.Has("status") || logObject.Has("statusCode")))
        return 0
    compactText := RegExReplace(rawText, "(\x22(?:\\.|[^\x22\\])*\x22)|[ \t\r\n]+", "$1")
    severityValue := logObject.Get("level", logObject.Get("severity", ""))
    severityText := ""
    if Type(severityValue) = "String"
        severityText := UA_TC_NormalizeLevel(severityValue)
    if severityText = "" && IsInteger(severityValue)
        severityText := Map(10, "trace", 20, "debug", 30, "info", 40, "warn", 50, "error", 60, "fatal").Get(Integer(severityValue), "")
    ; A low-severity envelope can still report a failed request.
    for statusField in ["status", "statusCode", "httpStatus", "status_code"] {
        statusValue := logObject.Get(statusField, "")
        if IsInteger(statusValue) && Integer(statusValue) >= 400 && Integer(statusValue) <= 599
            severityText := "error"
    }
    if logObject.Has("error") || logObject.Has("err") || logObject.Has("exception")
        severityText := "error"

    ; Normalize only recognized scalar fields at the top level. Never strip
    ; nested fields, messages, status codes, business IDs or arbitrary numbers.
    tokenPattern := "\x22(?:\\.|[^\x22\\])*\x22|[{}\[\],:]|[^{}\[\],:\s\x22]+"
    cursorPos := 1, jsonDepth := 0, fieldName := "", normalizedKey := "", recordTime := ""
    while (tokenPos := RegExMatch(compactText, tokenPattern, &jsonToken, cursorPos)) {
        tokenText := jsonToken[0]
        cursorPos := tokenPos + StrLen(tokenText)
        normalizedToken := tokenText
        if jsonDepth = 1 && fieldName != "" && tokenText != ":" {
            rawScalar := Trim(tokenText, Chr(34))
            if InStr("|time|timestamp|ts|@timestamp|", "|" fieldName "|")
                && (RegExMatch(rawScalar, "^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}")
                || RegExMatch(rawScalar, "^(?:\d{10}|\d{13})$")) {
                normalizedToken := "{TIME}"
                recordTime := rawScalar
            } else if InStr("|requestid|traceid|correlationid|", "|" fieldName "|")
                && RegExMatch(rawScalar, "i)^(?:[0-9a-f]{16,64}|[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})$")
                normalizedToken := "{ID}"
            fieldName := ""
        } else if jsonDepth = 1 && SubStr(tokenText, 1, 1) = Chr(34)
            && SubStr(compactText, cursorPos, 1) = ":"
            fieldName := StrLower(RegExReplace(Trim(tokenText, Chr(34)), "[_-]", ""))
        if tokenText = "{" || tokenText = "["
            jsonDepth++
        else if tokenText = "}" || tokenText = "]"
            jsonDepth--
        normalizedKey .= normalizedToken
    }
    return Map("text", compactText, "key", normalizedKey, "level", severityText, "time", recordTime)
}

UA_TC_JsonAt(lines, startLine) {
    if !RegExMatch(lines[startLine], "^\s*\{")
        return 0
    jsonRecord := UA_TC_JsonRecord(lines[startLine])
    if IsObject(jsonRecord) {
        jsonRecord["end"] := startLine
        return jsonRecord
    }
    ; Bound pretty-printed JSON lookahead. Never consume unparseable text.
    if !RegExMatch(lines[startLine], "^\s*\{\s*$")
        return 0
    candidateText := lines[startLine]
    Loop Min(63, lines.Length - startLine) {
        candidateLine := startLine + A_Index
        candidateText .= Chr(10) lines[candidateLine]
        if StrLen(candidateText) > 65536
            break
        if !RegExMatch(lines[candidateLine], "^\s*\}\s*$")
            continue
        jsonRecord := UA_TC_JsonRecord(candidateText)
        if IsObject(jsonRecord) {
            jsonRecord["end"] := candidateLine
            return jsonRecord
        }
    }
    return 0
}

UA_TC_ParseEvents(lines, structured := false, classifyJson := false) {
    events := []
    consumedThrough := 0
    for lineNo, lineText in lines {
        if lineNo <= consumedThrough
            continue
        ; Go race detector emits a delimited multiline diagnostic.
        if RegExMatch(lineText, "^\s*={10,}\s*$") && lineNo < lines.Length
            && RegExMatch(lines[lineNo + 1], "i)^\s*WARNING: DATA RACE\s*$") {
            raceText := lineText, raceEnd := 0
            Loop Min(2000, lines.Length - lineNo) {
                raceLine := lines[lineNo + A_Index]
                raceText .= Chr(10) raceLine
                if RegExMatch(raceLine, "^\s*={10,}\s*$") {
                    raceEnd := lineNo + A_Index
                    break
                }
            }
            if raceEnd {
                events.Push(Map("text", raceText, "recognized", true, "safe", true,
                    "level", "warn", "start", lineNo, "end", raceEnd, "race", true))
                consumedThrough := raceEnd
                continue
            }
        }
        jsonRecord := (structured || classifyJson) ? UA_TC_JsonAt(lines, lineNo) : 0
        if IsObject(jsonRecord) {
            consumedThrough := jsonRecord["end"]
            recordText := jsonRecord["text"]
            if !structured {
                recordText := lines[lineNo]
                Loop consumedThrough - lineNo
                    recordText .= Chr(10) lines[lineNo + A_Index]
            }
            parsedEvent := Map("text", recordText, "recognized", true, "safe", true,
                "level", jsonRecord["level"], "start", lineNo, "end", consumedThrough,
                "time", jsonRecord["time"], "structured", true)
            if structured
                parsedEvent["jsonKey"] := jsonRecord["key"]
            events.Push(parsedEvent)
            continue
        }
        continuation := UA_TC_IsContinuation(lineText)
        if events.Length && RegExMatch(events[events.Length]["text"], "^--- FAIL:")
            && RegExMatch(lineText, "^\s+[^ \t].*")
            continuation := true
        if !continuation && events.Length && RegExMatch(events[events.Length]["text"], "i)^(?:panic:|fatal error:|goroutine\s+\d+)")
            continuation := RegExMatch(lineText, "^[\w./*()]+[.\w]+\([^)]*\)\s*$") != 0
        if !continuation && Trim(lineText, " " Chr(9)) = "" && lineNo < lines.Length
            continuation := UA_TC_IsContinuation(lines[lineNo + 1])
        if events.Length && events[events.Length]["recognized"] && !events[events.Length].Get("structured", false) && !events[events.Length].Get("race", false) && continuation {
            events[events.Length]["text"] .= Chr(10) lineText
            events[events.Length]["end"] := lineNo
            continue
        }
        recognized := UA_TC_IsHeader(lineText)
        ; An unfamiliar nonblank continuation makes the preceding event
        ; ambiguous. Do not group or severity-filter that preceding event.
        if !recognized && Trim(lineText, " " Chr(9)) != "" && events.Length
            && events[events.Length]["recognized"] && !events[events.Length].Get("structured", false) && !events[events.Length].Get("race", false)
            events[events.Length]["safe"] := false
        ; Keep ambiguous context adjacent to a recognized event even when
        ; the user opts to exclude standalone unknown text.
        attachedContext := !recognized && events.Length
            && (events[events.Length]["recognized"] || events[events.Length].Get("context", false))
        events.Push(Map("text", lineText, "recognized", recognized, "safe", recognized,
            "level", UA_TC_Level(lineText), "start", lineNo, "end", lineNo, "context", !!attachedContext))
    }
    return events
}

; Detect exact adjacent repeated sequences, including otherwise unrecognized
; multiline diagnostics. Bounded search; no fuzzy grouping of unknown context.
UA_TC_BlockMatches(events, startAt, nextAt, blockSize) {
    Loop blockSize {
        if events[startAt + A_Index - 1]["text"] !== events[nextAt + A_Index - 1]["text"]
            return false
    }
    return true
}

UA_TC_CompactBlocks(events) {
    outputEvents := [], cursorAt := 1, blockCount := 0
    while cursorAt <= events.Length {
        bestSpan := 0, bestCount := 0, bestSaving := 0, bestText := ""
        maxSpan := Min(16, Floor((events.Length - cursorAt + 1) / 2))
        Loop maxSpan {
            spanSize := A_Index
            if events[cursorAt]["safe"] && (spanSize = 1
                || events[cursorAt]["text"] == events[cursorAt + 1]["text"])
                continue
            if events[cursorAt]["text"] !== events[cursorAt + spanSize]["text"]
                continue
            if !UA_TC_BlockMatches(events, cursorAt, cursorAt + spanSize, spanSize)
                continue
            copies := 2
            while cursorAt + (copies + 1) * spanSize - 1 <= events.Length
                && UA_TC_BlockMatches(events, cursorAt, cursorAt + copies * spanSize, spanSize)
                copies++
            sampleLines := []
            Loop spanSize
                sampleLines.Push(events[cursorAt + A_Index - 1]["text"])
            sampleText := UA_TC_Join(sampleLines)
            if Trim(sampleText, " " Chr(9) Chr(10)) = ""
                continue
            lastIndex := cursorAt + copies * spanSize - 1
            annotation := "[block x" copies "; L" events[cursorAt]["start"] "-" events[lastIndex]["end"] "]"
            savings := (copies - 1) * (StrLen(sampleText) + 1) - StrLen(annotation) - 1
            if savings > bestSaving {
                bestSaving := savings, bestSpan := spanSize, bestCount := copies
                bestText := annotation Chr(10) sampleText
            }
        }
        if !bestSpan {
            outputEvents.Push(events[cursorAt])
            cursorAt++
            continue
        }
        lastIndex := cursorAt + bestSpan * bestCount - 1
        outputEvents.Push(Map("text", bestText, "recognized", false, "safe", false, "level", "",
            "start", events[cursorAt]["start"], "end", events[lastIndex]["end"]))
        blockCount += bestCount - 1
        cursorAt := lastIndex + 1
    }
    return Map("events", outputEvents, "blocks", blockCount)
}

UA_TC_Duration(eventText) {
    ; Only conventional Next.js access timing or explicitly labeled
    ; millisecond/second fields. Units must match, and errors stay distinct.
    headerEnd := InStr(eventText, Chr(10))
    headerText := headerEnd ? SubStr(eventText, 1, headerEnd - 1) : eventText
    if RegExMatch(headerText, "i)(?:\bduration(?:_ms|_s)?\s*[:=]\s*|\b(?:GET|POST|PUT|DELETE|PATCH|HEAD|OPTIONS)\s+\S+\s+[1-5]\d{2}\s+in\s+)\K(\d+(?:\.\d+)?)(ms|s)(?=\s*$)", &durationMatch)
        return Map("pos", durationMatch.Pos(1), "length", durationMatch.Len(1), "value", durationMatch[1] + 0, "unit", durationMatch[2])
    return 0
}

UA_TC_TimingKey(eventText, timingInfo) {
    if !IsObject(timingInfo)
        return eventText
    return SubStr(eventText, 1, timingInfo["pos"] - 1) "{DURATION}" SubStr(eventText, timingInfo["pos"] + timingInfo["length"])
}

UA_TC_CorrelationIds(eventText) {
    ids := [], idPos := 1
    idPattern := "i)\b(?:request[_ -]?id|trace[_ -]?id|correlation[_ -]?id)\b[\x22']?\s*[:=]\s*[\x22']?([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{16,64})(?=[\x22'\s,;}|]|$)"
    while (matchAt := RegExMatch(eventText, idPattern, &idMatch, idPos)) {
        ids.Push(StrLower(idMatch[1]))
        idPos := matchAt + idMatch.Len(0)
    }
    return ids
}

UA_TC_GroupKeys(events, similar, options) {
    ; If an ID connects different event signatures in the same dump, retain
    ; that identity in the grouping key. Standalone variable IDs may collapse.
    firstSignature := Map(), protectedIds := Map()
    firstSignature.CaseSense := true
    for eventData in events {
        eventText := eventData["text"]
        timingInfo := similar && options.Get("timings", false) && !eventData.Get("structured", false) ? UA_TC_Duration(eventText) : 0
        signature := similar && eventData.Has("jsonKey") ? "J:" eventData["jsonKey"]
            : (IsObject(timingInfo) ? "D:" : "T:") UA_TC_EventKey(UA_TC_TimingKey(eventText, timingInfo), similar)
        eventData["groupKey"] := signature
        eventData["timing"] := timingInfo
        eventData["ids"] := similar ? UA_TC_CorrelationIds(eventText) : []
        for correlationId in eventData["ids"] {
            if !firstSignature.Has(correlationId)
                firstSignature[correlationId] := signature
            else if firstSignature[correlationId] !== signature
                protectedIds[correlationId] := true
        }
    }
    for eventData in events {
        for correlationId in eventData["ids"] {
            if protectedIds.Has(correlationId)
                eventData["groupKey"] .= "|linked:" correlationId
        }
    }
}

UA_TC_EventTime(eventData) {
    if eventData.Has("time")
        return eventData["time"]
    ; Inspect the header only; a blank line must not become part of a time.
    headerEnd := InStr(eventData["text"], Chr(10))
    headerText := headerEnd ? SubStr(eventData["text"], 1, headerEnd - 1) : eventData["text"]
    return RegExMatch(headerText, UA_TC_TimestampPattern(), &timeMatch) ? Trim(timeMatch[0]) : ""
}

UA_TC_IsFrame(lineText) {
    return RegExMatch(lineText, "i)^\s*(?:at\s+\S.+|File\s+\x22[^\x22]+\x22,\s+line\s+\d+.*|[\w.$<>]+\s+@\s+\S+:\d+|[^\s]+\.go:\d+(?:\s+\+0x[0-9a-f]+)?)\s*$")
}

UA_TC_CompactStacks(outputLines) {
    ; First share full frame tails, then bounded common suffixes. A later
    ; event retains its unique leading frames; only exact suffixes alias.
    stackRecords := [], sharedCount := 0, stackId := 0
    for eventText in outputLines {
        if InStr(eventText, "[stack S") || InStr(eventText, "[same stack S")
            return 0
    }
    for eventIndex, eventText in outputLines {
        stackLines := StrSplit(eventText, Chr(10))
        frameStart := stackLines.Length + 1
        while frameStart > 2 && UA_TC_IsFrame(stackLines[frameStart - 1])
            frameStart--
        frameCount := stackLines.Length - frameStart + 1
        if frameCount >= 2
            stackRecords.Push(Map("index", eventIndex, "lines", stackLines,
                "count", frameCount, "used", false))
    }
    ; Full tails can be arbitrarily long. Common-suffix lookahead is bounded
    ; to 16 frames to keep memory/time proportional to input size.
    Loop 16 {
        suffixLength := A_Index = 1 ? 0 : 18 - A_Index
        tails := Map(), tails.CaseSense := true
        for stackRecord in stackRecords {
            if stackRecord["used"] || (suffixLength && stackRecord["count"] < suffixLength)
                continue
            stackLines := stackRecord["lines"]
            tailCount := suffixLength ? suffixLength : stackRecord["count"]
            tailStart := stackLines.Length - tailCount + 1
            frameText := "", headerText := ""
            for frameIndex, frameLine in stackLines {
                if frameIndex < tailStart
                    headerText .= (frameIndex = 1 ? "" : Chr(10)) frameLine
                else
                    frameText .= (frameIndex = tailStart ? "" : Chr(10)) frameLine
            }
            if !tails.Has(frameText)
                tails[frameText] := []
            tails[frameText].Push([stackRecord, headerText])
        }
        for frameText, occurrences in tails {
            if occurrences.Length < 2
                continue
            nextId := stackId + 1
            definition := "[stack S" nextId "]"
            reference := "[same stack S" nextId "]"
            if (occurrences.Length - 1) * (StrLen(frameText) - StrLen(reference)) <= StrLen(definition) + 1
                continue
            stackId := nextId
            for occurrenceIndex, occurrence in occurrences {
                stackRecord := occurrence[1]
                outputLines[stackRecord["index"]] := occurrence[2] Chr(10) (occurrenceIndex = 1 ? definition Chr(10) frameText : reference)
                stackRecord["used"] := true
            }
            sharedCount += occurrences.Length - 1
        }
    }
    return sharedCount
}

UA_TC_ProgressKey(eventText) {
    ; Only BuildKit's explicit transient byte/time progress. Keep stage ID,
    ; operation, terminal DONE/ERROR, totals and all non-progress details.
    if RegExMatch(eventText, "i)^(#\d+\s+)(?:\d+(?:\.\d+)?\s+)?((?:transferring (?:context|dockerfile)|downloading|extracting):?\s+)(\d+(?:\.\d+)?(?:[kMGT]?B))(?:\s*/\s*(\d+(?:\.\d+)?(?:[kMGT]?B)))?(?:\s+\d+(?:\.\d+)?s)?\s*$", &progressMatch)
        return progressMatch[1] progressMatch[2] "|" progressMatch[4]
    return ""
}

UA_TC_CompactProgress(events) {
    ; Only consecutive matching progress updates, never cross another event.
    resultEvents := [], progressCount := 0, cursorAt := 1
    while cursorAt <= events.Length {
        firstEvent := events[cursorAt], stageKey := UA_TC_ProgressKey(firstEvent["text"])
        endAt := cursorAt
        if stageKey != "" {
            while endAt < events.Length && UA_TC_ProgressKey(events[endAt + 1]["text"]) == stageKey
                endAt++
        }
        if endAt > cursorAt {
            lastEvent := events[endAt]
            condensed := firstEvent["text"] Chr(10) "[progress x" (endAt - cursorAt + 1) "; last] " lastEvent["text"]
            ; Keep first and last samples; only collapse if it is shorter.
            oldLength := 0
            Loop endAt - cursorAt + 1
                oldLength += StrLen(events[cursorAt + A_Index - 1]["text"]) + 1
            if StrLen(condensed) + 1 < oldLength {
                resultEvents.Push(Map("text", condensed, "recognized", false, "safe", false,
                    "level", "", "start", firstEvent["start"], "end", lastEvent["end"]))
                progressCount += endAt - cursorAt - 1
                cursorAt := endAt + 1
                continue
            }
        }
        resultEvents.Push(firstEvent)
        cursorAt++
    }
    return Map("events", resultEvents, "progress", progressCount)
}

UA_TC_RenderEvent(item, removeTimes) {
    eventText := item["text"]
    if removeTimes && !item["structured"]
        eventText := UA_TC_StripTimestamp(eventText)
    if item["count"] <= 1
        return eventText
    if IsObject(item["timing"]) && item["min"] != item["max"] {
        timingInfo := UA_TC_Duration(eventText)
        if IsObject(timingInfo)
            eventText := SubStr(eventText, 1, timingInfo["pos"] - 1) item["min"] "-" item["max"] SubStr(eventText, timingInfo["pos"] + timingInfo["length"])
    }
    splitAt := InStr(eventText, Chr(10))
    headerText := splitAt ? SubStr(eventText, 1, splitAt - 1) : eventText
    tailText := splitAt ? SubStr(eventText, splitAt) : ""
    lastTimestamp := !removeTimes && item["lastTime"] != "" ? "; last " item["lastTime"] : ""
    fullMarker := " [x" item["count"] "; L" item["first"] "-" item["last"] lastTimestamp "]"
    shortMarker := " [x" item["count"] lastTimestamp "]"
    if StrLen(eventText) + StrLen(fullMarker) + 1 > item["totalLength"]
        fullMarker := shortMarker
    return headerText fullMarker tailText
}

UA_TC_CompactEvents(events, similar, groupEvents, errorsOnly, removeTimes, options) {
    progressCount := 0, blockCount := 0, filtered := 0
    filteredLevels := Map(), levelCounts := Map()
    for eventData in events {
        severityKey := eventData["level"] != "" ? eventData["level"] : "unknown"
        levelCounts[severityKey] := levelCounts.Get(severityKey, 0) + 1
    }
    if groupEvents && similar
        UA_TC_GroupKeys(events, true, options)
    if errorsOnly {
        retainedEvents := []
        severitySelection := options.Get("levels", UA_TC_DefaultLevels())
        for eventData in events {
            severityKey := eventData["level"] != "" ? eventData["level"] : "unknown"
            ; Ambiguous recognized events and their context are never dropped.
            canFilter := eventData["safe"] || (!eventData["recognized"] && !eventData.Get("context", false))
            if canFilter && !severitySelection.Get(severityKey, false) {
                filtered++
                filteredLevels[severityKey] := filteredLevels.Get(severityKey, 0) + 1
                continue
            }
            retainedEvents.Push(eventData)
        }
        events := retainedEvents
    }
    routineCount := 0
    if options.Get("routine", false) {
        routineReport := UA_TC_CompactRoutine(events)
        events := routineReport["events"], routineCount := routineReport["count"]
    }
    if options.Get("progress", false) {
        progressReport := UA_TC_CompactProgress(events)
        events := progressReport["events"], progressCount := progressReport["progress"]
    }
    if options.Get("blocks", false) && !errorsOnly {
        blockReport := UA_TC_CompactBlocks(events)
        events := blockReport["events"], blockCount := blockReport["blocks"]
    }
    if !similar || !groupEvents
        UA_TC_GroupKeys(events, false, options)
    grouped := [], seen := Map()
    seen.CaseSense := true
    repeated := 0
    for eventData in events {
        eventText := eventData["text"]
        timingInfo := eventData.Get("timing", 0)
        key := eventData.Get("groupKey", eventText)
        ; Only adjacent equivalent events collapse; preserve ordering across failures.
        if groupEvents && eventData["safe"] && StrLen(eventText) >= 6 && seen.Has(key) && seen[key] = grouped.Length {
            prior := grouped[seen[key]].Clone()
            prior["count"]++
            prior["last"] := eventData["start"]
            prior["lastTime"] := UA_TC_EventTime(eventData)
            prior["totalLength"] += StrLen(eventText) + 1
            if IsObject(timingInfo) {
                prior["min"] := Min(prior["min"], timingInfo["value"])
                prior["max"] := Max(prior["max"], timingInfo["value"])
            }
            if StrLen(UA_TC_RenderEvent(prior, removeTimes)) + 1 <= prior["totalLength"] {
                grouped[seen[key]] := prior
                repeated++
                continue
            }
        }
        item := Map("text", eventText, "count", 1, "first", eventData["start"], "last", eventData["start"],
            "lastTime", UA_TC_EventTime(eventData), "totalLength", StrLen(eventText) + 1,
            "timing", timingInfo, "structured", eventData.Get("structured", false))
        if IsObject(timingInfo)
            item["min"] := timingInfo["value"], item["max"] := timingInfo["value"]
        grouped.Push(item)
        if groupEvents && eventData["safe"] && StrLen(eventText) >= 6
            seen[key] := grouped.Length
    }
    outputLines := []
    for item in grouped
        outputLines.Push(UA_TC_RenderEvent(item, removeTimes))
    sharedCount := options.Get("stacks", false) ? UA_TC_CompactStacks(outputLines) : 0
    if options.Get("stacks", false) {
        for idx, eventText in outputLines {
            raceReport := UA_TC_CompactRace(eventText)
            outputLines[idx] := raceReport["text"]
            sharedCount += raceReport["count"]
        }
    }
    return Map("text", UA_TC_Join(outputLines), "repeated", repeated, "filtered", filtered,
        "blocks", blockCount, "stacks", sharedCount, "progress", progressCount, "filteredLevels", filteredLevels, "levelCounts", levelCounts, "routine", routineCount)
}

; Optional maximum mode: reversible directory aliases only on known source
; location lines. Require net savings including the legend.
UA_TC_AliasPaths(outputText) {
    if InStr(outputText, "{path P")
        return Map("text", outputText, "paths", 0)
    outputLines := StrSplit(outputText, Chr(10))
    prefixes := Map(), prefixes.CaseSense := true
    pathPattern := "i)([a-z]:\\(?:[^\\\r\n\x22'<>|?*():]+\\){2,}|/(?:[\w.@+-]+/){2,})(?=[\w.@+-]+\.(?:ahk|ps1|js|mjs|cjs|jsx|ts|tsx|go|py|cs|java|rs|rb|php)\b)"
    for lineIndex, lineText in outputLines {
        if !UA_TC_IsFrame(lineText) && !RegExMatch(lineText, "i)^\s*(?:----\s+|At\s+|File:\s*)")
            continue
        if !RegExMatch(lineText, pathPattern, &pathMatch)
            continue
        directoryPrefix := pathMatch[1]
        if !prefixes.Has(directoryPrefix)
            prefixes[directoryPrefix] := []
        prefixes[directoryPrefix].Push([lineIndex, pathMatch.Pos(1), pathMatch.Len(1)])
    }
    legends := [], aliasCount := 0
    for directoryPrefix, occurrences in prefixes {
        aliasText := "{path P" (aliasCount + 1) "}"
        legendText := aliasText " = " directoryPrefix
        if occurrences.Length * (StrLen(directoryPrefix) - StrLen(aliasText)) <= StrLen(legendText) + 1
            continue
        aliasCount++
        legends.Push(legendText)
        for occurrence in occurrences {
            lineText := outputLines[occurrence[1]]
            outputLines[occurrence[1]] := SubStr(lineText, 1, occurrence[2] - 1) aliasText SubStr(lineText, occurrence[2] + occurrence[3])
        }
    }
    if aliasCount
        return Map("text", UA_TC_Join(legends) Chr(10) UA_TC_Join(outputLines), "paths", aliasCount)
    return Map("text", outputText, "paths", 0)
}

UA_TC_Join(lines) {
    result := ""
    for idx, lineText in lines
        result .= (idx = 1 ? "" : Chr(10)) lineText
    return result
}

UA_TC_RoutineEntry(eventText) {
    ; Only complete known success records. Preserve names, timings and versions.
    if RegExMatch(eventText, "^ok\s+(\S+)\s+(\d+(?:\.\d+)?s|\(cached\))\s*$", &testMatch)
        return Map("kind", "Go package results", "name", testMatch[1], "detail", "ok " testMatch[2])
    if RegExMatch(eventText, "^\?\s+(\S+)\s+\[no test files\]\s*$", &testMatch)
        return Map("kind", "Go package results", "name", testMatch[1], "detail", "no test files")
    if RegExMatch(eventText, "i)^\s*(?:[✔✓]\s+)?(Container|Network|Volume)\s+(\S+)\s+(Removed|Started|Created|Stopped|Healthy)\s+(\d+(?:\.\d+)?s)\s*$", &dockerMatch)
        return Map("kind", "Docker " dockerMatch[3], "name", dockerMatch[1] " " dockerMatch[2], "detail", dockerMatch[4])
    if RegExMatch(eventText, "^\{") {
        try entryObject := Json.parse(eventText, false, true)
        catch
            return 0
        if !(entryObject is Map) || entryObject.Count != 6
            return 0
        if entryObject.Get("level", "") != "info" || entryObject.Get("msg", "") != "applying ordering migration"
            || !entryObject.Has("ts") || !entryObject.Has("caller") || !entryObject.Has("version") || !entryObject.Has("file")
            return 0
        if Type(entryObject["file"]) != "String" || Type(entryObject["caller"]) != "String"
            || !RegExMatch(entryObject["file"], "^\d+_[\w.-]+\.sql$") || !IsInteger(entryObject["version"])
            return 0
        ; Preserve original numeric timestamp precision rather than reformatting floats.
        if !RegExMatch(eventText, "\x22ts\x22\s*:\s*(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)(?=\s*[,}])", &timeMatch)
            return 0
        return Map("kind", "Applying ordering migrations (not confirmation of success)", "name", entryObject["file"],
            "detail", entryObject["version"] " @ " timeMatch[1], "caller", entryObject["caller"])
    }
    return 0
}

UA_TC_CompactRoutine(events) {
    outputEvents := [], cursorAt := 1, routineCount := 0
    while cursorAt <= events.Length {
        startEvent := events[cursorAt]
        entry := startEvent["safe"] ? UA_TC_RoutineEntry(startEvent["text"]) : 0
        if !IsObject(entry) {
            outputEvents.Push(startEvent), cursorAt++
            continue
        }
        lastAt := cursorAt, entries := [entry], oldLength := StrLen(startEvent["text"]) + 1
        ; Keep runs separate. Only group adjacent entries of the same kind.
        while lastAt < events.Length && events[lastAt + 1]["safe"] {
            nextEntry := UA_TC_RoutineEntry(events[lastAt + 1]["text"])
            if !IsObject(nextEntry) || nextEntry["kind"] != entry["kind"]
                || nextEntry.Get("caller", "") != entry.Get("caller", "")
                break
            lastAt++, entries.Push(nextEntry)
            oldLength += StrLen(events[lastAt]["text"]) + 1
        }
        if entries.Length >= 2 {
            prefix := ""
            if InStr(entry["kind"], "Go ") = 1 {
                if RegExMatch(entry["name"], "^([^/]+/[^/]+/[^/]+/)", &prefixMatch)
                    prefix := prefixMatch[1]
                for item in entries {
                    if SubStr(item["name"], 1, StrLen(prefix)) != prefix {
                        prefix := ""
                        break
                    }
                }
            }
            condensed := "[" entry["kind"] " x" entries.Length "]"
            if entry["kind"] = "Go package results" {
                passedCount := 0
                for item in entries {
                    if InStr(item["detail"], "ok ") = 1
                        passedCount++
                }
                condensed .= " passed=" passedCount " no-tests=" (entries.Length - passedCount)
            }
            if prefix != ""
                condensed .= " prefix=" prefix
            if entry.Has("caller")
                condensed .= " caller=" entry["caller"]
            for item in entries
                condensed .= Chr(10) "  " SubStr(item["name"], StrLen(prefix) + 1) (item["detail"] != "" ? " (" item["detail"] ")" : "")
            if StrLen(condensed) + 1 < oldLength {
                outputEvents.Push(Map("text", condensed, "recognized", false, "safe", false,
                    "level", "info", "start", startEvent["start"], "end", events[lastAt]["end"]))
                routineCount += entries.Length
                cursorAt := lastAt + 1
                continue
            }
        }
        outputEvents.Push(startEvent), cursorAt++
    }
    return Map("events", outputEvents, "count", routineCount)
}

UA_TC_CompactRace(eventText) {
    if !RegExMatch(eventText, "i)^\s*={10,}\s*\nWARNING: DATA RACE")
        return Map("text", eventText, "count", 0)
    raceLines := StrSplit(eventText, Chr(10)), sections := Map(), resultLines := [], cursorAt := 1, stackCount := 0
    sections.CaseSense := true
    while cursorAt <= raceLines.Length {
        headerText := raceLines[cursorAt]
        resultLines.Push(headerText), cursorAt++
        if !RegExMatch(headerText, "i)^\s*(?:(?:Previous )?(?:Read|Write) at .+ by goroutine \d+:|Goroutine \d+ \([^)]+\) created at:)")
            continue
        sectionLines := []
        while cursorAt <= raceLines.Length && RegExMatch(raceLines[cursorAt], "^\s+\S")
            sectionLines.Push(raceLines[cursorAt]), cursorAt++
        sectionText := UA_TC_Join(sectionLines)
        if sectionLines.Length >= 2 && sections.Has(sectionText) {
            marker := "  [same race stack R" sections[sectionText] "]"
            if StrLen(marker) < StrLen(sectionText) {
                resultLines.Push(marker), stackCount++
                continue
            }
        }
        if sectionLines.Length >= 2 {
            stackNumber := sections.Count + 1
            sections[sectionText] := stackNumber
            resultLines.Push("  [race stack R" stackNumber "]")
        }
        for frameLine in sectionLines
            resultLines.Push(frameLine)
    }
    resultText := UA_TC_Join(resultLines)
    return StrLen(resultText) < StrLen(eventText) ? Map("text", resultText, "count", stackCount) : Map("text", eventText, "count", 0)
}

UA_TC_CompactCommands(value) {
    ; Exact command references only; never normalize flags, credentials or arguments.
    commandLines := StrSplit(value, Chr(10)), commandIds := Map(), aliases := 0
    commandIds.CaseSense := true
    for idx, lineText in commandLines {
        if !RegExMatch(lineText, "i)^(.*?)(\bdocker (?:run|compose) .{100,})$", &commandMatch)
            continue
        commandText := commandMatch[2]
        if !commandIds.Has(commandText) {
            commandIds[commandText] := [idx, commandMatch[1], 0]
            continue
        }
        original := commandIds[commandText]
        if !original[3] {
            aliases++
            original[3] := aliases
            commandLines[original[1]] := original[2] "[command C" aliases "] " commandText
        }
        commandLines[idx] := commandMatch[1] "[same command C" original[3] "]"
    }
    return Map("text", UA_TC_Join(commandLines), "count", aliases)
}

; Smart aggregation keeps every occurrence addressable by its source line.
; Only explicit transport metadata may vary; business fields, errors, stack
; frames, attempts and outcomes remain in the semantic key.
UA_TC_SmartJoin(values, separator := ", ") {
    joined := ""
    for value in values
        joined .= (joined = "" ? "" : separator) value
    return joined
}

UA_TC_SmartIdPattern() {
    return "i)(\b(?:request[_ -]?id|trace[_ -]?id|correlation[_ -]?id|span[_ -]?id)\b[\x22']?\s*[:=]\s*[\x22']?)([A-Za-z0-9_.:-]{1,128})(?=[\x22'\s,;}|]|$)"
}

UA_TC_SmartMaskCorrelation(value, &maskCount) {
    ; UUIDs are handled by the existing global UUID alias pass, so a UUID
    ; in a tenant or message and the same UUID in a request share one alias.
    aliases := Map(), aliases.CaseSense := true
    result := "", scanPos := 1
    while (matchAt := RegExMatch(value, UA_TC_SmartIdPattern(), &idMatch, scanPos)) {
        idValue := idMatch[2]
        result .= SubStr(value, scanPos, matchAt - scanPos) idMatch[1]
        if RegExMatch(idValue, "i)^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$")
            || RegExMatch(idValue, "^(?:UUID|CORR)_\d+$") {
            result .= idValue
        } else {
            if !aliases.Has(idValue)
                aliases[idValue] := "CORR_" (aliases.Count + 1)
            result .= aliases[idValue]
            maskCount++
        }
        scanPos := matchAt + idMatch.Len(0)
    }
    return result SubStr(value, scanPos)
}

UA_TC_SmartDuration(rawValue, fieldName) {
    if !RegExMatch(rawValue, "i)^(\d+(?:\.\d+)?)\s*(ms|s|us|µs|ns)?$", &durationMatch)
        return 0
    unit := StrLower(durationMatch[2])
    if unit = "" {
        if RegExMatch(fieldName, "i)(?:ms|millis|milliseconds)$")
            unit := "ms"
        else if RegExMatch(fieldName, "i)(?:seconds)$")
            unit := "s"
        else
            unit := "unit unspecified"
    }
    return Map("value", durationMatch[1] + 0, "unit", unit)
}

UA_TC_SmartHttp(messageText) {
    ; Recognize only complete conventional access-log messages, not arbitrary
    ; prose containing a method/status. Preserve path and query verbatim.
    if !RegExMatch(messageText, "i)^\s*(?:(?:\[(?:http|access|info|log|debug|warn|error)\]|HTTP|ACCESS|INFO|LOG|DEBUG|WARN|ERROR)[: ]*\s+)?(GET|POST|PUT|DELETE|PATCH|HEAD|OPTIONS|CONNECT|TRACE)\s+(\S+?)\s+(?:(?:→|←|->|<-|-|status[:=])\s*)?([1-5]\d{2})(?:\s+(?:-\s*|in\s+|duration[:=]\s*|\()?(\d+(?:\.\d+)?)\s*(ms|s|us|µs|ns)\)?)?\s*$", &accessMatch)
        return 0
    access := Map("method", StrUpper(accessMatch[1]), "path", accessMatch[2], "status", accessMatch[3],
        "key", messageText, "timing", 0)
    if accessMatch[4] != "" {
        access["key"] := SubStr(messageText, 1, accessMatch.Pos(4) - 1) "{DURATION}" SubStr(messageText, accessMatch.Pos(4) + accessMatch.Len(4))
        access["timing"] := Map("value", accessMatch[4] + 0, "unit", StrLower(accessMatch[5]))
        access["rawDuration"] := accessMatch[4] accessMatch[5]
    }
    return access
}

UA_TC_SmartLifecycle(messageText) {
    ; Lifecycle and readiness transitions must remain visible, even when
    ; identical. Exclude generic "not captured yet" from this rule: it is
    ; a recurring failure, not a completed dependency-binding transition.
    return RegExMatch(messageText, "i)\b(?:initiali[sz](?:ation|ing|ed|e)|startup|starting|started|shutdown|shutting down|stopping|stopped|readiness|ready|not ready|bootstrapp?(?:ing|ed)?|health check|dependency binding|pipeline registered|(?:container|dependency)\s+(?:was\s+|is\s+)?(?:bound|unbound|captured|registered)|(?:bound|captured|registered)\s+(?:the\s+)?(?:container|dependency))\b") != 0
}

UA_TC_SmartJson(eventText, groupRetries := true) {
    ; The existing parser has already validated and compacted the JSON.
    ; Walk lexical tokens instead of reserializing numeric data or using a
    ; regex across escaped message strings. Only named scalar metadata at
    ; root or in explicitly recognized transport envelopes is normalized.
    tokenPattern := "\x22(?:\\.|[^\x22\\])*\x22|[{}\[\],:]|[^{}\[\],:\s\x22]+"
    scopes := [], pending := "", cursorPos := 1, signature := "", recordTime := ""
    occurrence := [], timing := Map(), stackTokens := [], lifecycleText := "", retryEvent := false
    methodValue := "", pathValue := "", statusValue := "", messageAccess := 0
    while (tokenPos := RegExMatch(eventText, tokenPattern, &jsonToken, cursorPos)) {
        tokenText := jsonToken[0]
        cursorPos := tokenPos + StrLen(tokenText)
        normalToken := tokenText
        if tokenText = "{" || tokenText = "[" {
            scopes.Push(pending)
            pending := ""
        } else if tokenText = "}" || tokenText = "]" {
            if scopes.Length
                scopes.Pop()
            pending := ""
        } else if SubStr(tokenText, 1, 1) = Chr(34) && RegExMatch(eventText, "\G\s*:", , cursorPos) {
            pending := StrLower(RegExReplace(SubStr(tokenText, 2, -1), "[_-]", ""))
        } else if pending != "" && tokenText != ":" && tokenText != "," {
            fieldName := pending
            pending := ""
            rawScalar := SubStr(tokenText, 1, 1) = Chr(34) ? SubStr(tokenText, 2, -1) : tokenText
            allowed := scopes.Length = 1 || (scopes.Length = 2 && InStr("|metadata|meta|req|request|res|response|", "|" scopes[2] "|"))
            fieldPath := scopes.Length > 1 ? scopes[scopes.Length] "." fieldName : fieldName
            if allowed {
                if InStr("|time|timestamp|ts|@timestamp|", "|" fieldName "|")
                    && RegExMatch(rawScalar, "^(?:\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:[.,]\d+)?(?:Z|[+-]\d{2}:?\d{2})?|\d{10}(?:\.\d+)?|\d{13}(?:\.\d+)?)$") {
                    normalToken := "{TIME}"
                    occurrence.Push(fieldPath "=" rawScalar)
                    if recordTime = ""
                        recordTime := rawScalar
                } else if InStr("|requestid|traceid|correlationid|spanid|", "|" fieldName "|")
                    && RegExMatch(rawScalar, "^[A-Za-z0-9_.:-]{1,128}$") {
                    normalToken := "{ID}"
                    occurrence.Push(fieldPath "=" rawScalar)
                } else if groupRetries && InStr("|attempt|attemptnumber|retryattempt|retrycount|retrynumber|", "|" fieldName "|")
                    && RegExMatch(rawScalar, "^\d+$") {
                    ; Preserve changing retry counters as occurrence data,
                    ; but never normalize outcomes, retry limits or messages.
                    normalToken := "{ATTEMPT}"
                    retryEvent := true
                    occurrence.Push(fieldPath "=" rawScalar)
                } else if InStr("|duration|durationms|durationseconds|durations|durationsec|requestduration|requestdurationms|responsetime|responsetimems|elapsed|elapsedms|latency|latencyms|", "|" fieldName "|") {
                    parsedDuration := UA_TC_SmartDuration(rawScalar, fieldName)
                    if IsObject(parsedDuration) {
                        normalToken := "{DURATION:" parsedDuration["unit"] "}"
                        occurrence.Push(fieldPath "=" rawScalar)
                        timing[fieldPath "|" parsedDuration["unit"]] := parsedDuration
                    }
                }
                if InStr("|message|msg|event|eventname|action|", "|" fieldName "|")
                    lifecycleText .= " " rawScalar
                if fieldName = "message" || fieldName = "msg" {
                    accessCandidate := UA_TC_SmartHttp(rawScalar)
                    if IsObject(accessCandidate) {
                        if !IsObject(messageAccess) || scopes.Length = 1
                            messageAccess := accessCandidate
                        if IsObject(accessCandidate["timing"]) {
                            normalToken := Chr(34) accessCandidate["key"] Chr(34)
                            occurrence.Push(fieldPath ".duration=" accessCandidate["rawDuration"])
                            timing[fieldPath ".duration|" accessCandidate["timing"]["unit"]] := accessCandidate["timing"]
                        }
                    }
                }
                if (fieldName = "method" || fieldName = "httpmethod") && (methodValue = "" || scopes.Length = 1)
                    methodValue := rawScalar
                if InStr("|path|url|requestpath|requesturl|", "|" fieldName "|") && (pathValue = "" || scopes.Length = 1)
                    pathValue := rawScalar
                if InStr("|status|statuscode|httpstatus|httpstatuscode|", "|" fieldName "|") && (statusValue = "" || scopes.Length = 1)
                    statusValue := rawScalar
            }
            if InStr("|stack|stacktrace|", "|" fieldName "|") && SubStr(tokenText, 1, 1) = Chr(34)
                && StrLen(tokenText) >= 70 && InStr(tokenText, "\n")
                stackTokens.Push(Map("pos", tokenPos, "length", StrLen(tokenText), "value", tokenText))
        }
        signature .= normalToken
    }
    access := IsObject(messageAccess) ? messageAccess : 0
    if !IsObject(access) && RegExMatch(methodValue, "i)^(?:GET|POST|PUT|DELETE|PATCH|HEAD|OPTIONS|CONNECT|TRACE)$")
        && pathValue != "" && RegExMatch(statusValue, "^[1-5]\d{2}$")
        access := Map("method", StrUpper(methodValue), "path", pathValue, "status", statusValue)
    return Map("key", "J:" signature, "time", recordTime, "occurrence", occurrence,
        "timing", timing, "http", access, "protected", UA_TC_SmartLifecycle(lifecycleText),
        "stackTokens", stackTokens, "retry", retryEvent)
}

UA_TC_SmartPlain(eventData, groupRetries := true) {
    eventText := eventData["text"], recordTime := UA_TC_EventTime(eventData)
    ; Preserve multiline diagnostics and unknown context. Normalize only a
    ; leading timestamp, explicit correlation fields and recognized timings.
    body := UA_TC_StripTimestamp(eventText)
    occurrence := [], timing := Map()
    if recordTime != ""
        occurrence.Push("time=" recordTime)
    headerEnd := InStr(body, Chr(10))
    headerText := headerEnd ? SubStr(body, 1, headerEnd - 1) : body
    access := UA_TC_SmartHttp(headerText)
    if IsObject(access) && IsObject(access["timing"]) {
        body := access["key"] (headerEnd ? SubStr(body, headerEnd) : "")
        occurrence.Push("duration=" access["rawDuration"])
        timing["duration|" access["timing"]["unit"]] := access["timing"]
    } else {
        timingInfo := UA_TC_Duration(body)
        if IsObject(timingInfo) {
            occurrence.Push("duration=" timingInfo["value"] timingInfo["unit"])
            timing["duration|" timingInfo["unit"]] := timingInfo
            body := UA_TC_TimingKey(body, timingInfo)
        }
    }
    scanPos := 1, signature := ""
    ; IDs in stack text or error messages are retained unless explicitly
    ; labeled as transport correlation metadata.
    while (matchAt := RegExMatch(body, UA_TC_SmartIdPattern(), &idMatch, scanPos)) {
        signature .= SubStr(body, scanPos, matchAt - scanPos) idMatch[1] "{ID}"
        occurrence.Push(Trim(idMatch[1], " " Chr(34) Chr(39) ":=") "=" idMatch[2])
        scanPos := matchAt + idMatch.Len(0)
    }
    signature .= SubStr(body, scanPos)
    retryEvent := false
    if groupRetries {
        attemptPattern := "i)(\b(?:attempt|attempt[_ -]?number|retry[_ -]?attempt|retry[_ -]?count|retry[_ -]?number)\s*[:=]\s*)(\d+)(?=\D|$)"
        attemptPos := 1, attemptKey := ""
        while (foundAt := RegExMatch(signature, attemptPattern, &attemptMatch, attemptPos)) {
            attemptKey .= SubStr(signature, attemptPos, foundAt - attemptPos) attemptMatch[1] "{ATTEMPT}"
            retryEvent := true
            occurrence.Push(Trim(attemptMatch[1], " :=") "=" attemptMatch[2])
            attemptPos := foundAt + attemptMatch.Len(0)
        }
        signature := attemptKey SubStr(signature, attemptPos)
    }
    return Map("key", "T:" signature, "time", recordTime, "occurrence", occurrence,
        "timing", timing, "http", access, "protected", UA_TC_SmartLifecycle(headerText), "stackTokens", [], "retry", retryEvent)
}

UA_TC_SmartAddOccurrence(record, eventData, metadata) {
    ; Keep source-line ranges, timestamps and every normalized value.
    sourceLine := "L" eventData["start"] (eventData["end"] > eventData["start"] ? "-" eventData["end"] : "")
    record["occurrences"].Push(sourceLine (metadata["occurrence"].Length ? " " UA_TC_SmartJoin(metadata["occurrence"], " ") : ""))
    for metricKey, metric in metadata["timing"] {
        amount := metric["value"]
        if !record["timings"].Has(metricKey)
            record["timings"][metricKey] := Map("count", 1, "min", amount, "max", amount, "sum", amount, "unit", metric["unit"])
        else {
            stats := record["timings"][metricKey]
            stats["count"]++
            stats["min"] := Min(stats["min"], amount)
            stats["max"] := Max(stats["max"], amount)
            stats["sum"] += amount
        }
    }
}

UA_TC_SmartShareJsonStacks(records) {
    counts := Map(), counts.CaseSense := true
    definitions := Map(), definitions.CaseSense := true
    for record in records
        for stackToken in record["stackTokens"] {
            tokenValue := stackToken["value"]
            counts[tokenValue] := counts.Get(tokenValue, 0) + 1
        }
    shared := 0
    for record in records {
        replacements := []
        for stackToken in record["stackTokens"] {
            tokenValue := stackToken["value"]
            if counts[tokenValue] < 2
                continue
            if !definitions.Has(tokenValue) {
                definitions[tokenValue] := definitions.Count + 1
                record["defines"].Push("JS" definitions[tokenValue])
            } else {
                replacements.Push(Map("pos", stackToken["pos"], "length", stackToken["length"],
                    "text", Chr(34) "[same JSON stack JS" definitions[tokenValue] "]" Chr(34)))
                shared++
            }
        }
        ; Reverse source offsets so replacement never shifts a later token.
        Loop replacements.Length {
            replacement := replacements[replacements.Length - A_Index + 1]
            original := record["text"]
            record["text"] := SubStr(original, 1, replacement["pos"] - 1) replacement["text"] SubStr(original, replacement["pos"] + replacement["length"])
        }
    }
    return shared
}

UA_TC_SmartRedact(value) {
    ; Mask quoted JSON headers as a whole, respecting escaped quotes. The
    ; existing shared masker handles URI userinfo, tokens and key/value logs.
    ; Count inserted redaction markers, not individual regex substitutions.
    RegExReplace(value, "\[REDACTED(?:_JWT)?\]", "", &beforeCount)
    headerKeys := "(?:authorization|proxy-authorization|cookie|set-cookie|x-api-key|x-auth-token|x-access-token|x-session-token|client[_-]?secret|private[_-]?key|id[_-]?token|connection[_-]?string|database[_-]?url|redis[_-]?url|mongo(?:db)?[_-]?(?:uri|url)|dsn)"
    value := RegExReplace(value, "i)(\x22" headerKeys "\x22\s*:\s*\x22)(?:\\.|[^\x22\\])*(\x22)", "$1[REDACTED]$2")
    ; Node HTTP loggers commonly represent Set-Cookie as an array.
    value := RegExReplace(value, "i)(\x22" headerKeys "\x22\s*:\s*)\[\s*(?:\x22(?:\\.|[^\x22\\])*\x22\s*(?:,\s*\x22(?:\\.|[^\x22\\])*\x22\s*)*)\]", "$1[" Chr(34) "[REDACTED]" Chr(34) "]")
    value := RegExReplace(value, "im)^([ \t]*(?:authorization|cookie|set-cookie|x-api-key|proxy-authorization|x-auth-token|x-access-token|x-session-token)\s*:\s*)[^\r\n]+", "$1[REDACTED]")
    value := UA_TC_MaskSecrets(value)
    RegExReplace(value, "\[REDACTED(?:_JWT)?\]", "", &afterCount)
    return Map("text", value, "count", Max(0, afterCount - beforeCount))
}

UA_TC_SmartClean(cleaned, options) {
    ; Smart mode is intentionally independent of the existing lossy filters,
    ; repeated-block compaction and routine-CI summaries.
    secretReport := options.Get("redact", false) ? UA_TC_SmartRedact(cleaned) : Map("text", cleaned, "count", 0)
    cleaned := secretReport["text"]
    if options.Get("trailing", false)
        cleaned := RegExReplace(cleaned, "m)[ \t]+$", "")
    events := UA_TC_ParseEvents(StrSplit(cleaned, Chr(10)), options.Get("structured", false), true)
    groupSimilar := options.Get("group", false)
    groupHttp := options.Get("smart_http", false)
    groupRetries := options.Get("smart_retries", false)
    shareStacks := options.Get("stacks", false)
    includeTimingStats := options.Get("timings", false)
    groups := Map(), groups.CaseSense := true
    exactSeen := Map(), exactSeen.CaseSense := true
    records := [], levelCounts := Map()
    repeated := 0, exactDuplicates := 0, protectedCount := 0, recordCount := 0, httpRecords := 0, firstTime := "", lastTime := ""
    for eventData in events {
        eventText := eventData["text"]
        if Trim(eventText, " " Chr(9) Chr(10)) = "" {
            ; Blank separators are not records, but preserve them verbatim.
            records.Push(Map("text", eventText, "blank", true, "stackTokens", [], "defines", []))
            continue
        }
        recordCount++
        metadata := eventData.Get("structured", false) ? UA_TC_SmartJson(eventText, groupRetries) : UA_TC_SmartPlain(eventData, groupRetries)
        access := metadata["http"]
        ; HTTP has its own toggle. General semantic grouping must not
        ; implicitly re-enable HTTP aggregation when it is unchecked.
        canGroup := IsObject(access) ? groupHttp : (groupSimilar || (groupRetries && metadata["retry"]))
        severityKey := eventData["level"] != "" ? eventData["level"] : "unknown"
        if IsObject(access) {
            httpRecords++
            severityKey := Integer(access["status"]) >= 400 ? "error" : (severityKey = "unknown" ? "info" : severityKey)
        }
        levelCounts[severityKey] := levelCounts.Get(severityKey, 0) + 1
        if metadata["time"] != "" {
            if firstTime = ""
                firstTime := metadata["time"]
            lastTime := metadata["time"]
        }
        safe := eventData["safe"] || (IsObject(access) && !InStr(eventText, Chr(10)))
        if metadata["protected"]
            protectedCount++
        if safe {
            if exactSeen.Has(eventText)
                exactDuplicates++
            else
                exactSeen[eventText] := true
        }
        groupKey := metadata["key"]
        ; Preserve all unknown, ambiguous and lifecycle events individually.
        ; Non-adjacent duplicates keep every source line and variable value.
        if canGroup && safe && !metadata["protected"] && groups.Has(groupKey) {
            record := groups[groupKey]
            UA_TC_SmartAddOccurrence(record, eventData, metadata)
            repeated++
            continue
        }
        record := Map("text", eventText, "blank", false, "line", eventData["start"],
            "end", eventData["end"], "http", access, "occurrences", [], "timings", Map(),
            "stackTokens", metadata["stackTokens"], "defines", [], "protected", metadata["protected"])
        UA_TC_SmartAddOccurrence(record, eventData, metadata)
        records.Push(record)
        if canGroup && safe && !metadata["protected"]
            groups[groupKey] := record
    }
    ; Preserve a full first stack. Later identical JSON stack fields and
    ; plain stack tails reference it without losing unique event messages.
    sharedStacks := shareStacks ? UA_TC_SmartShareJsonStacks(records) : 0
    representativeTexts := []
    for record in records
        representativeTexts.Push(record["text"])
    if shareStacks
        sharedStacks += UA_TC_CompactStacks(representativeTexts)
    httpGroups := 0, outputLines := []
    for index, record in records {
        if record["blank"] {
            outputLines.Push(record["text"])
            continue
        }
        count := record["occurrences"].Length
        prefix := "L" record["line"] (record["end"] > record["line"] ? "-" record["end"] : "")
        if count > 1 {
            if IsObject(record["http"]) {
                access := record["http"]
                prefix .= " [HTTP " access["method"] " " access["path"] " -> " access["status"] " x" count "]"
                httpGroups++
            } else
                prefix .= " [x" count "]"
        }
        if record["defines"].Length
            prefix .= " [defines JSON stack " UA_TC_SmartJoin(record["defines"]) "]"
        outputLines.Push(prefix " " representativeTexts[index])
        if count > 1 {
            outputLines.Push("  Occurrences: " UA_TC_SmartJoin(record["occurrences"], "; "))
            if includeTimingStats {
                for metricKey, stats in record["timings"] {
                    metricName := SubStr(metricKey, 1, InStr(metricKey, "|") - 1)
                    outputLines.Push("  Timing " metricName " (" stats["unit"] "): n=" stats["count"]
                        . ", min=" stats["min"] ", max=" stats["max"] ", avg=" Round(stats["sum"] / stats["count"], 3))
                }
            }
        }
    }
    ; Apply the existing stable alias engine once over the entire result,
    ; including occurrence references, after all semantic comparisons.
    outputText := UA_TC_Join(outputLines), correlationMasks := 0
    if options.Get("mask_uuid", false)
        outputText := UA_TC_SmartMaskCorrelation(outputText, &correlationMasks)
    privacyReport := UA_TC_MaskIdentifiers(outputText, options)
    masked := privacyReport["count"] + correlationMasks
    summary := "[Smart Log Cleanup] " recordCount " records; " repeated " grouped; " exactDuplicates
        . " identical records after parsing/redaction; " httpRecords " HTTP records in " httpGroups " repeated HTTP groups; " protectedCount
        . " lifecycle records kept; " sharedStacks " stack references; " secretReport["count"]
        . " secrets redacted; " masked " identifier occurrences masked; 0 records filtered."
    if firstTime != ""
        summary .= Chr(10) "First/last observed timestamps: " firstTime " / " lastTime
    summary .= Chr(10) "L = original source line; grouped occurrences retain their positions and transport metadata."
    resultText := options.Get("smart_summary", false) ? summary Chr(10) Chr(10) privacyReport["text"] : privacyReport["text"]
    ; The shared editor has a one-million-character limit. Do not silently
    ; truncate evidence if references make an unusually dense log larger.
    if StrLen(resultText) > 1000000
        throw ValueError("Smart Log Cleanup output exceeds the preview limit. Split the input into smaller chunks.")
    return Map("text", resultText, "smartRecords", recordCount, "repeated", repeated,
        "exactDuplicates", exactDuplicates, "httpGroups", httpGroups, "httpRecords", httpRecords, "protected", protectedCount,
        "stacks", sharedStacks, "redacted", secretReport["count"], "masked", masked,
        "filtered", 0, "removed", 0, "paths", 0, "levelCounts", levelCounts)
}

; Version 1 of Smart used only a master flag. Existing saved presets
; retain their original behavior; explicit new checkboxes always win.
UA_TC_SmartOptions(options) {
    if !options.Get("smart", false) || options.Has("smart_http") || options.Has("smart_retries") || options.Has("smart_summary")
        return options
    migrated := options.Clone()
    for opId in ["group", "structured", "stacks", "timings", "smart_http", "smart_retries", "smart_summary"]
        migrated[opId] := true
    return migrated
}

UA_TC_Clean(inputText, options) {
    options := UA_TC_SmartOptions(options)
    if StrLen(inputText) > 1000000
        throw ValueError("Text Cleanup accepts up to 1,000,000 characters per preview.")
    cleaned := UA_TC_Normalize(inputText)
    if options.Get("ansi", false) {
        cleaned := RegExReplace(cleaned, "\x1B\][^\x07\x1B]*(?:\x07|\x1B\\)", "")
        cleaned := RegExReplace(cleaned, "\x1B\[[0-?]*[ -/]*[@-~]", "")
    }
    smartMode := options.Get("smart", false)
    if smartMode {
        ; Smart cleanup is deliberately non-filtering and uses one privacy
        ; pass across all representatives and occurrence references.
        return UA_TC_SmartClean(cleaned, options)
    }
    if options.Get("redact", false)
        cleaned := UA_TC_MaskSecrets(cleaned)
    logSafe := options.Get("group", false) || options.Get("exact_events", false) || options.Get("errors", false)
        || options.Get("structured", false) || options.Get("routine", false) || options.Get("stacks", false)
        || options.Get("commands", false) || options.Get("blocks", false) || options.Get("progress", false)
    if !logSafe && options.Get("nonlatin", false)
        cleaned := RegExReplace(cleaned, "(?:(?!\p{Latin})\p{L})\p{M}*", "")
    if !logSafe && options.Get("corrections", false)
        cleaned := UA_TX_Transform("saved_corrections", cleaned)
    if !logSafe && options.Get("whitespace", false)
        cleaned := UA_TX_Transform("whitespace", cleaned)
    if options.Get("trailing", false)
        cleaned := RegExReplace(cleaned, "m)[ \t]+$", "")
    inputLines := StrSplit(cleaned, Chr(10))
    ; Parse before removing blank lines so event locations remain meaningful.
    groupSimilar := options.Get("group", false)
    groupExact := options.Get("exact_events", false)
    if groupSimilar || groupExact || options.Get("errors", false) || options.Get("structured", false)
        || options.Get("blocks", false) || options.Get("stacks", false) || options.Get("progress", false) || options.Get("routine", false) {
        report := UA_TC_CompactEvents(UA_TC_ParseEvents(inputLines, options.Get("structured", false), options.Get("errors", false)), groupSimilar,
            groupSimilar || groupExact, options.Get("errors", false), options.Get("timestamps", false), options)
        cleaned := report["text"]
    } else {
        report := Map("repeated", 0, "filtered", 0)
        if options.Get("timestamps", false) {
            for idx, lineText in inputLines
                inputLines[idx] := UA_TC_StripTimestamp(lineText)
            cleaned := UA_TC_Join(inputLines)
        }
    }
    finalLines := [], seenLines := Map()
    seenLines.CaseSense := true
    removedLines := 0
    for lineText in StrSplit(cleaned, Chr(10)) {
        if (options.Get("blank", false) && Trim(lineText, " " Chr(9)) = "")
            || (!logSafe && options.Get("duplicates", false) && seenLines.Has(lineText)) {
            removedLines++
            continue
        }
        if !logSafe && options.Get("duplicates", false)
            seenLines[lineText] := true
        finalLines.Push(lineText)
    }
    report["text"] := UA_TC_Join(finalLines)
    report["paths"] := 0
    if options.Get("paths", false) && !options.Get("mask_paths", false) {
        pathReport := UA_TC_AliasPaths(report["text"])
        report["text"] := pathReport["text"], report["paths"] := pathReport["paths"]
    }
    report["commands"] := 0
    if options.Get("commands", false) {
        commandReport := UA_TC_CompactCommands(report["text"])
        report["text"] := commandReport["text"], report["commands"] := commandReport["count"]
    }
    ; Mask after grouping to avoid conflating events with different identifiers.
    privacyReport := UA_TC_MaskIdentifiers(report["text"], options)
    report["text"] := privacyReport["text"], report["masked"] := privacyReport["count"]
    report["removed"] := removedLines
    return report
}

UA_TC_PresetNames() {
    return ["Smart Log Cleanup", "Errors and Warnings", "General Text", "Code Cleanup", "Privacy Masking", "Custom"]
}

UA_TC_AllLevels() {
    severitySelection := Map()
    for severityKey in UA_TC_LevelNames()
        severitySelection[severityKey] := true
    return severitySelection
}

UA_TC_LoadPresets(path := "") {
    if path = ""
        path := UA_GetConfigPath("TextCleanupPresets.json")
    savedData := Map()
    savedData.CaseSense := false
    if !FileExist(path)
        return savedData
    parsedData := Json.parse(FileRead(path, "UTF-8"), false, true)
    if !(parsedData is Map)
        throw ValueError("Invalid Text Cleanup preset file.")
    for presetName, rawOptions in parsedData {
        UA_TC_ValidatePresetName(presetName)
        if savedData.Has(presetName)
            throw ValueError("Duplicate saved preset name.")
        savedData[presetName] := UA_TC_SanitizePreset(rawOptions)
    }
    return savedData
}

UA_TC_ValidatePresetName(presetName) {
    if StrLen(presetName) < 1 || StrLen(presetName) > 60 || RegExMatch(presetName, "[\x00-\x1F]")
        throw ValueError("Enter a preset name between 1 and 60 characters.")
    ; Retired preset names remain reserved for existing action IDs.
    for builtinName, _ in UA_TC_Presets() {
        if StrLower(builtinName) = StrLower(presetName)
            throw ValueError("Built-in presets cannot be overwritten.")
    }
}

UA_TC_StorePresets(savedData, path := "") {
    defaultPath := path = ""
    if defaultPath
        path := UA_GetConfigPath("TextCleanupPresets.json")
    UA_Config_Write(path, savedData)
    if defaultPath
        UA_TC_ActionPresets(true)
}

UA_TC_SanitizePreset(rawOptions) {
    if !(rawOptions is Map)
        throw ValueError("Invalid saved preset.")
    rawOptions := UA_TC_SmartOptions(rawOptions)
    selectedOptions := Map()
    for operation in UA_TC_Operations()
        selectedOptions[operation[1]] := !!rawOptions.Get(operation[1], false)
    severitySelection := UA_TC_AllLevels()
    if rawOptions.Has("levels") && rawOptions["levels"] is Map {
        ; Explicit level maps are allowlists, just as in UA_TC_CompactEvents.
        ; Missing entries must stay disabled after saving or restoring a preset.
        for severityKey in UA_TC_LevelNames()
            severitySelection[severityKey] := !!rawOptions["levels"].Get(severityKey, false)
    } else if selectedOptions["errors"]
        severitySelection := UA_TC_DefaultLevels()
    selectedOptions["levels"] := severitySelection
    return selectedOptions
}

UA_TC_OptionsForPreset(presetName) {
    selectedOptions := Map()
    for opId in UA_TC_Presets()[presetName]
        selectedOptions[opId] := true
    selectedOptions["levels"] := selectedOptions.Get("errors", false) ? UA_TC_DefaultLevels() : UA_TC_AllLevels()
    return selectedOptions
}

 ; Named presets participate in the shared launcher action catalog. IDs
; encode normalized UTF-16 names (no hash collisions or INI punctuation).
UA_TC_PresetActionKey(presetName) {
    nameText := StrLower(presetName)
    nameBuffer := Buffer(StrPut(nameText, "UTF-16") * 2, 0)
    StrPut(nameText, nameBuffer, "UTF-16")
    actionKey := "text_cleanup_clip_"
    Loop StrLen(nameText)
        actionKey .= Format("{:04x}", NumGet(nameBuffer, (A_Index - 1) * 2, "UShort"))
    return actionKey
}

UA_TC_IsPresetAction(actionKey) {
    return RegExMatch(actionKey, "^text_cleanup_clip_(?:[0-9a-f]{4}){1,60}$") != 0
}

; Retired presets are not advertised in pickers. Existing launchers
; retain their original cleanup options and may still invoke them.
UA_TC_LegacyPresetAction(actionKey) {
    for presetName in ["AI-ready Logs", "Exact Log Cleanup", "Maximum Logs"]
        if actionKey = UA_TC_PresetActionKey(presetName)
            return Map("name", presetName, "options", UA_TC_OptionsForPreset(presetName))
    return 0
}

UA_TC_BuildPresetActions(savedData) {
    actions := Map()
    for presetName in UA_TC_PresetNames() {
        if presetName = "Custom"
            continue
        actions[UA_TC_PresetActionKey(presetName)] := Map("name", presetName,
            "options", UA_TC_OptionsForPreset(presetName))
    }
    for presetName, presetOptions in savedData {
        UA_TC_ValidatePresetName(presetName)
        actions[UA_TC_PresetActionKey(presetName)] := Map("name", presetName,
            "options", UA_TC_SanitizePreset(presetOptions))
    }
    return actions
}

UA_TC_ActionPresets(refresh := false) {
    static cachedActions := 0
    if refresh || !IsObject(cachedActions) {
        try cachedActions := UA_TC_BuildPresetActions(UA_TC_LoadPresets())
        catch
            ; A corrupt custom preset file must not break unrelated launchers.
            cachedActions := UA_TC_BuildPresetActions(Map())
    }
    return cachedActions
}

UA_TC_AppendPresetActions(actionList) {
    for actionKey, presetEntry in UA_TC_ActionPresets() {
        UA_MM_MapActions("Text Cleanup", actionKey)
        actionList.Push({key:actionKey, name:"Text Cleanup: " presetEntry["name"] " (clipboard)",
            shortcut:"", context:"global"})
    }
}

UA_TC_ClipboardSequence() => DllCall("User32\GetClipboardSequenceNumber", "UInt")

UA_TC_ReadClipboardText() {
    ; Do not interpret Explorer file copies as newline-separated paths.
    if DllCall("User32\IsClipboardFormatAvailable", "UInt", 15, "Int")
        return ""
    if !DllCall("User32\IsClipboardFormatAvailable", "UInt", 13, "Int")
        && !DllCall("User32\IsClipboardFormatAvailable", "UInt", 1, "Int")
        return ""
    return A_Clipboard
}

UA_TC_RunClipboardPreset(actionKey, *) {
    if !UA_ModuleEnabled("Text Cleanup")
        return false
    availablePresets := UA_TC_ActionPresets()
    presetEntry := availablePresets.Has(actionKey) ? availablePresets[actionKey] : UA_TC_LegacyPresetAction(actionKey)
    if !IsObject(presetEntry) {
        UA_Item_Notify("Text Cleanup preset is no longer available.")
        return false
    }
    try {
        sequenceBefore := UA_TC_ClipboardSequence()
        originalText := UA_TC_ReadClipboardText()
        sequenceRead := UA_TC_ClipboardSequence()
        if sequenceBefore != sequenceRead {
            UA_Item_Notify("Clipboard changed. Copy your text and try again.")
            return false
        }
        if originalText = "" {
            UA_Item_Notify("Copy text before running a cleanup preset.")
            return false
        }
        report := UA_TC_Clean(originalText, presetEntry["options"])
        outputText := report["text"]
        ; Never erase a clipboard because an aggressive preset removed everything.
        if outputText = "" {
            UA_Item_Notify("Cleanup produced empty output. Clipboard unchanged; review in Text Cleanup.")
            return false
        }
        ; Avoid overwriting a newer copy made while processing.
        if UA_TC_ClipboardSequence() != sequenceRead {
            UA_Item_Notify("Clipboard changed during cleanup. New content preserved.")
            return false
        }
        if outputText == originalText {
            UA_Item_Notify(presetEntry["name"] ": no changes needed.")
            return true
        }
        A_Clipboard := outputText
        savedPercent := Round((StrLen(originalText) - StrLen(outputText)) * 100 / StrLen(originalText), 1)
        UA_Item_Notify(presetEntry["name"] ": clipboard cleaned (" savedPercent "% reduction).")
        return true
    } catch {
        ; Do not log clipboard text, credentials or parser exceptions.
        UA_Item_Notify("Clipboard cleanup failed. Review the text in Text Cleanup.")
        return false
    }
}

UA_TC_TranslationPattern(sourceLanguage) {
    switch sourceLanguage {
        case "zh-CN": return "[\p{Han}]+(?:[ \t]+[\p{Han}]+)*"
        case "ja": return "[\p{Han}\p{Hiragana}\p{Katakana}]+(?:[ \t]+[\p{Han}\p{Hiragana}\p{Katakana}]+)*"
        case "ko": return "[\p{Hangul}]+(?:[ \t]+[\p{Hangul}]+)*"
        case "ar", "ur": return "[\p{Arabic}\p{M}]+(?:[ \t]+[\p{Arabic}\p{M}]+)*"
        case "ru", "uk": return "[\p{Cyrillic}\p{M}]+(?:[ \t]+[\p{Cyrillic}\p{M}]+)*"
        case "hi": return "[\p{Devanagari}\p{M}]+(?:[ \t]+[\p{Devanagari}\p{M}]+)*"
        default: throw ValueError("Unsupported source script.")
    }
}

UA_TC_Translate(inputText, sourceLanguage, request, tick) {
    ; Validate the whole request before transmitting. Repeated phrases are
    ; memoized only for this operation; arbitrary note/log contents never
    ; enter Smart Rename's persistent filename cache.
    pattern := UA_TC_TranslationPattern(sourceLanguage)
    phrases := Map(), phrases.CaseSense := true
    position := 1, matches := []
    while (foundAt := RegExMatch(inputText, pattern, &phraseMatch, position)) {
        phrase := phraseMatch[0]
        if StrPut(phrase, "UTF-8") - 1 > 500
            throw ValueError("A translation segment exceeds 500 bytes. Select a smaller portion.")
        phrases[phrase] := ""
        if phrases.Count > 20 || matches.Length >= 10000
            throw ValueError("Translate at most 20 distinct phrases at a time. Select a smaller portion.")
        matches.Push([foundAt, phrase])
        position := foundAt + StrLen(phrase)
    }
    networkState := Map("blocked", "", "failures", 0, "active", "")
    for phrase, unusedValue in phrases {
        tick.Call()
        phrases[phrase] := request.Call(phrase, sourceLanguage, "en", networkState, tick)
    }
    outputText := "", position := 1
    for span in matches {
        outputText .= SubStr(inputText, position, span[1] - position) phrases[span[2]]
        position := span[1] + StrLen(span[2])
    }
    return outputText SubStr(inputText, position)
}

UA_TC_Open(sourceHwnd := 0, *) {
    if !UA_ModuleEnabled("Text Cleanup")
        return false
    if !sourceHwnd
        sourceHwnd := WinExist("A")
    selectedText := UA_TX_GetSelectedText(sourceHwnd)
    return UA_TC_Show(selectedText)
}

UA_TC_Show(inputText := "", noteApply := 0) {
    global UA_TC_Window
    if !UA_ModuleEnabled("Text Cleanup")
        return false
    if IsObject(UA_TC_Window) {
        UA_TC_Window.win.Show()
        UA_Item_Notify("Text Cleanup is already open; close it before importing another selection.")
        return false
    }
    UA_TC_Window := UA_TC_Editor(inputText, noteApply)
    return true
}

; A model may stop early, return a tool invocation, or invent an answer.
; Only a nonempty, complete text response may replace the preview.
UA_TC_AIRefinedOutput(result) {
    if !(result is Map) || !result.Get("ok", false)
        throw Error(result is Map ? result.Get("error", "AI refinement failed.") : "Invalid AI response.")
    if result.Get("finishReason", "") != "stop"
        throw Error("The model did not finish a complete text response. The previous preview was kept.")
    content := result.Get("content", "")
    if Type(content) != "String" || Trim(content) = "" || StrLen(content) > 1000000
        throw Error("The model returned empty or invalid text. The previous preview was kept.")
    return content
}

class UA_TC_Editor {
    __New(inputText, noteApply) {
        this.busy := false, this.cancelRequested := false, this.noteApply := noteApply, this.outputReady := false
        this.aiRunning := false, this.aiJob := ""
        this.previewTimer := ObjBindMethod(this, "Preview")
        this.win := cleanupGui := Gui("+Resize +MinSize900x755", "Text Cleanup")
        Theme.ApplyWindow(cleanupGui)
        cleanupGui.MarginX := 14, cleanupGui.MarginY := 12
        cleanupGui.SetFont("s9", "Segoe UI")
        this.advanced := false, this.moreVisible := false
        this.presetsWritable := true, this.savedPresets := Map(), this.presetLoadError := ""
        try this.savedPresets := UA_TC_LoadPresets()
        catch as presetErr {
            this.presetsWritable := false
            this.presetLoadError := "Cannot read saved presets: " presetErr.Message
        }
        cleanupGui.AddText("x14 y16", "Preset")
        this.preset := cleanupGui.AddDropDownList("x62 y12 w205 Choose1", UA_TC_PresetNames())
        this.preset.OnEvent("Change", ObjBindMethod(this, "PresetChanged"))
        this.saveButton := cleanupGui.AddButton("x275 y12 w90 h26", "Save preset")
        this.saveButton.OnEvent("Click", ObjBindMethod(this, "SavePreset"))
        this.deleteButton := cleanupGui.AddButton("x373 y12 w76 h26", "Delete")
        this.deleteButton.OnEvent("Click", ObjBindMethod(this, "DeletePreset"))
        this.pasteButton := cleanupGui.AddButton("x+12 yp w100 h26", "Paste input")
        this.pasteButton.OnEvent("Click", (*) => this.Paste())
        this.clearButton := cleanupGui.AddButton("x+8 yp w76 h26", "Clear")
        this.clearButton.OnEvent("Click", (*) => this.Clear())
        this.inputLabel := cleanupGui.AddText("x14 y52 w420", "Original input (unchanged)")
        this.outputLabel := cleanupGui.AddText("x468 y52 w420", "Cleaned output")
        this.input := cleanupGui.AddEdit("x14 y74 w440 h300 Multi WantTab +HScroll -Wrap Limit1000000 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"), inputText)
        this.output := cleanupGui.AddEdit("x468 y74 w440 h300 Multi WantTab +HScroll -Wrap ReadOnly Limit1000000 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
        this.input.OnEvent("Change", ObjBindMethod(this, "Invalidate"))
        this.splitLabel := cleanupGui.AddText("x14 y380 w90", "Input / output")
        this.splitControl := cleanupGui.AddSlider("x110 y375 w160 Range25-75 ToolTip", 50)
        this.splitControl.OnEvent("Change", (*) => this.Relayout())
        this.controls := Map()
        this.primaryOps := ["ansi", "blank", "trailing", "smart", "group", "smart_http",
            "structured", "stacks", "timings", "smart_retries", "smart_summary", "timestamps"]
        this.privacyOps := ["redact", "mask_paths", "mask_email", "mask_ip", "mask_mac", "mask_uuid"]
        this.advancedOps := ["exact_events", "blocks", "progress", "paths", "routine", "commands",
            "whitespace", "duplicates", "nonlatin", "corrections"]
        shortLabels := Map("ansi", "Remove terminal formatting", "blank", "Remove blank lines",
            "trailing", "Trim trailing spaces", "group", "Group similar events", "stacks", "Compact stack traces",
            "routine", "Summarize routine CI output", "structured", "Compact JSON logs", "redact", "Mask credentials",
            "commands", "Compact repeated commands", "paths", "Shorten repeated paths", "timestamps", "Remove timestamps",
            "blocks", "Collapse repeated blocks", "smart", "Smart log mode", "smart_http", "Aggregate HTTP requests",
            "smart_retries", "Group retry attempts", "smart_summary", "Include cleanup summary",
            "exact_events", "Group exact events", "timings", "Timing statistics",
            "progress", "Collapse progress updates", "whitespace", "Collapse whitespace (text)",
            "duplicates", "Remove duplicate lines (text)", "nonlatin", "Remove non-Latin letters (text)",
            "corrections", "Apply typo corrections (text)", "mask_paths", "Mask absolute paths",
            "mask_email", "Mask email addresses", "mask_ip", "Mask IP addresses", "mask_mac", "Mask MAC addresses", "mask_uuid", "Mask UUIDs")
        for opId in this.primaryOps {
            checkCtrl := cleanupGui.AddCheckbox("x14 y400 w280", shortLabels[opId])
            this.controls[opId] := checkCtrl
            checkCtrl.OnEvent("Click", ObjBindMethod(this, "OperationChanged", opId))
        }
        for opId in this.advancedOps {
            checkCtrl := cleanupGui.AddCheckbox("x14 y400 w280 Hidden", shortLabels[opId])
            this.controls[opId] := checkCtrl
            checkCtrl.OnEvent("Click", ObjBindMethod(this, "OperationChanged", opId))
        }
        this.privacyTitle := cleanupGui.AddText("x14 y400 w180", "Privacy masking (optional)")
        for opId in this.privacyOps {
            checkCtrl := cleanupGui.AddCheckbox("x14 y400 w280", shortLabels[opId])
            this.controls[opId] := checkCtrl
            checkCtrl.OnEvent("Click", ObjBindMethod(this, "OperationChanged", opId))
        }
        this.levelTitle := cleanupGui.AddText("x14 y400 w160", "Include log levels")
        this.allLevelsButton := cleanupGui.AddButton("x180 y400 w76 h23", "All")
        this.allLevelsButton.OnEvent("Click", (*) => this.ChooseLevels(true))
        this.issueLevelsButton := cleanupGui.AddButton("x264 y400 w92 h23", "Issues only")
        this.issueLevelsButton.OnEvent("Click", (*) => this.ChooseLevels(false))
        this.levelControls := Map()
        this.levelLabels := ["Trace", "Debug", "Info", "Log", "Warning", "Error", "Fatal", "Unknown"]
        for idx, severityKey in UA_TC_LevelNames() {
            levelCtrl := cleanupGui.AddCheckbox("x14 y420 w108", this.levelLabels[idx])
            this.levelControls[severityKey] := levelCtrl
            levelCtrl.OnEvent("Click", ObjBindMethod(this, "OptionChanged"))
        }
        this.optionsTitle := cleanupGui.AddText("x14 y450 w180", "Cleanup options")
        this.advancedButton := cleanupGui.AddButton("x220 y445 w130 h23", "Advanced options")
        this.advancedButton.OnEvent("Click", (*) => this.ToggleAdvanced())
        this.cleanButton := cleanupGui.AddButton("x14 y596 w110 h30", "Preview")
        this.cleanButton.OnEvent("Click", ObjBindMethod(this, "Preview"))
        this.copyButton := cleanupGui.AddButton("x132 y596 w110 h30 Default", "Copy")
        this.copyButton.OnEvent("Click", ObjBindMethod(this, "Copy"))
        this.moreButton := cleanupGui.AddButton("x250 y596 w110 h30", "More actions")
        this.moreButton.OnEvent("Click", (*) => this.ToggleMore())
        this.applyButton := cleanupGui.AddButton("x368 y596 w132 h30", "Apply to note")
        this.applyButton.OnEvent("Click", ObjBindMethod(this, "Apply"))
        this.applyButton.Visible := IsObject(noteApply)
        this.aiButton := cleanupGui.AddButton("x508 y596 w116 h30", "AI refine")
        this.aiButton.OnEvent("Click", ObjBindMethod(this, "RefineAI"))
        this.spellButton := cleanupGui.AddButton("x14 y630 w132 h26 Hidden", "Check spelling")
        this.spellButton.OnEvent("Click", ObjBindMethod(this, "Spell"))
        this.sourceLang := cleanupGui.AddDropDownList("x154 y630 w155 Choose1 Hidden",
            ["Chinese (Simplified)", "Japanese", "Korean", "Arabic", "Urdu", "Russian", "Ukrainian", "Hindi"])
        this.translateButton := cleanupGui.AddButton("x317 y630 w145 h26 Hidden", "Translate to English")
        this.translateButton.OnEvent("Click", ObjBindMethod(this, "Translate"))
        this.cancelButton := cleanupGui.AddButton("x470 y630 w100 h26 Hidden", "Cancel request")
        this.cancelButton.OnEvent("Click", (*) => (this.cancelRequested := true))
        this.stats := cleanupGui.AddText("x14 y665 w894 h22", "")
        this.status := cleanupGui.AddText("x14 y687 w894 h40", "")
        cleanupGui.OnEvent("Close", ObjBindMethod(this, "Close"))
        cleanupGui.OnEvent("Escape", ObjBindMethod(this, "Close"))
        cleanupGui.OnEvent("Size", ObjBindMethod(this, "Resize"))
        this.RefreshPresets("Smart Log Cleanup")
        this.PresetChanged()
        if this.presetLoadError != ""
            this.status.Text := this.presetLoadError
        cleanupGui.Show("w922 h810")
        Theme.ApplyControls(cleanupGui)
    }

    RefreshPresets(selectedName) {
        this.presetNames := UA_TC_PresetNames()
        for presetName, rawOptions in this.savedPresets {
            if Type(presetName) != "String" || !(rawOptions is Map)
                continue
            try UA_TC_ValidatePresetName(presetName)
            catch
                continue
            this.presetNames.Push(presetName)
        }
        this.preset.Delete()
        this.preset.Add(this.presetNames)
        this.SelectPreset(selectedName)
    }

    SelectPreset(presetName) {
        for idx, candidateName in this.presetNames {
            if candidateName = presetName {
                this.preset.Choose(idx)
                return
            }
        }
        this.preset.Choose(1)
    }

    ReadOptions() {
        selectedOptions := Map(), severitySelection := Map(), filtering := false
        for opId, checkCtrl in this.controls
            selectedOptions[opId] := !!checkCtrl.Value
        for severityKey, levelCtrl in this.levelControls {
            severitySelection[severityKey] := !!levelCtrl.Value
            if !levelCtrl.Value
                filtering := true
        }
        selectedOptions["errors"] := filtering
        selectedOptions["levels"] := severitySelection
        return selectedOptions
    }

    SavePreset(*) {
        if this.busy || !this.presetsWritable
            return
        this.win.Opt("+OwnDialogs")
        currentName := this.savedPresets.Has(this.preset.Text) ? this.preset.Text : ""
        nameResult := InputBox("Name this cleanup preset. Only options and log levels are saved.",
            "Save Text Cleanup preset", "w400 h140", currentName)
        if nameResult.Result != "OK"
            return
        presetName := Trim(nameResult.Value)
        try {
            UA_TC_ValidatePresetName(presetName)
            if this.savedPresets.Has(presetName)
                && MsgBox("Replace the existing saved preset?", "Save preset", "YesNo Icon?") != "Yes"
                return
            nextPresets := this.savedPresets.Clone()
            nextPresets[presetName] := this.ReadOptions()
            UA_TC_StorePresets(nextPresets)
            this.savedPresets := nextPresets
            this.RefreshPresets(presetName)
            this.UpdateButtons()
            this.status.Text := "Preset saved: " presetName
        } catch as presetErr
            this.status.Text := "Could not save preset: " presetErr.Message
    }

    DeletePreset(*) {
        if this.busy || !this.presetsWritable || !this.savedPresets.Has(this.preset.Text)
            return
        this.win.Opt("+OwnDialogs")
        presetName := this.preset.Text
        if MsgBox("Delete saved preset " presetName "?", "Delete preset", "YesNo Icon?") != "Yes"
            return
        try {
            nextPresets := this.savedPresets.Clone()
            nextPresets.Delete(presetName)
            UA_TC_StorePresets(nextPresets)
            this.savedPresets := nextPresets
            this.RefreshPresets("Custom")
            this.UpdateButtons()
            this.status.Text := "Preset deleted. Current cleanup options are unchanged."
        } catch as presetErr
            this.status.Text := "Could not delete preset: " presetErr.Message
    }

    PresetChanged(*) {
        try {
            selectedOptions := this.savedPresets.Has(this.preset.Text)
                ? UA_TC_SanitizePreset(this.savedPresets[this.preset.Text]) : UA_TC_OptionsForPreset(this.preset.Text)
            for opId, checkCtrl in this.controls
                checkCtrl.Value := selectedOptions.Get(opId, false)
            severitySelection := selectedOptions["levels"]
            for severityKey, levelCtrl in this.levelControls
                levelCtrl.Value := severitySelection.Get(severityKey, false)
            this.Invalidate()
        } catch as presetErr {
            this.Invalidate()
            this.status.Text := "Could not load preset: " presetErr.Message
        }
    }

    ChooseLevels(keepAll) {
        severitySelection := keepAll ? UA_TC_AllLevels() : UA_TC_DefaultLevels()
        for severityKey, levelCtrl in this.levelControls
            levelCtrl.Value := severitySelection.Get(severityKey, false)
        this.OptionChanged()
    }

    OperationChanged(opId, *) {
        if InStr("|smart_http|smart_retries|smart_summary|", "|" opId "|") && this.controls[opId].Value
            this.controls["smart"].Value := true
        if opId = "smart" && !this.controls["smart"].Value
            for smartOp in ["smart_http", "smart_retries", "smart_summary"]
                this.controls[smartOp].Value := false
        if opId = "group" && this.controls["group"].Value
            this.controls["exact_events"].Value := false
        if opId = "exact_events" && this.controls["exact_events"].Value
            this.controls["group"].Value := false
        if opId = "mask_paths" && this.controls["mask_paths"].Value
            this.controls["paths"].Value := false
        if opId = "paths" && this.controls["paths"].Value
            this.controls["mask_paths"].Value := false
        this.OptionChanged()
    }

    OptionChanged(*) {
        this.SelectPreset("Custom")
        this.Invalidate()
    }

    ToggleAdvanced() {
        this.advanced := !this.advanced
        this.advancedButton.Text := this.advanced ? "Hide advanced" : "Advanced options"
        this.Relayout()
    }

    ToggleMore() {
        if this.busy
            return
        this.moreVisible := !this.moreVisible
        this.Relayout()
    }

    Relayout() {
        this.win.GetClientPos(, , &clientW, &clientH)
        this.Resize(this.win, 0, clientW, clientH)
    }

    Resize(guiObj, minMax, clientW, clientH) {
        if minMax = -1 || !this.HasOwnProp("stats")
            return
        if clientW < 500 || clientH < 400
            return
        usableW := clientW - 28
        leftW := Round((usableW - 14) * this.splitControl.Value / 100)
        rightX := 28 + leftW, rightW := usableW - 14 - leftW
        primaryRows := Ceil(this.primaryOps.Length / 3)
        advancedRows := Ceil(this.advancedOps.Length / 3)
        privacyRows := Ceil(this.privacyOps.Length / 3)
        optionsRows := primaryRows + privacyRows + (this.advanced ? advancedRows : 0)
        lowerHeight := 65 + 24 * optionsRows + 30 + 32 + 23 + (this.moreVisible ? 34 : 0) + 66
        editHeight := Max(105, clientH - 74 - lowerHeight - 30)
        this.inputLabel.Move(14, 52, leftW), this.outputLabel.Move(rightX, 52, rightW)
        this.input.Move(14, 74, leftW, editHeight), this.output.Move(rightX, 74, rightW, editHeight)
        layoutY := 74 + editHeight + 5
        this.splitLabel.Move(14, layoutY + 4), this.splitControl.Move(110, layoutY, 160)
        layoutY += 28
        this.levelTitle.Move(14, layoutY + 4)
        this.allLevelsButton.Move(180, layoutY), this.issueLevelsButton.Move(264, layoutY)
        layoutY += 27
        levelWidth := Floor(usableW / 8)
        for idx, severityKey in UA_TC_LevelNames()
            this.levelControls[severityKey].Move(14 + (idx - 1) * levelWidth, layoutY, levelWidth - 2)
        layoutY += 24
        this.optionsTitle.Move(14, layoutY + 3)
        this.advancedButton.Move(220, layoutY)
        layoutY += 27
        columnWidth := Floor(usableW / 3)
        for idx, opId in this.primaryOps
            this.controls[opId].Move(14 + Mod(idx - 1, 3) * columnWidth, layoutY + Floor((idx - 1) / 3) * 24, columnWidth - 6)
        layoutY += primaryRows * 24
        for idx, opId in this.advancedOps {
            this.controls[opId].Visible := this.advanced
            if this.advanced
                this.controls[opId].Move(14 + Mod(idx - 1, 3) * columnWidth, layoutY + Floor((idx - 1) / 3) * 24, columnWidth - 6)
        }
        if this.advanced
            layoutY += advancedRows * 24
        this.privacyTitle.Move(14, layoutY + 3)
        layoutY += 23
        for idx, opId in this.privacyOps
            this.controls[opId].Move(14 + Mod(idx - 1, 3) * columnWidth, layoutY + Floor((idx - 1) / 3) * 24, columnWidth - 6)
        layoutY += privacyRows * 24
        layoutY += 5
        this.cleanButton.Move(14, layoutY), this.copyButton.Move(132, layoutY)
        this.moreButton.Move(250, layoutY)
        this.applyButton.Move(368, layoutY)
        this.aiButton.Move(508, layoutY)
        layoutY += 36
        for actionCtrl in [this.spellButton, this.sourceLang, this.translateButton]
            actionCtrl.Visible := this.moreVisible
        this.cancelButton.Visible := this.moreVisible && this.busy && !this.aiRunning
        if this.moreVisible {
            this.spellButton.Move(14, layoutY), this.sourceLang.Move(154, layoutY)
            this.translateButton.Move(317, layoutY), this.cancelButton.Move(470, layoutY)
            layoutY += 34
        }
        this.stats.Move(14, layoutY, usableW)
        this.status.Move(14, layoutY + 23, usableW, 44)
    }

    Invalidate(*) {
        this.ResetPreview()
        if !this.busy && this.input.Value != "" {
            this.status.Text := "Updating preview..."
            ; A single bound one-shot timer is reset on each edit or option change.
            SetTimer(this.previewTimer, -350)
        }
    }

    ResetPreview() {
        SetTimer(this.previewTimer, 0)
        this.outputReady := false
        this.output.Value := ""
        this.stats.Text := "Input: " StrLen(this.input.Value) " characters"
        for idx, severityKey in UA_TC_LevelNames()
            this.levelControls[severityKey].Text := this.levelLabels[idx]
        this.status.Text := this.input.Value = "" ? "Paste or type text to begin." : ""
        this.UpdateButtons()
    }

    UpdateButtons() {
        this.cleanButton.Enabled := !this.busy && this.input.Value != ""
        ; Copy can flush a pending preview, but cannot copy stale output.
        this.copyButton.Enabled := !this.busy && this.input.Value != ""
        this.spellButton.Enabled := this.outputReady && !this.busy && UA_ModuleEnabled("Text Actions")
        this.applyButton.Enabled := this.outputReady && !this.busy && IsObject(this.noteApply)
        this.translateButton.Enabled := this.outputReady && !this.busy
        this.aiButton.Visible := this.aiRunning || UA_ModuleEnabled("Local AI")
        this.aiButton.Text := this.aiRunning ? "Cancel AI" : "AI refine"
        this.aiButton.Enabled := this.aiRunning || (!this.busy && this.input.Value != "")
        this.cancelButton.Visible := this.busy && this.moreVisible && !this.aiRunning
        this.preset.Enabled := !this.busy
        this.saveButton.Enabled := !this.busy && this.presetsWritable
        this.deleteButton.Enabled := !this.busy && this.presetsWritable && this.savedPresets.Has(this.preset.Text)
        this.sourceLang.Enabled := !this.busy
        this.input.Enabled := !this.busy
        this.pasteButton.Enabled := !this.busy
        this.clearButton.Enabled := !this.busy
        this.moreButton.Enabled := !this.busy
        selectedOptions := this.ReadOptions()
        logSafe := selectedOptions["errors"]
        for logOp in ["smart", "group", "exact_events", "structured", "routine", "stacks", "commands", "blocks", "progress"] {
            if selectedOptions.Get(logOp, false)
                logSafe := true
        }
        if this.controls["mask_paths"].Value
            this.controls["paths"].Value := false
        smartMode := !!this.controls["smart"].Value
        for opId, checkCtrl in this.controls {
            textOnly := InStr("|whitespace|duplicates|nonlatin|corrections|", "|" opId "|") != 0
            smartManaged := smartMode && InStr("|exact_events|routine|commands|blocks|progress|timestamps|paths|blank|", "|" opId "|")
            if (logSafe && textOnly) || smartManaged
                checkCtrl.Value := false
            checkCtrl.Enabled := !this.busy && !(logSafe && textOnly) && !smartManaged
        }
        for severityKey, levelCtrl in this.levelControls {
            if smartMode
                levelCtrl.Value := true
            levelCtrl.Enabled := !this.busy && !smartMode
        }
        this.allLevelsButton.Enabled := !this.busy && !smartMode
        this.issueLevelsButton.Enabled := !this.busy && !smartMode
    }

    Paste(*) {
        if this.busy
            return
        this.input.Value := A_Clipboard
        this.Invalidate()
    }

    Clear(*) {
        if this.busy
            return
        this.input.Value := ""
        this.Invalidate()
    }

    Preview(*) {
        ; Do not allow a queued UI event to replace input or destroy controls
        ; while a synchronous cleanup is committing its output.
        previousCritical := A_IsCritical
        Critical("On")
        try {
            SetTimer(this.previewTimer, 0)
            if this.busy
                return
            if this.input.Value = "" {
                this.ResetPreview()
                return
            }
            selectedOptions := this.ReadOptions()
            report := UA_TC_Clean(this.input.Value, selectedOptions)
            if report.Has("levelCounts") {
                for idx, severityKey in UA_TC_LevelNames()
                    this.levelControls[severityKey].Text := this.levelLabels[idx] " (" report["levelCounts"].Get(severityKey, 0) ")"
            }
            this.output.Value := report["text"]
            this.outputReady := true
            removedByLevel := ""
            for severityKey, removedCount in report.Get("filteredLevels", Map())
                removedByLevel .= (removedByLevel = "" ? "" : ", ") severityKey ": " removedCount
            filterSummary := report["filtered"] " filtered events" (removedByLevel != "" ? " (" removedByLevel ")" : "")
            if report.Has("smartRecords") {
                this.Summary(report["smartRecords"] " records; " report["repeated"] " repeated records grouped; "
                    . report["httpRecords"] " HTTP records / " report["httpGroups"] " repeated groups; " report["protected"] " protected lifecycle records; "
                    . report["stacks"] " stack references; " report["redacted"] " secrets redacted; "
                    . report["masked"] " identifiers masked; no records filtered.")
                return
            }
            this.Summary(report["repeated"] " events, " report.Get("blocks", 0) " blocks grouped; "
                . report.Get("stacks", 0) " stacks shared; " report.Get("progress", 0) " progress updates, "
                . filterSummary ", " report["removed"] " lines removed; " report["paths"] " path aliases; "
                . report.Get("routine", 0) " routine records compacted; " report.Get("commands", 0) " command aliases; "
                . report.Get("masked", 0) " identifiers masked.")
        } catch as cleanupErr {
            ; A failed preview must not schedule itself again.
            this.ResetPreview()
            this.status.Text := cleanupErr.Message
        } finally {
            try this.UpdateButtons()
            finally Critical(previousCritical)
        }
    }

    Summary(message) {
        inputCount := StrLen(this.input.Value), outputCount := StrLen(this.output.Value)
        savedPercent := inputCount ? Round((inputCount - outputCount) * 100 / inputCount, 1) : 0
        this.stats.Text := inputCount " → " outputCount " chars  |  " savedPercent "% reduction  |  ~"
            . Ceil(inputCount / 4) " → " Ceil(outputCount / 4) " tokens (estimate)"
        this.status.Text := message " Review before sharing."
    }

    Copy(*) {
        if this.busy || this.input.Value = ""
            return
        ; Preserve spelling/translation edits to an already-current result.
        ; If the debounce has not fired, clean immediately before copying.
        if !this.outputReady
            this.Preview()
        if this.outputReady && !this.busy {
            A_Clipboard := this.output.Value
            this.status.Text := "Copied. " this.status.Text
        }
    }

    Spell(*) {
        if !this.outputReady || this.busy
            return
        originalOutput := this.output.Value
        UA_SC_ShowText(originalOutput, this.win.Hwnd, ObjBindMethod(this, "ApplySpell", originalOutput))
    }

    ApplySpell(originalOutput, correctedOutput) {
        if !this.outputReady || this.output.Value !== originalOutput || this.busy
            throw Error("Cleanup output changed. Run spelling review again.")
        this.output.Value := correctedOutput
        this.Summary("Reviewed spelling applied to output only.")
    }

    RefineAI(*) {
        if this.aiRunning {
            this.CancelAI()
            return
        }
        if this.busy
            return
        if !this.outputReady
            this.Preview()
        if !this.outputReady || Trim(this.output.Value) = ""
            return
        originalOutput := this.output.Value
        this.aiRunning := true, this.busy := true, this.aiJob := ""
        this.UpdateButtons()
        this.status.Text := "Refining the cleaned preview using your configured local model..."
        try {
            jobId := UA_AI_RefineText(originalOutput, ObjBindMethod(this, "AIComplete", originalOutput))
            ; A validation/start error can complete synchronously before a job ID exists.
            if this.aiRunning {
                if jobId
                    this.aiJob := jobId
                else
                    this.AIComplete(originalOutput, Map("ok", false, "error", "Local AI request could not start."))
            }
        } catch as refineErr {
            if this.aiRunning
                this.AIComplete(originalOutput, Map("ok", false, "error", refineErr.Message))
        }
    }

    CancelAI(*) {
        if this.aiRunning && this.aiJob != ""
            UA_AI_CancelJob(this.aiJob, "AI refinement canceled.")
    }

    AIComplete(originalOutput, result) {
        if !this.aiRunning
            return
        this.aiRunning := false, this.aiJob := "", this.busy := false
        try {
            if !this.outputReady || this.output.Value !== originalOutput
                throw Error("The preview changed during inference. AI output was discarded.")
            refined := UA_TC_AIRefinedOutput(result)
            this.output.Value := refined
            this.Summary("AI-refined preview only; original input unchanged. Check that diagnostic details and facts are preserved.")
        } catch as refineErr {
            this.status.Text := "AI refinement not applied: " refineErr.Message
        } finally {
            this.UpdateButtons()
        }
    }

    Translate(*) {
        if this.busy || !this.outputReady || this.output.Value = ""
            return
        if MsgBox("MyMemory will receive the selected source-script phrases from the cleaned output. Do not send confidential text. Translations are not stored in the filename cache. Continue?",
            "Translate text", "YesNo Icon!") != "Yes"
            return
        this.busy := true, this.cancelRequested := false
        this.UpdateButtons()
        this.status.Text := "Translating matching phrases. Other applications remain available."
        try {
            sourceLanguage := ["zh-CN", "ja", "ko", "ar", "ur", "ru", "uk", "hi"][this.sourceLang.Value]
            translated := UA_TC_Translate(this.output.Value, sourceLanguage, UA_SR_RequestTranslation, ObjBindMethod(this, "Tick"))
            this.output.Value := translated
            this.Summary("Translation complete (matching script only).")
        } catch as translateErr
            this.status.Text := "Translation not applied: " translateErr.Message
        finally {
            this.busy := false
            this.UpdateButtons()
        }
    }

    Tick(*) {
        if this.cancelRequested
            throw Error("Translation canceled.")
        Sleep(10)
    }

    Apply(*) {
        if !this.outputReady || this.busy || !IsObject(this.noteApply)
            return
        try {
            this.noteApply.Call(this.output.Value)
            this.noteApply := 0
            this.Summary("Result applied to the original note.")
            this.UpdateButtons()
        } catch as applyErr
            this.status.Text := applyErr.Message
    }

    Close(*) {
        global UA_TC_Window, UA_SC_SourceHwnd
        if this.busy {
            if this.aiRunning {
                this.CancelAI()
                return true
            }
            this.cancelRequested := true
            this.status.Text := "Canceling translation. Close again after cancellation."
            return true
        }
        SetTimer(this.previewTimer, 0)
        if UA_SC_SourceHwnd = this.win.Hwnd
            UA_SC_Close()
        UA_TC_Window := 0
        this.win.Destroy()
        return true
    }
}
