; Action Chains: reusable sequential workflows built from Unified Assist actions.
; Saved chains are ordinary catalog actions (one action per chain) and reuse the
; existing module manager, action engine, provider cache and settings registry.
; Each step is either an existing catalog action or custom AutoHotkey code, which
; is how a chain reaches capabilities no built-in action provides.

global UA_Chain_Chains := Map()
global UA_Chain_LoadError := ""
global UA_Chain_ActiveRuns := []
global UA_Chain_NotifyCallback := 0

UA_Chain_MaxSteps() => 64
UA_Chain_MaxDelayMs() => 60000
UA_Chain_MaxChains() => 200
UA_Chain_MaxDepth() => 8
UA_Chain_MaxCodeChars() => 16000
UA_Chain_MaxTitleChars() => 80
UA_Chain_MaxAhkTimeoutMs() => 600000
UA_Chain_MinAhkTimeoutMs() => 100
UA_Chain_DefaultAhkTimeoutMs() => 30000

UA_Chain_ConfigPath() => UA_GetConfigPath("ActionChains.json")

UA_Chain_NewId() {
    global UA_Chain_Chains
    id := "action_chain_" A_Now "_" A_TickCount
    while UA_Chain_Chains.Has(id)
        id .= "_x"
    return id
}

UA_Chain_NewStepId() {
    return "step_" A_TickCount "_" Random(1000, 9999)
}

UA_Chain_Clone(value) {
    if value is Array {
        result := []
        for child in value
            result.Push(UA_Chain_Clone(child))
        return result
    }
    if value is Map {
        result := Map()
        for key, child in value
            result[key] := UA_Chain_Clone(child)
        return result
    }
    return value
}

UA_Chain_StepKind(step) => StrLower(Trim(String(step.Get("kind", "action")))) = "ahk" ? "ahk" : "action"

UA_Chain_StepLabel(step) {
    if UA_Chain_StepKind(step) = "ahk" {
        title := Trim(String(step.Get("title", "")))
        return "AHK: " (title != "" ? title : "Custom code")
    }
    return UA_Chain_ActionLabel(step.Get("action", ""))
}

; Action label lookup lives here so the executor and the editor share one rule.
UA_Chain_ActionLabel(key) {
    try {
        action := UA_Action_Get(key)
        if IsObject(action)
            return action.name
    } catch {
    }
    return key
}

UA_Chain_NormalizeStep(item) {
    if !(item is Map)
        throw Error("Invalid action chain step.")
    stepId := item.Get("id", "")
    if !(stepId is String)
        stepId := ""
    stepId := Trim(stepId)
    if !RegExMatch(stepId, "^step_[a-z0-9_]+$")
        throw Error("Invalid action chain step identity.")
    kind := item.Get("kind", "action")
    if !(kind is String)
        kind := ""
    kind := StrLower(Trim(kind))
    if kind = ""
        kind := "action"
    if kind != "action" && kind != "ahk"
        throw Error("Action chain step kind must be action or ahk.")
    delayMs := item.Get("delayMs", 0)
    if Type(delayMs) != "Integer" || delayMs < 0 || delayMs > UA_Chain_MaxDelayMs()
        throw Error("Step delay must be between 0 and " UA_Chain_MaxDelayMs() " milliseconds.")
    common := Map("id", stepId, "kind", kind, "enabled", !!item.Get("enabled", true),
        "delayMs", delayMs, "outputToNext", !!item.Get("outputToNext", false))
    if kind = "ahk" {
        code := item.Get("code", "")
        if !(code is String)
            code := ""
        ; Tab, newline and carriage return are allowed; other control characters
        ; (including NUL) cannot appear in generated AutoHotkey source.
        if RegExMatch(code, "[\x00-\x08\x0B\x0C\x0E-\x1F]")
            throw Error("Custom AutoHotkey code cannot contain control characters (step " stepId ").")
        if Trim(code) = ""
            throw Error("Enter AutoHotkey code for custom step " stepId ".")
        if StrLen(code) > UA_Chain_MaxCodeChars()
            throw Error("Custom AutoHotkey code must be up to " UA_Chain_MaxCodeChars()
                " characters (step " stepId ").")
        title := item.Get("title", "")
        if !(title is String)
            title := ""
        title := Trim(title)
        if title = "" || StrLen(title) > UA_Chain_MaxTitleChars() || RegExMatch(title, "[\x00-\x1F]")
            throw Error("Enter a custom step name of 1-" UA_Chain_MaxTitleChars() " characters.")
        timeoutMs := item.Get("timeoutMs", UA_Chain_DefaultAhkTimeoutMs())
        if Type(timeoutMs) != "Integer" || timeoutMs < UA_Chain_MinAhkTimeoutMs()
            || timeoutMs > UA_Chain_MaxAhkTimeoutMs()
            throw Error("Custom step timeout must be between " UA_Chain_MinAhkTimeoutMs() " and "
                UA_Chain_MaxAhkTimeoutMs() " milliseconds.")
        common["action"] := ""
        common["title"] := title
        common["code"] := code
        common["timeoutMs"] := timeoutMs
        return common
    }
    action := item.Get("action", "")
    if !(action is String)
        action := ""
    action := Trim(action)
    if action = "" || StrLen(action) > 200 || RegExMatch(action, "[\x00-\x1F\s]")
        throw Error("Select an action for each chain step.")
    common["action"] := action
    common["title"] := ""
    common["code"] := ""
    common["timeoutMs"] := 0
    return common
}

UA_Chain_Normalize(item) {
    if !(item is Map)
        throw Error("Invalid action chain entry.")
    id := item.Get("id", "")
    if !(id is String)
        id := ""
    id := Trim(id)
    if !RegExMatch(id, "^action_chain_[a-z0-9_]+$") || id = "action_chain_stop"
        throw Error("Invalid action chain identity.")
    name := item.Get("name", "")
    if !(name is String)
        name := ""
    name := Trim(name)
    if name = "" || StrLen(name) > 80 || RegExMatch(name, "[\x00-\x1F]")
        throw Error("Enter a chain name of 1-80 characters.")
    description := item.Get("description", "")
    if !(description is String)
        description := ""
    description := Trim(description)
    if StrLen(description) > 500 || RegExMatch(description, "[\x00-\x08\x0B\x0C\x0E-\x1F]")
        throw Error("Chain description must be up to 500 characters.")
    steps := item.Get("steps", [])
    if !(steps is Array) || steps.Length > UA_Chain_MaxSteps()
        throw Error("A chain can contain at most " UA_Chain_MaxSteps() " steps.")
    normalizedSteps := [], seenSteps := Map()
    for original in steps {
        step := UA_Chain_NormalizeStep(original)
        if seenSteps.Has(step["id"])
            throw Error("Duplicate step identity in chain: " step["id"])
        seenSteps[step["id"]] := true
        normalizedSteps.Push(step)
    }
    return Map("id", id, "name", name, "description", description,
        "enabled", !!item.Get("enabled", true),
        "stopOnError", !!item.Get("stopOnError", true),
        "steps", normalizedSteps)
}

UA_Chain_Init() {
    global UA_Chain_Chains, UA_Chain_LoadError, UA_Chain_ActiveRuns
    UA_Chain_Chains := Map()
    UA_Chain_LoadError := ""
    UA_Chain_ActiveRuns := []
    config := UA_Chain_ConfigPath()
    if FileExist(config) {
        try {
            data := Json.parse(FileRead(config, "UTF-8"), false, true)
            version := data is Map ? data.Get("version", 0) : 0
            if !(data is Map) || !InStr("|1|2|", "|" version "|") || !(data.Get("chains", 0) is Array)
                throw Error("Unsupported Action Chains configuration.")
            loaded := Map()
            for item in data["chains"] {
                normalized := UA_Chain_Normalize(item)
                if loaded.Has(normalized["id"])
                    throw Error("Duplicate action chain: " normalized["id"])
                if loaded.Count >= UA_Chain_MaxChains()
                    throw Error("Action Chains cannot contain more than " UA_Chain_MaxChains() " chains.")
                loaded[normalized["id"]] := normalized
            }
            UA_Chain_Chains := loaded
        } catch as err {
            UA_Chain_LoadError := err.Message
            UA_Diag_Record("Action Chains", "Read configuration", err)
        }
    }
    UA_Chain_MapActions()
}

UA_Chain_Has(key) {
    global UA_Chain_Chains
    return UA_Chain_Chains.Has(key)
}

UA_Chain_EntryEnabled(key) {
    global UA_Chain_Chains
    return UA_Chain_Chains.Has(key) && UA_Chain_Chains[key]["enabled"]
}

UA_Chain_ChainCount() {
    global UA_Chain_Chains
    return UA_Chain_Chains.Count
}

UA_Chain_WriteConfig(chains) {
    if !(chains is Map)
        throw Error("Action Chains configuration must be a collection of chains.")
    if chains.Count > UA_Chain_MaxChains()
        throw Error("Action Chains cannot contain more than " UA_Chain_MaxChains() " chains.")
    normalized := Map(), items := []
    for key, original in chains {
        entry := UA_Chain_Normalize(original)
        if normalized.Has(entry["id"])
            throw Error("Duplicate action chain: " entry["id"])
        normalized[entry["id"]] := entry
        items.Push(entry)
    }
    UA_Config_Write(UA_Chain_ConfigPath(), Map("version", 2, "chains", items))
    return normalized
}

UA_Chain_MapActions() {
    global UA_Chain_Chains, UA_MM_ActionModules
    if IsSet(UA_MM_ActionModules) {
        stale := []
        for key, moduleName in UA_MM_ActionModules {
            if moduleName = "Action Chains" && key != "action_chains_settings" && !UA_Chain_Chains.Has(key)
                stale.Push(key)
        }
        for key in stale
            UA_MM_ActionModules.Delete(key)
    }
    UA_MM_MapActions("Action Chains", "action_chains_settings")
    for id, chain in UA_Chain_Chains
        UA_MM_MapActions("Action Chains", id)
}

UA_Chain_AppendActions(actionList) {
    global UA_Chain_Chains
    for id, chain in UA_Chain_Chains
        actionList.Push({key: id, name: "Action Chain: " chain["name"], shortcut: "", context: "global"})
    actionList.Push({key: "action_chains_settings", name: "Configure Action Chains", shortcut: "", context: "global"})
}

UA_Chain_ExecuteBound(id, *) => UA_ExecuteAction(id)

UA_Chain_RegisterShortcuts() {
    global UA_Chain_Chains
    for id, chain in UA_Chain_Chains
        UA_Settings_Add(id, "Action Chains", chain["name"], "", "Global", UA_Chain_ExecuteBound.Bind(id), "$")
}

; Keep the shared shortcut registry authoritative when chains are added or
; removed after settings have loaded. Existing user-assigned chain shortcuts
; are validated and conflicts are disabled rather than overwriting another key.
UA_Chain_SyncShortcuts() {
    global UA_Settings_Bindings, UA_Settings_Ready, UA_MM_ActionModules
    if !UA_Settings_Ready
        return
    index := UA_Settings_Bindings.Length
    while index >= 1 {
        binding := UA_Settings_Bindings[index]
        id := binding["Id"]
        if binding["Module"] = "Action Chains" && id != "action_chain_stop"
            && id != "action_chains_settings" && !UA_Chain_Has(id) {
            try UA_Settings_Register(binding, "")
            UA_Settings_Bindings.RemoveAt(index)
            if IsSet(UA_MM_ActionModules) && UA_MM_ActionModules.Has(id)
                && UA_MM_ActionModules[id] = "Action Chains"
                UA_MM_ActionModules.Delete(id)
        }
        index--
    }
    for id, chain in UA_Chain_Chains {
        binding := UA_Chord_FindBinding(id)
        if IsObject(binding) {
            binding["Label"] := chain["name"]
            continue
        }
        UA_Settings_Add(id, "Action Chains", chain["name"], "", "Global", UA_Chain_ExecuteBound.Bind(id), "$")
        binding := UA_Settings_Bindings[UA_Settings_Bindings.Length]
        try {
            binding["Key"] := UA_Settings_Parse(binding["Key"])
            if binding["Key"] != "" {
                if UA_Settings_FindConflicts(Map(), UA_Settings_States()).Length
                    throw Error("Action chain shortcut conflicts with an existing action.")
                UA_Settings_Register(binding, binding["Key"])
            }
        } catch as err {
            binding["Key"] := ""
            UA_Diag_Record("Action Chains", "Register chain shortcut", err)
        }
    }
}

UA_Chain_InvalidateConsumers() {
    global UA_AP_SourceCache
    try UA_Provider_Invalidate()
    catch as err
        UA_Diag_Record("Action Chains", "Invalidate provider cache", err)
    try UA_AP_SourceCache := Map()
    catch as err
        UA_Diag_Record("Action Chains", "Invalidate Action Palette cache", err)
}

UA_Chain_Commit(chains) {
    global UA_Chain_Chains, UA_Chain_LoadError
    if UA_Chain_LoadError != ""
        throw Error("Repair ActionChains.json before saving: " UA_Chain_LoadError)
    normalized := UA_Chain_WriteConfig(chains)
    UA_Chain_Chains := normalized
    UA_Chain_MapActions()
    UA_Chain_SyncShortcuts()
    UA_Chain_InvalidateConsumers()
}

UA_Chain_CloneChains() {
    global UA_Chain_Chains
    return UA_Chain_Clone(UA_Chain_Chains)
}

; ---------------------------------------------------------------------------
; Execution engine

UA_Chain_Notify(message, duration := 2500) {
    global UA_Chain_NotifyCallback
    if IsObject(UA_Chain_NotifyCallback) {
        UA_Chain_NotifyCallback.Call(message)
        return false
    }
    ToolTip(message)
    SetTimer(() => ToolTip(), -duration)
    return false
}

UA_Chain_ClipboardSequence() => DllCall("User32\GetClipboardSequenceNumber", "UInt")

UA_Chain_ReadClipboardText() {
    ; Explorer file copies are not text output.
    if DllCall("User32\IsClipboardFormatAvailable", "UInt", 15, "Int")
        return ""
    if !DllCall("User32\IsClipboardFormatAvailable", "UInt", 13, "Int")
        && !DllCall("User32\IsClipboardFormatAvailable", "UInt", 1, "Int")
        return ""
    return A_Clipboard
}

; Only actions with a well-defined clipboard-text input participate in
; output-to-next handoff. Clipboard cleanup presets and text-consuming helpers
; receive the previous step's captured clipboard text. Custom AutoHotkey code
; can always read the clipboard itself, so it is treated as a compatible input.
UA_Chain_AcceptsOutput(step) {
    if UA_Chain_StepKind(step) = "ahk"
        return true
    actionKey := step.Get("action", "")
    if actionKey = "clipboard_append" || actionKey = "paste_as_file_desktop"
        return true
    try {
        if UA_TC_IsPresetAction(actionKey)
            return true
    } catch {
    }
    return false
}

; ---------------------------------------------------------------------------
; Custom AutoHotkey steps
;
; AutoHotkey v2 has no runtime evaluation, so custom code runs in a separate
; hidden AutoHotkey process. The generated script wraps the user's code in a
; function inside a try/catch, which gives a reliable failure channel (a sidecar
; message file plus the process exit code) and guarantees that the child always
; terminates: a plain Exit only ends its thread and would leave the process
; resident, while ExitApp ends it even when the code registered hotkeys.

UA_Chain_AhkAvailable() {
    return A_AhkPath != "" && !!FileExist(A_AhkPath) && !DirExist(A_AhkPath)
}

; Windows argv quoting, kept local so Action Chains stays independent of the
; Floater file-action helpers.
UA_Chain_Quote(value) {
    text := String(value)
    result := Chr(34), slashes := 0
    Loop Parse, text {
        char := A_LoopField
        if char = "\" {
            slashes++
            continue
        }
        if char = Chr(34) {
            Loop slashes * 2 + 1
                result .= "\"
            result .= Chr(34)
        } else {
            Loop slashes
                result .= "\"
            result .= char
        }
        slashes := 0
    }
    Loop slashes * 2
        result .= "\"
    return result Chr(34)
}

; Builds an AutoHotkey v2 string literal. Backticks are escaped first so the
; escape sequences inserted afterwards cannot be re-escaped.
UA_Chain_AhkString(value) {
    text := StrReplace(String(value), Chr(96), Chr(96) Chr(96))
    text := StrReplace(text, Chr(34), Chr(34) Chr(34))
    text := StrReplace(text, Chr(10), Chr(96) "n")
    text := StrReplace(text, Chr(13), Chr(96) "r")
    text := StrReplace(text, Chr(9), Chr(96) "t")
    return Chr(34) text Chr(34)
}

; Returns the generated script text. userLineOffset is the number of generated
; lines before the user's first line, used to report line numbers as authored.
UA_Chain_AhkScript(code, ctx, errorPath, &userLineOffset) {
    lines := ["#Requires AutoHotkey v2.0", "#SingleInstance Off", "#ErrorStdOut"]
    workDir := Trim(String(ctx.Get("folder", "")))
    if workDir != "" && DirExist(workDir)
        lines.Push("SetWorkingDir " UA_Chain_AhkString(workDir))
    lines.Push("UA_Hwnd := " (Integer(ctx.Get("hwnd", 0)) + 0))
    lines.Push("UA_Pid := " (Integer(ctx.Get("pid", 0)) + 0))
    lines.Push("UA_Exe := " UA_Chain_AhkString(ctx.Get("exe", "")))
    lines.Push("UA_Class := " UA_Chain_AhkString(ctx.Get("class", "")))
    lines.Push("UA_Title := " UA_Chain_AhkString(ctx.Get("title", "")))
    lines.Push("UA_Folder := " UA_Chain_AhkString(ctx.Get("folder", "")))
    lines.Push("UA_WorkDir := " UA_Chain_AhkString(workDir != "" && DirExist(workDir) ? workDir : A_ScriptDir))
    lines.Push("UA_ScriptDir := " UA_Chain_AhkString(A_ScriptDir))
    lines.Push("UA_Desktop := " UA_Chain_AhkString(A_Desktop))
    lines.Push("UA_Documents := " UA_Chain_AhkString(A_MyDocuments))
    lines.Push("UA_Now := " UA_Chain_AhkString(A_Now))
    lines.Push("UA_SelectionCount := " (ctx.Get("selection", []) is Array ? ctx.Get("selection").Length : 0))
    picked := ""
    if ctx.Get("selection", []) is Array {
        for path in ctx["selection"] {
            if A_Index > 500
                break
            picked .= (picked = "" ? "" : ", ") UA_Chain_AhkString(path)
        }
    }
    lines.Push("UA_Selection := [" picked "]")
    lines.Push("UA_ErrorFile := " UA_Chain_AhkString(errorPath))
    userLineOffset := lines.Length + 1
    lines.Push("UA_Run() {")
    lines.Push(code)
    lines.Push("}")
    lines.Push("try {")
    lines.Push("    UA_Run()")
    lines.Push("} catch as UA_Error {")
    lines.Push("    FileAppend(" UA_Chain_AhkString("message=") " UA_Error.Message "
        UA_Chain_AhkString(" line=") " UA_Error.Line, UA_ErrorFile, " UA_Chain_AhkString("UTF-8") ")")
    lines.Push("    ExitApp 1")
    lines.Push("}")
    lines.Push("ExitApp 0")
    return lines.Join("`n") "`n"
}

; Static checks for constructs that AutoHotkey rejects inside a function body.
; Reported as hints because the real loader message is only on the child's
; standard error, which a detached process does not preserve.
UA_Chain_AhkHints(code) {
    hints := []
    for line in StrSplit(code, "`n") {
        text := Trim(StrReplace(line, "`r", ""))
        if text = "" || SubStr(text, 1, 1) = ";"
            continue
        if RegExMatch(text, "^#") {
            hints.Push("Directives such as " SubStr(text, 1, 20) " are not supported inside a chain step; register a full script in External Run instead.")
            break
        }
        if RegExMatch(text, "^[^`"\s][^:;]*::") {
            hints.Push("Hotkey or hotstring definitions are not supported inside a chain step; a step runs once from top to bottom.")
            break
        }
    }
    quotes := 0, index := 1
    while (index := InStr(code, Chr(34), false, index)) {
        escaped := index > 1 && SubStr(code, index - 1, 1) = Chr(96) && SubStr(code, index - 2, 1) != Chr(96)
        if !escaped
            quotes++
        index++
    }
    if Mod(quotes, 2)
        hints.Push("The code has an unbalanced double quote.")
    return hints
}

UA_Chain_ReadAhkError(errorPath, userLineOffset) {
    if !FileExist(errorPath)
        return ""
    message := ""
    try message := Trim(FileRead(errorPath, "UTF-8"))
    catch
        return ""
    if message = ""
        return ""
    if RegExMatch(message, "i)line (\d+)", &match) {
        authored := Integer(match[1]) - userLineOffset + 1
        if authored >= 1
            message .= " (code line " authored ")"
    }
    return message
}

; Runs generated AutoHotkey text in a hidden child process. cancelToken is an
; active chain run map, so the stop binding terminates the child immediately.
UA_Chain_RunAhkScript(scriptText, timeoutMs, cancelToken := 0, switches := "") {
    result := Map("ok", false, "exit", -1, "message", "", "timedOut", false, "cancelled", false)
    if !UA_Chain_AhkAvailable() {
        result["message"] := "AutoHotkey v2 interpreter is unavailable to run custom code."
        return result
    }
    stamp := DllCall("GetCurrentProcessId", "UInt") "_" A_TickCount "_" Random(100000, 999999)
    scriptPath := A_Temp "\UA-Chain-" stamp ".ahk"
    errorPath := A_Temp "\UA-Chain-" stamp ".err.txt"
    try {
        FileAppend(scriptText, scriptPath, "UTF-8")
    } catch as err {
        result["message"] := "Could not write the temporary script: " err.Message
        return result
    }
    pid := 0, handle := 0
    try {
        Run(UA_Chain_Quote(A_AhkPath) " /ErrorStdOut " switches " " UA_Chain_Quote(scriptPath), , "Hide", &pid)
        handle := DllCall("kernel32\OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", pid, "Ptr")
        deadline := A_TickCount + Max(timeoutMs, UA_Chain_MinAhkTimeoutMs())
        loop {
            if IsObject(cancelToken) && cancelToken.Get("cancelled", false) {
                result["cancelled"] := true
                break
            }
            code := 0
            if handle && DllCall("kernel32\GetExitCodeProcess", "Ptr", handle, "UInt*", &code := 0) && code != 259 {
                result["exit"] := code
                break
            }
            if !handle && !ProcessExist(pid) {
                result["exit"] := 0
                break
            }
            if A_TickCount >= deadline {
                result["timedOut"] := true
                break
            }
            Sleep 50
        }
        if result["cancelled"] || result["timedOut"] {
            if handle
                DllCall("kernel32\TerminateProcess", "Ptr", handle, "UInt", 1)
            else
                try ProcessClose(pid)
            result["message"] := result["cancelled"]
                ? "Stopped while custom AutoHotkey code was running."
                : "Custom AutoHotkey code did not finish within " Max(timeoutMs, 0) " ms and was terminated."
        } else if result["exit"] = 0 {
            result["ok"] := true
        } else if result["exit"] = 2 {
            result["message"] := "AutoHotkey could not load this code. Check for a syntax error, "
                . "or use External Run for scripts that need directives, hotkeys or hotstrings."
        } else {
            message := result["exit"] = 1 ? UA_Chain_ReadAhkError(errorPath, 1) : ""
            result["message"] := message != "" ? message
                : result["exit"] = 1 ? "Custom AutoHotkey code failed."
                : "Custom AutoHotkey code exited with code " result["exit"] "."
        }
    } catch as err {
        result["message"] := err.Message
    } finally {
        if handle
            DllCall("kernel32\CloseHandle", "Ptr", handle)
        try FileDelete(scriptPath)
        try FileDelete(errorPath)
    }
    return result
}

; Executes one custom-code step against a captured context.
UA_Chain_RunAhkCode(code, ctx, timeoutMs, cancelToken := 0) {
    stamp := DllCall("GetCurrentProcessId", "UInt") "_" A_TickCount "_" Random(100000, 999999)
    errorPath := A_Temp "\UA-Chain-" stamp ".err.txt"
    offset := 0
    scriptText := UA_Chain_AhkScript(code, ctx, errorPath, &offset)
    result := UA_Chain_RunAhkScript(scriptText, timeoutMs, cancelToken)
    if result["exit"] = 1
        result["message"] := UA_Chain_ReadAhkError(errorPath, offset)
    return result
}

; Load-time check used before saving. Only the exit code is observable, so the
; static hints carry the explanation when the child refuses to load.
UA_Chain_ValidateAhkCode(code, ctx) {
    if !UA_Chain_AhkAvailable()
        return Map("ok", true, "message", "AutoHotkey interpreter unavailable; the code was not syntax-checked.")
    stamp := DllCall("GetCurrentProcessId", "UInt") "_" A_TickCount "_" Random(100000, 999999)
    errorPath := A_Temp "\UA-Chain-" stamp ".err.txt"
    offset := 0
    result := UA_Chain_RunAhkScript(UA_Chain_AhkScript(code, ctx, errorPath, &offset), 15000, 0, "/Validate")
    hints := UA_Chain_AhkHints(code)
    if result["ok"]
        return Map("ok", true, "message", hints.Length ? "Syntax accepted. Note: " hints[1] : "Syntax accepted.")
    message := result["message"]
    if hints.Length
        message := hints[1]
    return Map("ok", false, "message", message)
}

; Custom code usually drives the window the chain was invoked on, so restore it
; first. Unlike action steps a missing source window is not a failure: the code
; may work by title, class or on no window at all.
UA_Chain_FocusSource(ctx) {
    hwnd := ctx.Get("hwnd", 0)
    if !hwnd || !WinExist("ahk_id " hwnd)
        return false
    try {
        if ctx.Get("pid", 0) && WinGetPID("ahk_id " hwnd) != ctx["pid"]
            return false
    } catch {
        return false
    }
    try {
        WinActivate("ahk_id " hwnd)
        return !!WinWaitActive("ahk_id " hwnd, , 1)
    } catch {
        return false
    }
}

UA_Chain_Sleep(delayMs, chainRun) {
    remaining := delayMs
    while remaining > 0 && !chainRun["cancelled"] {
        slice := Min(50, remaining)
        Sleep(slice)
        remaining -= slice
    }
}

UA_Chain_IsRunning(key := "") {
    global UA_Chain_ActiveRuns
    for chainRun in UA_Chain_ActiveRuns
        if key = "" || chainRun["key"] = key
            return true
    return false
}

UA_Chain_Cancel(key := "", *) {
    global UA_Chain_ActiveRuns
    count := 0
    for chainRun in UA_Chain_ActiveRuns {
        if key = "" || chainRun["key"] = key {
            if !chainRun["cancelled"] {
                chainRun["cancelled"] := true
                count++
            }
        }
    }
    return count
}

UA_Chain_CancelAll(*) => UA_Chain_Cancel()

; Dispatches one step. Action steps keep the shared availability, focus
; restoration and diagnostics behaviour of the action engine. Custom code steps
; run in their own process and throw, so the failure text reaches Diagnostics.
UA_Chain_InvokeStep(step, ctx, chainRun, hooks := 0) {
    if UA_Chain_StepKind(step) != "ahk"
        return UA_Action_Invoke(step["action"], ctx, true)
    if IsObject(hooks) && IsObject(hooks.Get("runAhk", 0))
        return hooks["runAhk"].Call(step, ctx, chainRun)
    UA_Chain_FocusSource(ctx)
    outcome := UA_Chain_RunAhkCode(step["code"], ctx, step["timeoutMs"], chainRun)
    if outcome["cancelled"]
        return false
    if !outcome["ok"]
        throw Error(Trim(outcome["message"]) != "" ? outcome["message"] : "Custom AutoHotkey step failed.")
    return true
}

; Optional hooks (invoke, sleep, clipboardSequence, clipboardGet, clipboardSet)
; make execution deterministic in isolated tests without changing production
; dispatch. Steps always execute sequentially in saved order.
UA_Chain_Run(key, ctx := 0, hooks := 0, *) {
    global UA_Chain_Chains, UA_Chain_ActiveRuns
    if !UA_Chain_Chains.Has(key)
        return UA_Chain_Notify("Action chain was not found.")
    if !UA_ModuleEnabled("Action Chains")
        return UA_Chain_Notify("Action Chains is disabled.")
    chain := UA_Chain_Chains[key]
    if !chain["enabled"]
        return UA_Chain_Notify("Action chain is disabled: " chain["name"])
    for active in UA_Chain_ActiveRuns
        if active["key"] = key
            return UA_Chain_Notify("Action chain is already running or recursive: " chain["name"])
    if UA_Chain_ActiveRuns.Length >= UA_Chain_MaxDepth()
        return UA_Chain_Notify("Action chain nesting cannot exceed " UA_Chain_MaxDepth() " levels.")

    enabledSteps := []
    for step in chain["steps"]
        if step["enabled"]
            enabledSteps.Push(step)
    if !enabledSteps.Length
        return UA_Chain_Notify("Action chain has no enabled steps: " chain["name"])
    if !IsObject(ctx)
        ctx := UA_Context_Capture("action")

    chainRun := Map("key", key, "name", chain["name"], "cancelled", false)
    UA_Chain_ActiveRuns.Push(chainRun)
    try {
        invoke := IsObject(hooks) && IsObject(hooks.Get("invoke", 0)) ? hooks["invoke"] : 0
        sleepHook := IsObject(hooks) && IsObject(hooks.Get("sleep", 0)) ? hooks["sleep"] : 0
        seqHook := IsObject(hooks) && IsObject(hooks.Get("clipboardSequence", 0)) ? hooks["clipboardSequence"] : 0
        readHook := IsObject(hooks) && IsObject(hooks.Get("clipboardGet", 0)) ? hooks["clipboardGet"] : 0
        writeHook := IsObject(hooks) && IsObject(hooks.Get("clipboardSet", 0)) ? hooks["clipboardSet"] : 0
        pendingOutput := "", hasPending := false

        for step in enabledSteps {
            if chainRun["cancelled"] {
                UA_Chain_Notify("Action chain cancelled: " chain["name"])
                return false
            }
            if hasPending {
                if UA_Chain_AcceptsOutput(step) {
                    if writeHook
                        writeHook.Call(pendingOutput)
                    else if UA_Chain_ReadClipboardText() != pendingOutput
                        A_Clipboard := pendingOutput
                }
                pendingOutput := "", hasPending := false
            }
            beforeSequence := seqHook ? seqHook.Call() : UA_Chain_ClipboardSequence()
            failed := false, errorInfo := ""
            try {
                if IsObject(hooks) && IsObject(hooks.Get("invoke", 0))
                    result := hooks["invoke"].Call(step, ctx)
                else
                    result := UA_Chain_InvokeStep(step, ctx, chainRun, hooks)
                failed := (Type(result) = "Integer") && (result = 0)
            } catch as err {
                failed := true, errorInfo := err
                result := 0
            }
            if chainRun["cancelled"] {
                UA_Chain_Notify("Action chain cancelled: " chain["name"])
                return false
            }
            if failed {
                actionName := UA_Chain_StepLabel(step)
                try {
                    entry := UA_Action_Get(step.Get("action", ""))
                    if IsObject(entry) && UA_Chain_StepKind(step) != "ahk"
                        actionName := entry.name
                }
                UA_Diag_Record("Action Chains", "Run " chain["name"] " / " actionName,
                    IsObject(errorInfo) ? errorInfo : "Step failed: " actionName)
                if chain["stopOnError"] {
                    UA_Chain_Notify("Action chain stopped at a failed step: " chain["name"])
                    return false
                }
            } else if step["outputToNext"] {
                afterSequence := seqHook ? seqHook.Call() : UA_Chain_ClipboardSequence()
                if afterSequence != beforeSequence {
                    text := readHook ? readHook.Call() : UA_Chain_ReadClipboardText()
                    if text != "" {
                        pendingOutput := text, hasPending := true
                    }
                }
            }
            if step["delayMs"] > 0 {
                if sleepHook
                    sleepHook.Call(step["delayMs"])
                else
                    UA_Chain_Sleep(step["delayMs"], chainRun)
            }
        }
        if chainRun["cancelled"] {
            UA_Chain_Notify("Action chain cancelled: " chain["name"])
            return false
        }
        return true
    } finally {
        for index, active in UA_Chain_ActiveRuns
            if ObjPtr(active) = ObjPtr(chainRun) {
                UA_Chain_ActiveRuns.RemoveAt(index)
                break
            }
    }
}
