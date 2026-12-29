#Requires AutoHotkey v2.0
#SingleInstance Off
#ErrorStdOut
#Include ..\Lib\Radify\Radify.ahk
#Include ..\Modules\actionChains.ahk

; Action Chains is tested in isolation with temp storage and stubbed action,
; settings, module and diagnostics integrations. Clipboard, focus restoration
; and GUI rendering are validated separately through the full application.

global TestBase := A_Temp "\UA-ActionChains-" DllCall("GetCurrentProcessId")
global TestConfigPath := TestBase "\ActionChains.json"
global TestDiag := []
global TestNotices := []
global TestRegistered := []
global TestOverrides := Map()
global TestConflicts := false
global TestModuleEnabled := true
global TestExecuted := []
global TestInvokedActions := []
global TestAhkRuns := []
global TestCapturedContext := Map("hwnd", 123, "pid", 456, "uaContext", "global", "invocation", "action")
global TestProviderInvalidated := 0
global TestSequence := 0
global TestReadCount := 0
global UA_MM_ActionModules := Map()
global UA_Settings_Bindings := []
global UA_Settings_Ready := false
global UA_AP_SourceCache := Map("stale", true)
global UA_Chain_NotifyCallback := (message) => TestNotices.Push(message)

UA_GetConfigPath(name) => TestConfigPath
UA_Config_Write(path, value) {
    SplitPath(path, , &directory)
    if !DirExist(directory)
        DirCreate(directory)
    temp := path ".tmp"
    try {
        FileAppend(Json.stringify(value), temp, "UTF-8")
        FileMove(temp, path, true)
    } finally {
        if FileExist(temp)
            FileDelete(temp)
    }
}
UA_Diag_Record(module, action, errorInfo, *) {
    TestDiag.Push(Map("module", module, "action", action,
        "message", IsObject(errorInfo) ? errorInfo.Message : String(errorInfo)))
}
UA_MM_MapActions(module, keys*) {
    global UA_MM_ActionModules
    for key in keys
        UA_MM_ActionModules[key] := module
}
UA_Provider_Invalidate() {
    global TestProviderInvalidated
    TestProviderInvalidated++
}
UA_ExecuteAction(key, *) {
    TestExecuted.Push(key)
    return true
}
UA_Action_Get(key) => {key: key, name: "Action " key}
UA_Action_Invoke(key, ctx, rawResult := false) {
    TestInvokedActions.Push(Map("key", key, "hwnd", ctx.Get("hwnd", 0), "raw", rawResult))
    return true
}
UA_ModuleEnabled(name) => TestModuleEnabled
UA_Context_Capture(*) => TestCapturedContext
UA_TC_IsPresetAction(key) => key = "tc_preset"
UA_Settings_Add(id, module, label, defaultShortcut, scope, callback := 0, prefix := "", fixed := false, intrinsic := false) {
    global UA_Settings_Bindings, TestOverrides
    binding := Map("Id", id, "Module", module, "Label", label, "Default", defaultShortcut,
        "Key", TestOverrides.Has(id) ? TestOverrides[id] : defaultShortcut,
        "Scope", scope, "Callback", callback, "Prefix", prefix,
        "Fixed", fixed, "Intrinsic", intrinsic, "Registered", "")
    UA_Settings_Bindings.Push(binding)
}
UA_Settings_Register(binding, key) {
    global TestRegistered
    TestRegistered.Push(Map("id", binding["Id"], "key", key))
    binding["Registered"] := key
}
UA_Chord_FindBinding(id) {
    global UA_Settings_Bindings
    for entry in UA_Settings_Bindings
        if entry["Id"] = id
            return entry
    return 0
}
UA_Settings_Parse(value) => Trim(String(value))
UA_Settings_FindConflicts(*) => TestConflicts ? [Map("Text", "conflict")] : []
UA_Settings_States() => Map()

AssertChain(condition, description) {
    if !condition
        throw Error(description)
    FileAppend("PASS " description Chr(10), "*")
}

Step(id, action, enabled := true, delayMs := 0, outputToNext := false) {
    return Map("id", id, "action", action, "enabled", enabled,
        "delayMs", delayMs, "outputToNext", outputToNext)
}

Chain(id, name, steps, enabled := true, stopOnError := true) {
    return Map("id", id, "name", name, "description", "", "enabled", enabled,
        "stopOnError", stopOnError, "steps", steps)
}

Repeat(text, count) {
    result := ""
    loop count
        result .= text
    return result
}

CancelAhkStep(step, ctx, chainRun) {
    chainRun["cancelled"] := true
    return false
}

FailAhkStep(step, ctx, chainRun) {
    throw Error("custom step failed")
}

MixedStepInvoke(step, ctx) {
    global TestInvokedActions, TestAhkRuns
    if UA_Chain_StepKind(step) = "ahk" {
        TestAhkRuns.Push(step["code"])
        TestInvokedActions.Push(Map("key", "ahk:" step["title"], "hwnd", ctx["hwnd"]))
        return true
    }
    TestInvokedActions.Push(Map("key", step["action"], "hwnd", ctx["hwnd"]))
    return true
}

InstallChains(chains) {
    global UA_Chain_Chains, UA_Chain_ActiveRuns
    UA_Chain_Chains := chains
    UA_Chain_ActiveRuns := []
}

RecordInvoke(step, ctx) {
    TestInvokedActions.Push(Map("key", step["action"], "hwnd", ctx["hwnd"],
        "raw", false, "index", step["id"]))
    return true
}

ThrowStep(step, ctx) {
    if step["action"] = "throws"
        throw Error("step-exploded")
    return step["action"] != "fails"
}

StopRecorder(step, ctx) {
    TestInvokedActions.Push(Map("key", step["action"], "hwnd", ctx["hwnd"]))
    return ThrowStep(step, ctx)
}

NestedHook(step, ctx) {
    if step["action"] = "chain_b"
        return UA_Chain_Run("action_chain_b", ctx, Map("invoke", NestedHook))
    if step["action"] = "chain_a"
        return UA_Chain_Run("action_chain_a", ctx, Map("invoke", NestedHook))
    TestInvokedActions.Push(Map("key", step["action"], "hwnd", ctx["hwnd"]))
    return true
}

CancelFromTimer() {
    UA_Chain_CancelAll()
}

CancelInInvoke(step, ctx) {
    TestInvokedActions.Push(Map("key", step["action"]))
    if step["action"] = "first" {
        if !UA_Chain_IsRunning("action_chain_cancel_step")
            throw Error("Active run was not visible during the step")
        UA_Chain_Cancel("action_chain_cancel_step")
    }
    return true
}

CancelDuringDelay(step, ctx) {
    TestInvokedActions.Push(Map("key", step["action"]))
    return true
}

CancelSleep(delayMs) {
    UA_Chain_CancelAll()
}

ProduceHook(step, ctx) {
    global TestSequence
    if step["action"] = "produce"
        TestSequence++
    return true
}

FailProduce(step, ctx) {
    global TestSequence
    if step["action"] = "produce_fail" {
        TestSequence++
        return false
    }
    return true
}

ReadOutput() {
    global TestReadCount
    TestReadCount++
    return "generated text"
}

DupInvoke(step, ctx) {
    return UA_Chain_Run("action_chain_dup", ctx, Map("invoke", DupInvoke))
}

CleanupTest() {
    global TestConfigPath, TestBase
    SetTimer(CancelFromTimer, 0)
    if FileExist(TestConfigPath)
        FileDelete(TestConfigPath)
    if DirExist(TestBase)
        DirDelete(TestBase, true)
}

try {
    DirCreate(TestBase)
    if FileExist(TestConfigPath)
        FileDelete(TestConfigPath)

    ; -----------------------------------------------------------------------
    ; Normalization and validation
    normalizedStep := UA_Chain_NormalizeStep(Map("id", "step_1", "action", "shelf_show"))
    AssertChain(normalizedStep["enabled"] && !normalizedStep["outputToNext"]
        && normalizedStep["delayMs"] = 0, "Step defaults enable the step with no delay or handoff")
    explicitStep := UA_Chain_NormalizeStep(Map("id", "step_2", "action", " clipboard_append ",
        "enabled", false, "delayMs", 250, "outputToNext", true))
    AssertChain(!explicitStep["enabled"] && explicitStep["delayMs"] = 250
        && explicitStep["outputToNext"] && explicitStep["action"] = "clipboard_append",
        "Step options and trimmed action keys round-trip")
    normalizedChain := UA_Chain_Normalize(Chain("action_chain_norm", "  Normal Chain  ",
        [Step("step_1", "shelf_show")]))
    AssertChain(normalizedChain["name"] = "Normal Chain" && normalizedChain["enabled"]
        && normalizedChain["stopOnError"], "Chain defaults trim names and stop on error")
    descriptionChain := Chain("action_chain_desc", "Description", [])
    descriptionChain["description"] := "line one`nline two"
    AssertChain(UA_Chain_Normalize(descriptionChain)["description"] = "line one`nline two",
        "Multi-line descriptions are retained")

    for invalidStep in [
        Map("id", "bad id", "action", "shelf_show"),
        Map("id", "step_1", "action", "has space"),
        Map("id", "step_1", "action", ""),
        Map("id", "step_1", "action", "shelf_show", "delayMs", -1),
        Map("id", "step_1", "action", "shelf_show", "delayMs", 60001),
        Map("id", "step_1", "action", "shelf_show", "delayMs", "10"),
        Map("id", "step_1", "action", "shelf_show", "delayMs", 1.5)] {
        rejectedStep := false
        try UA_Chain_NormalizeStep(invalidStep)
        catch
            rejectedStep := true
        AssertChain(rejectedStep, "Reject invalid step definition " invalidStep["id"] " / " invalidStep["action"])
    }
    rejectedStepMap := false
    try UA_Chain_NormalizeStep("not a step")
    catch
        rejectedStepMap := true
    AssertChain(rejectedStepMap, "Reject non-object steps")

    tooManySteps := []
    loop 65
        tooManySteps.Push(Step("step_" A_Index, "shelf_show"))
    longName := ""
    loop 81
        longName .= "x"
    for invalidChain in [
        Chain("bad", "Bad", []),
        Chain("action_chain_stop", "Reserved", []),
        Chain("action_chains_settings", "Reserved settings", []),
        Chain("action_chain_ok", "", []),
        Chain("action_chain_ok", longName, []),
        Chain("action_chain_ok", "Duplicate steps", [Step("step_1", "shelf_show"), Step("step_1", "other")]),
        Chain("action_chain_ok", "Too many steps", tooManySteps)] {
        rejectedChain := false
        try UA_Chain_Normalize(invalidChain)
        catch
            rejectedChain := true
        AssertChain(rejectedChain, "Reject invalid chain definition: " (invalidChain["id"] " / " invalidChain["name"]))
    }
    longDescription := Chain("action_chain_ok", "Long description", [])
    loop 501
        longDescription["description"] .= "x"
    rejectedDescription := false
    try UA_Chain_Normalize(longDescription)
    catch
        rejectedDescription := true
    AssertChain(rejectedDescription, "Reject descriptions over 500 characters")
    rejectedChainValue := false
    try UA_Chain_Normalize([])
    catch
        rejectedChainValue := true
    AssertChain(rejectedChainValue, "Reject non-map chain entries")

    ; -----------------------------------------------------------------------
    ; Persistence round trip, ordering, CRUD and load errors
    UA_Chain_Init()
    AssertChain(UA_Chain_LoadError = "" && UA_Chain_ChainCount() = 0,
        "Missing configuration starts with an empty chain catalog")

    alpha := Chain("action_chain_alpha", "Alpha", [
        Step("step_a1", "clipboard_append", true, 25, true),
        Step("step_a2", "tc_preset", false, 0, false)])
    beta := Chain("action_chain_beta", "Beta", [Step("step_b1", "shelf_show")], false, false)
    beta["description"] := "Second chain"
    UA_Chain_Commit(Map("action_chain_alpha", alpha, "action_chain_beta", beta))
    savedJson := Json.parse(FileRead(TestConfigPath, "UTF-8"), false, true)
    AssertChain(FileExist(TestConfigPath) && savedJson["version"] = 2
        && savedJson["chains"] is Array && savedJson["chains"].Length = 2
        && savedJson["chains"][1]["id"] = "action_chain_alpha"
        && savedJson["chains"][2]["id"] = "action_chain_beta", "Commit writes a versioned ordered configuration")

    UA_Chain_Chains := Map()
    UA_Chain_LoadError := ""
    UA_Chain_Init()
    loadedAlpha := UA_Chain_Chains["action_chain_alpha"]
    loadedBeta := UA_Chain_Chains["action_chain_beta"]
    AssertChain(UA_Chain_LoadError = "" && UA_Chain_ChainCount() = 2
        && loadedAlpha["name"] = "Alpha"
        && loadedAlpha["steps"][1]["delayMs"] = 25 && loadedAlpha["steps"][1]["outputToNext"]
        && !loadedAlpha["steps"][2]["enabled"]
        && loadedAlpha["steps"][1]["action"] = "clipboard_append"
        && loadedAlpha["steps"][2]["action"] = "tc_preset", "Saved chains reload in order with all step parameters")
    AssertChain(!loadedBeta["enabled"] && !loadedBeta["stopOnError"]
        && loadedBeta["description"] = "Second chain", "Chain enabled and stop-on-error flags persist")
    AssertChain(UA_Chain_Has("action_chain_alpha") && !UA_Chain_Has("action_chain_unknown")
        && UA_Chain_EntryEnabled("action_chain_alpha") && !UA_Chain_EntryEnabled("action_chain_beta"),
        "Chain identity and enabled-state helpers reflect saved data")

    cloned := UA_Chain_CloneChains()
    cloned["action_chain_alpha"]["steps"][1]["delayMs"] := 999
    AssertChain(UA_Chain_Chains["action_chain_alpha"]["steps"][1]["delayMs"] = 25,
        "Cloned editor drafts do not mutate live chains")

    editedAlpha := UA_Chain_Clone(loadedAlpha)
    movedStep := editedAlpha["steps"].RemoveAt(2)
    editedAlpha["steps"].InsertAt(1, movedStep)
    UA_Chain_Commit(Map("action_chain_alpha", editedAlpha, "action_chain_beta", loadedBeta))
    UA_Chain_Chains := Map()
    UA_Chain_Init()
    AssertChain(UA_Chain_Chains["action_chain_alpha"]["steps"][1]["action"] = "tc_preset"
        && UA_Chain_Chains["action_chain_alpha"]["steps"][2]["action"] = "clipboard_append",
        "Reordered steps persist in their new order")

    tooManyChains := Map()
    loop UA_Chain_MaxChains() + 1
        tooManyChains["action_chain_many_" A_Index] := Chain("action_chain_many_" A_Index, "Many " A_Index, [])
    rejectedCount := false
    try UA_Chain_WriteConfig(tooManyChains)
    catch
        rejectedCount := true
    AssertChain(rejectedCount, "Reject configurations over the chain count limit")
    duplicateMap := Map(
        "action_chain_one", Chain("action_chain_one", "One", []),
        "action_chain_two", Chain("action_chain_one", "Alias", []))
    rejectedDuplicate := false
    try UA_Chain_WriteConfig(duplicateMap)
    catch
        rejectedDuplicate := true
    AssertChain(rejectedDuplicate, "Reject duplicate chain identities on save")

    FileDelete(TestConfigPath)
    FileAppend("{not valid json", TestConfigPath, "UTF-8")
    TestDiag := []
    UA_Chain_Init()
    AssertChain(UA_Chain_LoadError != "" && UA_Chain_ChainCount() = 0 && TestDiag.Length = 1
        && TestDiag[1]["module"] = "Action Chains", "Corrupt configuration records a load error and leaves the catalog empty")
    corruptContent := FileRead(TestConfigPath, "UTF-8")
    rejectedCommit := false
    try UA_Chain_Commit(Map("action_chain_good", Chain("action_chain_good", "Good", [Step("step_1", "shelf_show")])))
    catch
        rejectedCommit := true
    AssertChain(rejectedCommit && FileRead(TestConfigPath, "UTF-8") = corruptContent,
        "A load error blocks saving and never overwrites the broken file")

    FileDelete(TestConfigPath)
    FileAppend(Json.stringify(Map("version", 3, "chains", [])), TestConfigPath, "UTF-8")
    UA_Chain_Init()
    AssertChain(UA_Chain_LoadError != "", "Reject unsupported configuration versions")

    ; Version 1 files have no step kind, code, title or timeout fields. They must
    ; load as ordinary action steps so existing chains keep working.
    FileDelete(TestConfigPath)
    legacyStep := Map("id", "step_legacy", "action", "shelf_show", "enabled", true, "delayMs", 250,
        "outputToNext", true)
    FileAppend(Json.stringify(Map("version", 1, "chains", [
        Map("id", "action_chain_legacy", "name", "Legacy", "description", "", "enabled", true,
            "stopOnError", false, "steps", [legacyStep])])), TestConfigPath, "UTF-8")
    UA_Chain_Chains := Map()
    UA_Chain_LoadError := ""
    UA_Chain_Init()
    legacySteps := UA_Chain_Chains.Has("action_chain_legacy") ? UA_Chain_Chains["action_chain_legacy"]["steps"] : []
    AssertChain(UA_Chain_LoadError = "" && legacySteps.Length = 1
        && legacySteps[1]["kind"] = "action" && legacySteps[1]["code"] = ""
        && legacySteps[1]["title"] = "" && legacySteps[1]["timeoutMs"] = 0
        && legacySteps[1]["delayMs"] = 250 && legacySteps[1]["outputToNext"],
        "Version 1 chains migrate to explicit action steps")

    FileDelete(TestConfigPath)
    duplicateChain := Chain("action_chain_dup", "Duplicate", [])
    FileAppend(Json.stringify(Map("version", 1, "chains", [duplicateChain, duplicateChain])), TestConfigPath, "UTF-8")
    UA_Chain_Init()
    AssertChain(UA_Chain_LoadError != "", "Reject duplicate chain identities while loading")

    FileDelete(TestConfigPath)
    UA_Chain_Init()
    AssertChain(UA_Chain_LoadError = "" && UA_Chain_ChainCount() = 0, "Valid empty state recovers after a repaired file")

    ; -----------------------------------------------------------------------
    ; Registry, mappings, shortcuts and cache invalidation on commit
    UA_Chain_Chains := Map()
    UA_Settings_Bindings := []
    UA_Settings_Ready := false
    TestOverrides := Map("action_chain_alpha", "#!1")
    TestRegistered := []
    TestExecuted := []
    UA_Chain_Chains := Map("action_chain_alpha", Chain("action_chain_alpha", "Alpha", [Step("step_1", "shelf_show")]))
    UA_Chain_RegisterShortcuts()
    AssertChain(UA_Settings_Bindings.Length = 1
        && UA_Settings_Bindings[1]["Id"] = "action_chain_alpha"
        && UA_Settings_Bindings[1]["Module"] = "Action Chains"
        && UA_Settings_Bindings[1]["Label"] = "Alpha"
        && UA_Settings_Bindings[1]["Key"] = "#!1"
        && UA_Settings_Bindings[1]["Prefix"] = "$"
        && IsObject(UA_Settings_Bindings[1]["Callback"]),
        "Saved chains register ordinary dynamic shortcut bindings")
    boundCallback := UA_Settings_Bindings[1]["Callback"]
    boundCallback.Call("#!1")
    AssertChain(TestExecuted.Length = 1 && TestExecuted[1] = "action_chain_alpha",
        "Chain shortcut callback routes the identity and ignores the hotkey argument")

    actionList := []
    UA_Chain_AppendActions(actionList)
    AssertChain(actionList.Length = 2
        && actionList[1].key = "action_chain_alpha"
        && actionList[1].name = "Action Chain: Alpha"
        && actionList[1].context = "global"
        && actionList[2].key = "action_chains_settings",
        "Saved chains appear in the shared action catalog beside the editor action")

    UA_Chain_MapActions()
    AssertChain(UA_MM_ActionModules["action_chain_alpha"] = "Action Chains"
        && UA_MM_ActionModules["action_chains_settings"] = "Action Chains",
        "Chain actions map to the Action Chains module for enable/disable checks")

    UA_MM_ActionModules["action_chain_removed"] := "Action Chains"
    UA_MM_ActionModules["keep_me"] := "Other"
    UA_Settings_Ready := true
    TestOverrides["action_chain_gamma"] := "#!3"
    TestOverrides["action_chain_delta"] := "^!4"
    TestRegistered := []
    TestProviderInvalidated := 0
    UA_AP_SourceCache := Map("stale", true)
    renamedAlpha := Chain("action_chain_alpha", "Alpha Renamed", [Step("step_1", "shelf_show")])
    gamma := Chain("action_chain_gamma", "Gamma", [Step("step_g", "shelf_show")])
    UA_Chain_Commit(Map(
        "action_chain_alpha", renamedAlpha,
        "action_chain_gamma", gamma))
    gammaRegistration := 0
    for entry in TestRegistered
        if entry["id"] = "action_chain_gamma" && entry["key"] = "#!3"
            gammaRegistration++
    AssertChain(UA_Chain_ChainCount() = 2
        && UA_Settings_Bindings.Length = 2
        && UA_Chord_FindBinding("action_chain_gamma") is Map
        && UA_Chord_FindBinding("action_chain_alpha")["Label"] = "Alpha Renamed"
        && gammaRegistration = 1,
        "Adding and renaming chains synchronizes shortcut bindings and labels")
    AssertChain(!UA_MM_ActionModules.Has("action_chain_removed")
        && UA_MM_ActionModules["action_chain_gamma"] = "Action Chains"
        && UA_MM_ActionModules["action_chain_alpha"] = "Action Chains"
        && UA_MM_ActionModules["keep_me"] = "Other",
        "Action mappings are refreshed while unrelated mappings are preserved")
    AssertChain(TestProviderInvalidated = 1 && UA_AP_SourceCache.Count = 0,
        "Commits invalidate provider and Action Palette caches")

    TestRegistered := []
    UA_Chain_Commit(Map("action_chain_alpha", renamedAlpha))
    AssertChain(UA_Settings_Bindings.Length = 1
        && UA_Chord_FindBinding("action_chain_gamma") = 0
        && !UA_MM_ActionModules.Has("action_chain_gamma")
        && TestProviderInvalidated = 2,
        "Deleting a chain removes its shortcut binding and action mapping")

    TestConflicts := true
    TestDiag := []
    delta := Chain("action_chain_delta", "Delta", [Step("step_d", "shelf_show")])
    UA_Chain_Commit(Map(
        "action_chain_alpha", renamedAlpha,
        "action_chain_delta", delta))
    deltaBinding := UA_Chord_FindBinding("action_chain_delta")
    conflictDiag := false
    for entry in TestDiag
        if entry["module"] = "Action Chains" && InStr(entry["message"], "conflicts")
            conflictDiag := true
    AssertChain(deltaBinding is Map && deltaBinding["Key"] = ""
        && deltaBinding["Registered"] = "" && conflictDiag,
        "Conflicting restored chain shortcuts are cleared with a diagnostic")
    TestConflicts := false

    ; -----------------------------------------------------------------------
    ; Execution: sequencing, disabled steps, context and production dispatch
    TestNotices := []
    InstallChains(Map(
        "action_chain_first", Chain("action_chain_first", "First", [Step("step_1", "first")]),
        "action_chain_seq", Chain("action_chain_seq", "Sequence", [
            Step("step_1", "first"),
            Step("step_2", "skipped", false),
            Step("step_3", "second")])))
    TestInvokedActions := []
    result := UA_Chain_Run("action_chain_seq", Map("hwnd", 77, "pid", 88, "uaContext", "global"),
        Map("invoke", RecordInvoke))
    AssertChain(result && TestInvokedActions.Length = 2
        && TestInvokedActions[1]["key"] = "first" && TestInvokedActions[2]["key"] = "second"
        && TestInvokedActions[1]["hwnd"] = 77 && TestInvokedActions[2]["hwnd"] = 77
        && UA_Chain_ActiveRuns.Length = 0,
        "Steps run sequentially in order, skip disabled entries and keep context")

    TestInvokedActions := []
    result := UA_Chain_Run("action_chain_first")
    AssertChain(result && TestInvokedActions.Length = 1
        && TestInvokedActions[1]["key"] = "first" && TestInvokedActions[1]["hwnd"] = 123
        && TestInvokedActions[1]["raw"],
        "Missing explicit context captures the action context before running")

    TestInvokedActions := []
    result := UA_Chain_Run("action_chain_seq", Map("hwnd", 55, "pid", 66, "uaContext", "global"))
    AssertChain(result && TestInvokedActions.Length = 2
        && TestInvokedActions[1]["key"] = "first" && TestInvokedActions[1]["raw"]
        && TestInvokedActions[2]["key"] = "second" && TestInvokedActions[2]["raw"]
        && TestInvokedActions[1]["hwnd"] = 55,
        "Production dispatch uses UA_Action_Invoke with the captured context and raw result")

    TestInvokedActions := []
    AssertChain(!UA_Chain_Run("action_chain_missing") && TestInvokedActions.Length = 0,
        "Unknown chain does not invoke steps")
    InstallChains(Map(
        "action_chain_off", Chain("action_chain_off", "Off", [Step("step_1", "first")], false),
        "action_chain_empty", Chain("action_chain_empty", "Empty", [Step("step_1", "first", false)])))
    AssertChain(!UA_Chain_Run("action_chain_off") && !UA_Chain_Run("action_chain_empty")
        && TestInvokedActions.Length = 0, "Disabled chains and chains without enabled steps do not run")
    InstallChains(Map("action_chain_mod", Chain("action_chain_mod", "Mod", [Step("step_1", "first")])))
    TestModuleEnabled := false
    AssertChain(!UA_Chain_Run("action_chain_mod") && TestInvokedActions.Length = 0,
        "Disabling the Action Chains module blocks execution")
    TestModuleEnabled := true

    InstallChains(Map(
        "action_chain_stopcase", Chain("action_chain_stopcase", "Stop", [
            Step("step_1", "ok"), Step("step_2", "fails"), Step("step_3", "after")], true, true),
        "action_chain_continue", Chain("action_chain_continue", "Continue", [
            Step("step_1", "ok"), Step("step_2", "fails"), Step("step_3", "after")], true, false),
        "action_chain_throw", Chain("action_chain_throw", "Throw", [
            Step("step_1", "throws"), Step("step_2", "after")], true, true)))
    TestInvokedActions := []
    TestNotices := []
    result := UA_Chain_Run("action_chain_stopcase", Map("hwnd", 1), Map("invoke", ThrowStep))
    AssertChain(!result && TestInvokedActions.Length = 0 && TestNotices.Length >= 1,
        "Stop-on-error reports failure instead of completing")
    TestInvokedActions := []
    result := UA_Chain_Run("action_chain_stopcase", Map("hwnd", 2), Map("invoke", StopRecorder))
    AssertChain(!result && TestInvokedActions.Length = 2
        && TestInvokedActions[1]["key"] = "ok" && TestInvokedActions[2]["key"] = "fails"
        && UA_Chain_ActiveRuns.Length = 0,
        "Stop-on-error halts immediately after the failed step and releases the active run")

    TestInvokedActions := []
    result := UA_Chain_Run("action_chain_continue", Map("hwnd", 3), Map("invoke", StopRecorder))
    AssertChain(result && TestInvokedActions.Length = 3
        && TestInvokedActions[3]["key"] = "after" && UA_Chain_ActiveRuns.Length = 0,
        "Continue-on-error proceeds through later steps")

    TestDiag := []
    TestInvokedActions := []
    result := UA_Chain_Run("action_chain_throw", Map("hwnd", 4), Map("invoke", StopRecorder))
    AssertChain(!result && TestInvokedActions.Length = 1 && TestDiag.Length = 1
        && TestDiag[1]["module"] = "Action Chains"
        && TestDiag[1]["message"] = "step-exploded"
        && UA_Chain_ActiveRuns.Length = 0,
        "Thrown step errors are caught, diagnosed and obey stop-on-error")

    ; -----------------------------------------------------------------------
    ; Delays and cancellation
    InstallChains(Map("action_chain_delay", Chain("action_chain_delay", "Delays", [
        Step("step_1", "first", true, 120),
        Step("step_2", "skipped", false, 500),
        Step("step_3", "second", true, 30)])))
    TestInvokedActions := [], sleeping := []
    result := UA_Chain_Run("action_chain_delay", Map("hwnd", 5), Map(
        "invoke", RecordInvoke,
        "sleep", (delayMs) => sleeping.Push(delayMs)))
    AssertChain(result && TestInvokedActions.Length = 2
        && sleeping.Length = 2 && sleeping[1] = 120 && sleeping[2] = 30,
        "Per-step delays run only for enabled steps after each step")

    InstallChains(Map("action_chain_cancel_step", Chain("action_chain_cancel_step", "Cancel step", [
        Step("step_1", "first"), Step("step_2", "second")])))
    TestNotices := [], TestInvokedActions := []
    result := UA_Chain_Run("action_chain_cancel_step", Map("hwnd", 6), Map("invoke", CancelInInvoke))
    AssertChain(!result && TestInvokedActions.Length = 1 && TestInvokedActions[1]["key"] = "first"
        && UA_Chain_ActiveRuns.Length = 0 && !UA_Chain_IsRunning(),
        "Cancellation during a step prevents subsequent steps and releases the run")
    AssertChain(TestNotices.Length = 1 && InStr(TestNotices[1], "cancelled"),
        "Cancelled chains report a cancellation notice")

    InstallChains(Map("action_chain_cancel_delay", Chain("action_chain_cancel_delay", "Cancel delay", [
        Step("step_1", "first", true, 1000), Step("step_2", "second")])))
    TestInvokedActions := []
    result := UA_Chain_Run("action_chain_cancel_delay", Map("hwnd", 7), Map(
        "invoke", CancelDuringDelay, "sleep", CancelSleep))
    AssertChain(!result && TestInvokedActions.Length = 1 && TestInvokedActions[1]["key"] = "first",
        "Cancellation during a delay stops the chain before the next step")

    InstallChains(Map("action_chain_real_delay", Chain("action_chain_real_delay", "Real delay", [
        Step("step_1", "first", true, 1200), Step("step_2", "second")])))
    TestInvokedActions := []
    startTick := A_TickCount
    SetTimer(CancelFromTimer, -40)
    result := UA_Chain_Run("action_chain_real_delay", Map("hwnd", 8), Map("invoke", CancelDuringDelay))
    elapsed := A_TickCount - startTick
    SetTimer(CancelFromTimer, 0)
    AssertChain(!result && elapsed < 900 && TestInvokedActions.Length = 1
        && UA_Chain_ActiveRuns.Length = 0,
        "Real inter-step Sleep is cancellable through the stop callback")

    manualRuns := [Map("key", "action_chain_x", "cancelled", false),
        Map("key", "action_chain_y", "cancelled", false)]
    UA_Chain_ActiveRuns := manualRuns
    AssertChain(UA_Chain_Cancel("action_chain_missing") = 0
        && UA_Chain_Cancel("action_chain_x") = 1 && manualRuns[1]["cancelled"]
        && !manualRuns[2]["cancelled"]
        && UA_Chain_IsRunning("action_chain_x") && UA_Chain_IsRunning(), "Targeted cancellation marks only the requested run")
    AssertChain(UA_Chain_CancelAll("hotkey") = 1 && manualRuns[2]["cancelled"]
        && UA_Chain_Cancel() = 0, "Global stop cancels every active run once")
    UA_Chain_ActiveRuns := []

    ; -----------------------------------------------------------------------
    ; Output-to-next handoff
    InstallChains(Map(
        "action_chain_output", Chain("action_chain_output", "Output", [
            Step("step_1", "produce", true, 0, true),
            Step("step_2", "clipboard_append")])))
    TestSequence := 0
    writeLog := [], TestReadCount := 0
    result := UA_Chain_Run("action_chain_output", Map("hwnd", 9), Map(
        "invoke", ProduceHook,
        "clipboardSequence", () => TestSequence,
        "clipboardGet", ReadOutput,
        "clipboardSet", (text) => writeLog.Push(text)))
    AssertChain(result && writeLog.Length = 1 && writeLog[1] = "generated text" && TestReadCount = 1,
        "Compatible next steps receive captured clipboard text as input")

    InstallChains(Map(
        "action_chain_output_disabled", Chain("action_chain_output_disabled", "Output disabled bridge", [
            Step("step_1", "produce", true, 0, true),
            Step("step_2", "skipped", false, 0, false),
            Step("step_3", "tc_preset")])))
    TestSequence := 0
    writeLog := [], TestReadCount := 0
    result := UA_Chain_Run("action_chain_output_disabled", Map("hwnd", 10), Map(
        "invoke", ProduceHook,
        "clipboardSequence", () => TestSequence,
        "clipboardGet", ReadOutput,
        "clipboardSet", (text) => writeLog.Push(text)))
    AssertChain(result && writeLog.Length = 1 && writeLog[1] = "generated text",
        "Handoff skips disabled steps and supports clipboard text cleanup presets")

    InstallChains(Map(
        "action_chain_output_incompatible", Chain("action_chain_output_incompatible", "Output incompatible", [
            Step("step_1", "produce", true, 0, true),
            Step("step_2", "plain_action")])))
    TestSequence := 0
    writeLog := [], TestReadCount := 0
    result := UA_Chain_Run("action_chain_output_incompatible", Map("hwnd", 11), Map(
        "invoke", ProduceHook,
        "clipboardSequence", () => TestSequence,
        "clipboardGet", ReadOutput,
        "clipboardSet", (text) => writeLog.Push(text)))
    AssertChain(result && writeLog.Length = 0,
        "Incompatible next steps do not receive captured output")

    InstallChains(Map(
        "action_chain_output_flag", Chain("action_chain_output_flag", "Output off", [
            Step("step_1", "produce", true, 0, false),
            Step("step_2", "clipboard_append")])))
    TestSequence := 0
    writeLog := [], TestReadCount := 0
    result := UA_Chain_Run("action_chain_output_flag", Map("hwnd", 12), Map(
        "invoke", ProduceHook,
        "clipboardSequence", () => TestSequence,
        "clipboardGet", ReadOutput,
        "clipboardSet", (text) => writeLog.Push(text)))
    AssertChain(result && writeLog.Length = 0 && TestReadCount = 0,
        "Steps without output-to-next enabled are not captured")

    InstallChains(Map(
        "action_chain_output_empty", Chain("action_chain_output_empty", "Output empty", [
            Step("step_1", "produce", true, 0, true),
            Step("step_2", "clipboard_append")])))
    TestSequence := 0
    writeLog := []
    result := UA_Chain_Run("action_chain_output_empty", Map("hwnd", 13), Map(
        "invoke", ProduceHook,
        "clipboardSequence", () => TestSequence,
        "clipboardGet", () => "",
        "clipboardSet", (text) => writeLog.Push(text)))
    AssertChain(result && writeLog.Length = 0,
        "Empty clipboard capture is not handed to the next step")

    InstallChains(Map(
        "action_chain_output_fail", Chain("action_chain_output_fail", "Output failure", [
            Step("step_1", "produce_fail", true, 0, true),
            Step("step_2", "clipboard_append")], true, false)))
    TestSequence := 0
    writeLog := [], TestReadCount := 0
    result := UA_Chain_Run("action_chain_output_fail", Map("hwnd", 14), Map(
        "invoke", FailProduce,
        "clipboardSequence", () => TestSequence,
        "clipboardGet", ReadOutput,
        "clipboardSet", (text) => writeLog.Push(text)))
    AssertChain(result && writeLog.Length = 0 && TestReadCount = 0,
        "Failed steps are not treated as output producers")

    ; -----------------------------------------------------------------------
    ; Recursion, duplicate execution, nesting and depth limits
    InstallChains(Map(
        "action_chain_a", Chain("action_chain_a", "A", [Step("step_1", "chain_b")]),
        "action_chain_b", Chain("action_chain_b", "B", [Step("step_1", "chain_a")]),
        "action_chain_leaf", Chain("action_chain_leaf", "Leaf", [Step("step_1", "leaf")])))
    TestNotices := [], TestInvokedActions := []
    result := UA_Chain_Run("action_chain_a", Map("hwnd", 15), Map("invoke", NestedHook))
    AssertChain(!result && UA_Chain_ActiveRuns.Length = 0 && !UA_Chain_IsRunning()
        && TestInvokedActions.Length = 0,
        "Recursive chain nesting is blocked before re-entering the running chain")
    recursiveNotice := false
    for notice in TestNotices
        if InStr(notice, "already running or recursive")
            recursiveNotice := true
    AssertChain(recursiveNotice, "Recursion prevention reports why the nested chain did not run")

    InstallChains(Map(
        "action_chain_outer", Chain("action_chain_outer", "Outer", [Step("step_1", "chain_b")]),
        "action_chain_b", Chain("action_chain_b", "B", [Step("step_1", "leaf")])))
    TestInvokedActions := []
    result := UA_Chain_Run("action_chain_outer", Map("hwnd", 16), Map("invoke", NestedHook))
    AssertChain(result && TestInvokedActions.Length = 1 && TestInvokedActions[1]["key"] = "leaf"
        && UA_Chain_ActiveRuns.Length = 0,
        "Non-recursive chains may invoke another chain sequentially")

    InstallChains(Map(
        "action_chain_dup", Chain("action_chain_dup", "Duplicate", [Step("step_1", "dup_step")])))
    TestNotices := []
    result := UA_Chain_Run("action_chain_dup", Map("hwnd", 17), Map("invoke", DupInvoke))
    duplicateNotice := false
    for notice in TestNotices
        if InStr(notice, "already running or recursive")
            duplicateNotice := true
    AssertChain(!result && UA_Chain_ActiveRuns.Length = 0 && duplicateNotice,
        "Duplicate execution of the same chain is prevented while it is active")
    InstallChains(Map(
        "action_chain_repeat", Chain("action_chain_repeat", "Repeat", [Step("step_1", "leaf")])))
    TestNotices := [], TestInvokedActions := []
    repeatOne := UA_Chain_Run("action_chain_repeat", Map("hwnd", 18), Map("invoke", RecordInvoke))
    repeatTwo := UA_Chain_Run("action_chain_repeat", Map("hwnd", 18), Map("invoke", RecordInvoke))
    AssertChain(repeatOne && repeatTwo && TestInvokedActions.Length = 2,
        "Chains can be run again after a previous run finishes")

    InstallChains(Map(
        "action_chain_depth", Chain("action_chain_depth", "Depth", [Step("step_1", "leaf")])))
    dummyRuns := []
    loop UA_Chain_MaxDepth()
        dummyRuns.Push(Map("key", "unrelated_" A_Index, "cancelled", false))
    UA_Chain_ActiveRuns := dummyRuns
    TestNotices := [], TestInvokedActions := []
    result := UA_Chain_Run("action_chain_depth", Map("hwnd", 19), Map("invoke", RecordInvoke))
    AssertChain(!result && TestInvokedActions.Length = 0
        && TestNotices.Length = 1 && InStr(TestNotices[1], "nesting")
        && UA_Chain_ActiveRuns.Length = UA_Chain_MaxDepth(),
        "Maximum nesting depth blocks further chain execution")
    UA_Chain_ActiveRuns := []

    ; -----------------------------------------------------------------------
    ; Custom AutoHotkey steps: normalization, generated script, dispatch
    normalizedAhk := UA_Chain_NormalizeStep(Map("id", "step_code", "kind", "ahk", "title", "Three tabs",
        "code", "Send " Chr(34) "{Tab 3}" Chr(34), "timeoutMs", 4500, "delayMs", 10, "outputToNext", true))
    AssertChain(normalizedAhk["kind"] = "ahk" && normalizedAhk["action"] = "" && normalizedAhk["title"] = "Three tabs"
        && normalizedAhk["timeoutMs"] = 4500 && normalizedAhk["delayMs"] = 10 && normalizedAhk["outputToNext"]
        && UA_Chain_StepKind(normalizedAhk) = "ahk" && UA_Chain_StepLabel(normalizedAhk) = "AHK: Three tabs",
        "Custom code steps keep kind, title, code and timeout")
    AssertChain(UA_Chain_AcceptsOutput(normalizedAhk) && UA_Chain_AcceptsOutput(Map("id", "step_1",
        "action", "shelf_show")) = false, "Custom code steps accept clipboard handoff")

    rejectedStep := 0
    for sample in [
        Map("id", "step_1", "kind", "ahk", "title", "Empty", "code", "   ", "timeoutMs", 1000),
        Map("id", "step_1", "kind", "ahk", "title", "", "code", "x := 1", "timeoutMs", 1000),
        Map("id", "step_1", "kind", "ahk", "title", "Long", "code", "x := 1", "timeoutMs", 99),
        Map("id", "step_1", "kind", "ahk", "title", "Long", "code", "x := 1", "timeoutMs", 700000),
        Map("id", "step_1", "kind", "ahk", "title", Repeat("x", 81), "code", "x := 1", "timeoutMs", 1000),
        Map("id", "step_1", "kind", "ahk", "title", "Big", "code", Repeat("a", 16001), "timeoutMs", 1000),
        Map("id", "step_1", "kind", "script", "action", "shelf_show"),
        Map("id", "step_1", "kind", "ahk", "title", "Null", "code", "a" Chr(0) "b", "timeoutMs", 1000)
    ] {
        try UA_Chain_NormalizeStep(sample)
        catch {
            rejectedStep++
            continue
        }
        throw Error("Custom step case accepted but must be rejected: " sample["title"])
    }
    AssertChain(rejectedStep = 8, "Invalid custom AutoHotkey steps are rejected")

    literal := UA_Chain_AhkString("a " Chr(34) "b" Chr(10) "c " Chr(96) "d " Chr(92) "path")
    AssertChain(SubStr(literal, 1, 1) = Chr(34) && SubStr(literal, -1) = Chr(34)
        && InStr(literal, Chr(96) Chr(34)) && InStr(literal, Chr(96) "n")
        && InStr(literal, Chr(96) Chr(96)) && !InStr(literal, Chr(10)),
        "AutoHotkey string literals escape quotes, newlines and backticks")

    scriptCtx := Map("hwnd", 5678, "pid", 4321, "exe", "notepad.exe", "class", "Notepad",
        "title", "Untitled - Notepad", "folder", A_Temp, "selection", [A_Temp "\a file.txt", "b" Chr(34) "c.txt"])
    offset := 0
    scriptText := UA_Chain_AhkScript("Send " Chr(34) "{Tab 3}" Chr(34) Chr(10) "WinClose()",
        scriptCtx, A_Temp "\ua-chain-test.err.txt", &offset)
    scriptLines := StrSplit(scriptText, Chr(10))
    AssertChain(scriptLines[1] = "#Requires AutoHotkey v2.0"
        && scriptLines[2] = "#SingleInstance Off"
        && InStr(scriptText, "UA_Hwnd := 5678") && InStr(scriptText, "UA_Pid := 4321")
        && InStr(scriptText, "UA_Selection := [" Chr(34) A_Temp "\a file.txt" Chr(34) ", " Chr(34) "b" Chr(96) Chr(34) "c.txt" Chr(34) "]")
        && InStr(scriptText, "UA_SelectionCount := 2")
        && scriptLines[offset - 1] = "UA_Run() {"
        && InStr(scriptLines[offset], "Send ") && scriptLines[offset + 1] = "WinClose()"
        && InStr(scriptText, "} catch as UA_Error {") && InStr(scriptText, "ExitApp 1")
        && scriptLines[scriptLines.Length - 1] = "ExitApp 0",
        "Generated script wraps code in a function with context, error capture and ExitApp")

    AssertChain(UA_Chain_AhkHints("#Requires AutoHotkey v2.0").Length = 1
        && UA_Chain_AhkHints("^j::Send " Chr(34) "x" Chr(34)).Length = 1
        && UA_Chain_AhkHints("x := " Chr(34) "unbalanced").Length = 1
        && UA_Chain_AhkHints("; comment only`nSend " Chr(34) "{Tab}" Chr(34)).Length = 0,
        "Static hints cover directives, hotkeys and unbalanced quotes")

    InstallChains(Map("action_chain_mixed", Chain("action_chain_mixed", "Mixed", [
        Step("step_1", "shelf_show"),
        Map("id", "step_2", "kind", "ahk", "title", "Tabs", "code", "Send " Chr(34) "{Tab}" Chr(34),
            "enabled", true, "delayMs", 0, "timeoutMs", 1000, "outputToNext", false)])))
    TestInvokedActions := [], TestDiag := [], TestNotices := []
    TestAhkRuns := []
    mixedResult := UA_Chain_Run("action_chain_mixed", Map("hwnd", 20, "pid", 21),
        Map("invoke", MixedStepInvoke))
    AssertChain(mixedResult && TestAhkRuns.Length = 1 && TestAhkRuns[1] = "Send " Chr(34) "{Tab}" Chr(34)
        && TestInvokedActions.Length = 2, "Mixed chains dispatch action and custom steps in order")

    InstallChains(Map("action_chain_ahkfail", Chain("action_chain_ahkfail", "AhkFail", [
        Map("id", "step_1", "kind", "ahk", "title", "Boom", "code", "throw Error(" Chr(34) "nope" Chr(34) ")",
            "enabled", true, "delayMs", 0, "timeoutMs", 1000, "outputToNext", false),
        Step("step_2", "shelf_show")])))
    TestInvokedActions := [], TestDiag := [], TestNotices := []
    ahkFail := UA_Chain_Run("action_chain_ahkfail", Map("hwnd", 22), Map("runAhk", FailAhkStep))
    AssertChain(!ahkFail && TestInvokedActions.Length = 0
        && TestDiag.Length = 1 && InStr(TestDiag[1]["message"], "custom step failed")
        && TestDiag[1]["module"] = "Action Chains" && UA_Chain_ActiveRuns.Length = 0,
        "A failing custom step stops the chain and is diagnosed")

    InstallChains(Map("action_chain_ahkcancel", Chain("action_chain_ahkcancel", "AhkCancel", [
        Map("id", "step_1", "kind", "ahk", "title", "Long", "code", "Sleep 5000",
            "enabled", true, "delayMs", 0, "timeoutMs", 5000, "outputToNext", false),
        Step("step_2", "shelf_show")])))
    TestInvokedActions := [], TestNotices := []
    ahkCancel := UA_Chain_Run("action_chain_ahkcancel", Map("hwnd", 23), Map("runAhk", CancelAhkStep))
    cancelNotice := false
    for notice in TestNotices
        if InStr(notice, "cancelled")
            cancelNotice := true
    AssertChain(!ahkCancel && TestInvokedActions.Length = 0 && cancelNotice
        && UA_Chain_ActiveRuns.Length = 0, "Cancelling during a custom step stops the chain")

    ; Real child-process execution. AutoHotkey must be reachable as an interpreter.
    if UA_Chain_AhkAvailable() {
        if !DirExist(TestBase)
            DirCreate(TestBase)
        marker := TestBase "\ahk-marker.txt"
        if FileExist(marker)
            FileDelete(marker)
        probeTitle := "probe " Chr(34) "quoted" Chr(34) Chr(10) Chr(96) "n"
        ahkCtx := Map("hwnd", 0, "pid", 0, "exe", "", "class", "", "title", probeTitle,
            "folder", TestBase, "selection", [TestBase "\chosen.txt"])
        successCode := "FileAppend(UA_Title " Chr(34) "|" Chr(34) " UA_Selection[1] " Chr(34) "|" Chr(34) " UA_Selection.Length, "
            . UA_Chain_AhkString(marker) ", " Chr(34) "UTF-8" Chr(34) ")" Chr(10) "localValue := 2" Chr(10) "return"
        success := UA_Chain_RunAhkCode(successCode, ahkCtx, 20000)
        AssertChain(success["ok"] && success["exit"] = 0 && FileExist(marker)
            && FileRead(marker) == probeTitle "|" TestBase "\chosen.txt|1",
            "Custom AutoHotkey code runs with the injected context " success["message"])

        failure := UA_Chain_RunAhkCode("x := 1" Chr(10) "throw Error(" Chr(34) "deliberate" Chr(34) ")",
            ahkCtx, 20000)
        AssertChain(!failure["ok"] && failure["exit"] = 1
            && InStr(failure["message"], "deliberate") && InStr(failure["message"], "code line 2"),
            "A thrown exception reports its message and authored line number")

        unbalanced := UA_Chain_RunAhkCode("FileAppend(" Chr(34) "oops", ahkCtx, 20000)
        AssertChain(!unbalanced["ok"] && unbalanced["exit"] = 2, "Invalid AutoHotkey fails without a dialog")

        timedOut := UA_Chain_RunAhkCode("Sleep 20000", ahkCtx, 400)
        AssertChain(!timedOut["ok"] && timedOut["timedOut"] && InStr(timedOut["message"], "timed out"),
            "A runaway custom step is terminated at its timeout")

        nonzero := UA_Chain_RunAhkCode("ExitApp 7", ahkCtx, 20000)
        AssertChain(!nonzero["ok"] && nonzero["exit"] = 7, "Custom code controls its own exit code")

        validated := UA_Chain_ValidateAhkCode("Send " Chr(34) "{Tab 3}" Chr(34), ahkCtx)
        broken := UA_Chain_ValidateAhkCode("Foo((", ahkCtx)
        AssertChain(validated["ok"] && !broken["ok"], "Syntax checking accepts valid and rejects broken code")
    } else {
        FileAppend("SKIP custom AutoHotkey process execution tests" Chr(10), "*")
    }

    ; -----------------------------------------------------------------------
    ; Identifier helpers
    AssertChain(RegExMatch(UA_Chain_NewStepId(), "^step_[a-z0-9_]+$")
        && RegExMatch(UA_Chain_NewId(), "^action_chain_[a-z0-9_]+$"),
        "New chain and step identity helpers produce valid identifiers")

    CleanupTest()
    FileAppend("ALL ACTION CHAIN TESTS PASSED" Chr(10), "*")
    ExitApp(0)
} catch as testErr {
    CleanupTest()
    FileAppend("FAIL " testErr.Message " (" testErr.File ":" testErr.Line ")" Chr(10), "**")
    ExitApp(1)
}
