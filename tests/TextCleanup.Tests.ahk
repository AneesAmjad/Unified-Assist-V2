#Requires AutoHotkey v2.0
#SingleInstance Off
#Include ..\Lib\Radify\Radify.ahk
#Include ..\Modules\theme.ahk
#Include ..\Modules\textCleanup.ahk

; Unused UI integrations are stubbed for isolated engine tests.
global UA_SC_SourceHwnd := 0
UA_ModuleEnabled(*) => true
UA_MM_MapActions(*) => 0
UA_TX_GetSelectedText(*) => ""
UA_Item_Notify(*) => 0
UA_SC_ShowText(*) => 0
UA_SC_Close(*) => 0
UA_TX_Transform(*) => ""
UA_SR_RequestTranslation(*) => ""
UA_AI_RefineText(*) => false
UA_AI_CancelJob(*) => false
; Explicit temp paths exercise preset serialization without touching user settings.
UA_GetConfigPath(*) => A_Temp "\UA-TextCleanup-test.json"
UA_Config_Write(path, value) {
    FileAppend(Json.stringify(value), path, "UTF-8")
}

AssertCleanup(condition, description) {
    if !condition
        throw Error(description)
    FileAppend("PASS " description Chr(10), "*")
}

try {
    AssertCleanup(UA_TC_AIRefinedOutput(Map("ok", true, "finishReason", "stop", "content", "refined")) = "refined",
        "AI refinement accepts completed plain text")
    for rejected in [Map("ok", false, "error", "canceled"),
        Map("ok", true, "finishReason", "length", "content", "partial"),
        Map("ok", true, "finishReason", "stop", "content", "   ")] {
        rejectedAI := false
        try UA_TC_AIRefinedOutput(rejected)
        catch
            rejectedAI := true
        AssertCleanup(rejectedAI, "AI refinement rejects unsuccessful, truncated or blank output")
    }
    newline := Chr(10)
    sampleText := UA_TC_Join(["unclassified introduction", "TRACE trace", "DEBUG debug",
        "INFO info", "LOG routine", "WARNING caution", "ERR failure", "    at run (test.js:12:3)",
        "CRITICAL crash"])
    expectedText := UA_TC_Join(["unclassified introduction", "WARNING caution", "ERR failure",
        "    at run (test.js:12:3)", "CRITICAL crash"])
    result := UA_TC_Clean(sampleText, Map("errors", true))
    AssertCleanup(result["text"] == expectedText, "Issues-only retains warnings, errors, fatal, stack and unknown")
    AssertCleanup(result["filtered"] = 4 && result["filteredLevels"]["log"] = 1, "Filter counts events by level")

    result := UA_TC_Clean(sampleText, Map("errors", true, "levels", Map("log", true, "info", true)))
    AssertCleanup(result["text"] == "INFO info" newline "LOG routine", "Independent severity selections")
    result := UA_TC_Clean(sampleText, Map("errors", false, "levels", Map()))
    AssertCleanup(result["text"] == sampleText, "Disabled filter does not change input")

    allLevels := Map()
    for severityKey in UA_TC_LevelNames()
        allLevels[severityKey] := true
    result := UA_TC_Clean(sampleText, Map("errors", true, "levels", allLevels))
    AssertCleanup(result["text"] == sampleText && result["filtered"] = 0, "Select all retains every event")

    AssertCleanup(UA_TC_Level("app-1 | 2026-11-29T10:30:01Z WARN caution") = "warn", "Compose prefixed warning")
    AssertCleanup(UA_TC_Level("main.js:12 [DEBUG] details") = "debug", "Browser console severity")
    AssertCleanup(UA_TC_Level("level=information msg=ok") = "info", "Logfmt alias")
    AssertCleanup(UA_TC_Level("npm ERR! failure") = "error", "Package manager error")
    AssertCleanup(UA_TC_Level("GET /products 500") = "error", "Failed HTTP response")
    AssertCleanup(UA_TC_Level("panic: failure") = "fatal", "Panic is fatal")

    ambiguousText := "INFO important diagnostic" newline "unlabeled details" newline "ERROR failure"
    result := UA_TC_Clean(ambiguousText, Map("errors", true, "levels", Map("error", true)))
    AssertCleanup(result["text"] == ambiguousText, "Ambiguous event and context remain protected")

    jsonInfo := '{"level": 30, "msg": "routine"}'
    jsonError := '{"severity": "ERROR", "message": "failure"}'
    result := UA_TC_Clean(jsonInfo newline jsonError, Map("errors", true))
    AssertCleanup(result["text"] == jsonError && result["filtered"] = 1, "JSON classification without formatting changes")
    prettyWarn := UA_TC_Join(["{", '  "level": "warning",', '  "message": "caution"', "}"])
    result := UA_TC_Clean(jsonInfo newline prettyWarn, Map("errors", true))
    AssertCleanup(result["text"] == prettyWarn, "Pretty JSON retains original layout")
    result := UA_TC_Clean(jsonInfo newline prettyWarn, Map("errors", true, "structured", true))
    AssertCleanup(result["text"] == '{"level":"warning","message":"caution"}', "JSON compaction remains independently configurable")

    AssertCleanup(UA_TC_OptionsForPreset("Errors and Warnings").Get("errors", false), "Existing issue preset activates filter")
    AssertCleanup(!UA_TC_OptionsForPreset("AI-ready Logs").Get("errors", false), "AI-ready preset retains all levels")
    ; Routine grouping is intentionally conditional on actual character savings.
    shortCiText := UA_TC_Join(["ok github.com/example/project/cmd/api 1.025s",
        "? github.com/example/project/cmd/worker [no test files]",
        "ok github.com/example/project/internal/health 1.014s"])
    shortCiReport := UA_TC_Clean(shortCiText, Map("routine", true))
    AssertCleanup(shortCiReport["routine"] = 0 && shortCiReport["text"] == shortCiText,
        "Routine compaction never expands short Go package logs")

    ; CI-shaped synthetic fixtures with enough repeated path text to save space.
    ciPrefix := "github.com/example-organization/desktop-automation-suite/"
    ciText := UA_TC_Join(["ok " ciPrefix "cmd/api 1.025s",
        "? " ciPrefix "cmd/worker [no test files]",
        "ok " ciPrefix "internal/health 1.014s",
        "--- FAIL: TestLifecycle (0.16s)", "    wallet_test.go:266: count=0",
        "FAIL " ciPrefix "internal/service 31.409s"])
    ciReport := UA_TC_Clean(ciText, Map("routine", true))
    AssertCleanup(ciReport["routine"] = 3 && InStr(ciReport["text"], "passed=2 no-tests=1")
        && StrLen(ciReport["text"]) < StrLen(ciText), "Mixed Go package results compact")
    AssertCleanup(InStr(ciReport["text"], "prefix=" ciPrefix)
        && InStr(ciReport["text"], "cmd/api (ok 1.025s)")
        && InStr(ciReport["text"], "cmd/worker (no test files)")
        && InStr(ciReport["text"], "internal/health (ok 1.014s)"), "Go package names and durations retained")
    AssertCleanup(InStr(ciReport["text"], "wallet_test.go:266: count=0")
        && InStr(ciReport["text"], "FAIL " ciPrefix "internal/service"), "Go diagnostics retained")
    issueReport := UA_TC_Clean(ciText, Map("errors", true))
    AssertCleanup(!InStr(issueReport["text"], "no test files") && InStr(issueReport["text"], "TestLifecycle"), "Go result severity filtering")
    AssertCleanup(issueReport["levelCounts"]["info"] = 3 && issueReport["levelCounts"]["error"] = 2, "Pre-filter severity counts")

    raceStack := ["  github.com/example/project/internal/service.NewProvider()", "      /repo/internal/service/payment_provider.go:34 +0x4b",
        "  github.com/example/project/internal/service.NewService()", "      /repo/internal/service/payment_service.go:65 +0x3f"]
    stackText := UA_TC_Join(raceStack)
    raceText := "==================" newline "WARNING: DATA RACE" newline "Write at 0x1234 by goroutine 10:" newline stackText
        . newline newline "Previous write at 0x1234 by goroutine 11:" newline stackText newline "=================="
    raceReport := UA_TC_Clean(raceText, Map("stacks", true, "errors", true, "duplicates", true, "whitespace", true))
    AssertCleanup(raceReport["stacks"] = 1 && InStr(raceReport["text"], "[same race stack R1]"), "Identical race stacks use explicit references")
    AssertCleanup(InStr(raceReport["text"], "goroutine 10:") && InStr(raceReport["text"], "goroutine 11:")
        && InStr(raceReport["text"], "      /repo/internal/service/payment_provider.go:34"), "Race identifiers and indentation preserved")

    commandText := "docker run --rm --mount type=volume,source=example-cache,target=/home/ci/.cache/go-build -e DATABASE_URL=postgresql://user:example-password@db:5432/test -e JWT_SECRET=example-key example-image go test -race ./..."
    commandReport := UA_TC_Clean(commandText newline "Local CI failed: " commandText, Map("commands", true, "redact", true))
    AssertCleanup(commandReport["commands"] = 1 && InStr(commandReport["text"], "[same command C1]"), "Repeated exact commands compact")
    AssertCleanup(!InStr(commandReport["text"], "example-password") && !InStr(commandReport["text"], "example-key"), "URI userinfo and JWT secret redacted")

    migrationText := UA_TC_Join(['{"level":"info","ts":1795933910.1063874,"caller":"migrate/main.go:320","msg":"applying ordering migration","version":202610080001,"file":"202610080001_baseline.sql"}',
        '{"level":"info","ts":1795933911.9366956,"caller":"migrate/main.go:320","msg":"applying ordering migration","version":202610180001,"file":"202610180001_example.sql"}',
        'ERROR migration failed'])
    migrationReport := UA_TC_Clean(migrationText, Map("routine", true, "structured", true))
    AssertCleanup(migrationReport["routine"] = 2 && InStr(migrationReport["text"], "1795933910.1063874")
        && InStr(migrationReport["text"], "not confirmation of success")
        && InStr(migrationReport["text"], "ERROR migration failed"), "Migration summary preserves precision and failure")
    dockerText := UA_TC_Join([" ✔ Container example-db Removed       0.6s",
        " ✔ Container example-cache Removed    0.4s", " ✔ Network example_default Removed 0.3s"])
    AssertCleanup(UA_TC_Level(" ✔ Container example-db Removed 0.6s") = "info", "Docker success classified")
    AssertCleanup(UA_TC_Clean(dockerText, Map("errors", true))["filtered"] = 3, "Docker success events filtered independently")

    chronologyText := "INFO repeated long event" newline "ERROR distinct failure" newline "INFO repeated long event"
    chronologyReport := UA_TC_Clean(chronologyText, Map("group", true))
    AssertCleanup(chronologyReport["text"] == chronologyText, "Grouping preserves events on opposite sides of errors")

    presetPath := A_Temp "\UA-TextCleanup-" A_TickCount "-" DllCall("GetCurrentProcessId") ".json"
    try {
        savedOptions := UA_TC_OptionsForPreset("Errors and Warnings")
        savedOptions["routine"] := true
        savedOptions["levels"]["info"] := true
        UA_TC_StorePresets(Map("My CI Logs", savedOptions), presetPath)
        restored := UA_TC_SanitizePreset(UA_TC_LoadPresets(presetPath)["My CI Logs"])
        AssertCleanup(restored["routine"] && restored["levels"]["info"] && !restored["levels"]["debug"]
            && !restored["levels"]["trace"] && !restored["levels"]["log"]
            && restored["levels"]["warn"] && restored["levels"]["error"]
            && restored["levels"]["fatal"] && restored["levels"]["unknown"], "Custom preset round trip")
        AssertCleanup(UA_TC_Clean(sampleText, savedOptions)["text"] == UA_TC_Clean(sampleText, restored)["text"],
            "Saved severity allowlist produces the same cleanup after reload")
        explicitLevels := UA_TC_SanitizePreset(Map("errors", true, "levels", Map("error", true, "warn", false)))
        AssertCleanup(explicitLevels["levels"]["error"] && !explicitLevels["levels"]["warn"]
            && !explicitLevels["levels"]["unknown"], "Explicit partial severity maps retain disabled and omitted levels")
        defaultLevels := UA_TC_SanitizePreset(Map("errors", true))
        AssertCleanup(defaultLevels["levels"].Get("warn", false) && !defaultLevels["levels"].Get("debug", false),
            "Presets without a severity map retain default issue levels")
        unfilteredLevels := UA_TC_SanitizePreset(Map())
        AssertCleanup(unfilteredLevels["levels"]["debug"] && unfilteredLevels["levels"]["info"],
            "Unfiltered presets without a severity map retain all levels")
        rejected := false
        try UA_TC_ValidatePresetName("AI-ready Logs")
        catch
            rejected := true
        AssertCleanup(rejected, "Built-in preset cannot be overwritten")
    } finally {
        if FileExist(presetPath)
            FileDelete(presetPath)
    }
    privacyInput := UA_TC_Join(["alice@example.test alice@example.test bob@example.test",
        "192.0.2.10:443 192.0.2.10. 198.51.100.2 999.2.3.4",
        "IPv6 [2001:db8::1]:443 ::1 ::ffff:192.0.2.5",
        "at C:\Users\Example Person\project\main.go:34",
        'source="C:\Users\Example Person\private file.txt"',
        'json={"path":"C:\\Users\\Example\\private.txt"}',
        "/home/example/project/main.go:65",
        "MAC 02:00:5e:10:00:01 UUID 12345678-1234-1234-1234-123456789abc",
        "12:34:56 https://example.test/api/products GET /api/products 500"])
    privacyOptions := UA_TC_OptionsForPreset("Privacy Masking")
    maskedReport := UA_TC_Clean(privacyInput, privacyOptions)
    maskedText := maskedReport["text"]
    AssertCleanup(InStr(maskedText, "EMAIL_1 EMAIL_1 EMAIL_2"), "Repeated emails have stable aliases")
    AssertCleanup(InStr(maskedText, "IP_") && !InStr(maskedText, "192.0.2.10") && !InStr(maskedText, "2001:db8::1")
        && !InStr(maskedText, "::ffff:192.0.2.5") && InStr(maskedText, "999.2.3.4"), "IPv4 and IPv6 validation")
    AssertCleanup(InStr(maskedText, "PATH_") && !InStr(maskedText, "Example Person") && !InStr(maskedText, "private.txt")
        && !InStr(maskedText, "/home/example") && InStr(maskedText, ":34") && InStr(maskedText, ":65"), "Absolute paths and source lines")
    AssertCleanup(!InStr(maskedText, "02:00:5e:10:00:01") && !InStr(maskedText, "12345678-1234-1234-1234-123456789abc"), "MAC and UUID masks")
    AssertCleanup(InStr(maskedText, "12:34:56") && InStr(maskedText, "https://example.test/api/products")
        && InStr(maskedText, "GET /api/products 500"), "Unrelated times, URLs, endpoints and status remain")
    AssertCleanup(UA_TC_Clean(privacyInput, Map())["text"] == privacyInput, "Privacy masking is opt-in")
    privacyOptions["paths"] := true
    AssertCleanup(UA_TC_Clean(privacyInput, privacyOptions)["paths"] = 0, "Privacy overrides reversible path alias legend")
    AssertCleanup(UA_TC_SanitizePreset(privacyOptions)["mask_ip"], "Privacy selections survive preset serialization")
    namedActions := UA_TC_BuildPresetActions(Map("My CI Logs", Map("redact", true, "mask_ip", true)))
    builtinKey := UA_TC_PresetActionKey("AI-ready Logs")
    customKey := UA_TC_PresetActionKey("My CI Logs")
    AssertCleanup(!namedActions.Has(builtinKey) && IsObject(UA_TC_LegacyPresetAction(builtinKey))
        && namedActions.Has(UA_TC_PresetActionKey("Smart Log Cleanup")) && namedActions.Has(customKey)
        && !namedActions.Has(UA_TC_PresetActionKey("Custom")), "Current presets advertised; retired action still resolves")
    AssertCleanup(customKey = UA_TC_PresetActionKey("MY CI LOGS") && UA_TC_IsPresetAction(customKey)
        && customKey != UA_TC_PresetActionKey("My-CI Logs"), "Stable distinct normalized action IDs")
    AssertCleanup(namedActions[customKey]["options"]["mask_ip"] && namedActions[customKey]["options"]["redact"], "Clipboard action uses saved options")
    AssertCleanup(!UA_TC_BuildPresetActions(Map()).Has(customKey), "Deleted preset is absent from action catalog")
    ; Interleaved structured and plain events model repetitive service logs.
    ; All identities and credentials below are synthetic fixtures.
    smartOptions := UA_TC_OptionsForPreset("Smart Log Cleanup")
    smartOptions["errors"] := true
    smartOptions["levels"] := Map("error", true)
    smartOptions["timestamps"] := true
    smartHttpA := '{"level":"http","message":"GET /api/v1/products 404 in 10ms","timestamp":"2026-12-06T02:35:00.001Z","metadata":{"requestId":"req-example-001","tenantId":"12345678-1234-1234-1234-123456789abc"}}'
    smartHttpB := '{"level":"http","message":"GET /api/v1/products 404 in 20ms","timestamp":"2026-12-06T02:36:00.002Z","metadata":{"requestId":"req-example-002","tenantId":"12345678-1234-1234-1234-123456789abc"}}'
    smartHttpOther := '{"level":"http","message":"GET /api/v1/regions 404 in 8ms","timestamp":"2026-12-06T02:36:10Z","metadata":{"requestId":"req-example-003","tenantId":"12345678-1234-1234-1234-123456789abc"}}'
    smartLifecycle := '{"level":"info","message":"[Operations] operational error pipeline registered","timestamp":"2026-12-06T02:35:01Z"}'
    smartStack := 'Error: container missing\n    at Worker.run (worker.js:10:2)\n    at Worker.tick (worker.js:20:4)'
    smartRetryA := '{"level":"error","message":"CommerceProjection: Medusa container not captured yet","timestamp":"2026-12-06T02:40:00.336Z","metadata":{"attempt":1,"tenantId":"12345678-1234-1234-1234-123456789abc","requestId":"req-example-001"},"stack":"' smartStack '"}'
    smartRetryB := '{"level":"error","message":"CommerceProjection: Medusa container not captured yet","timestamp":"2026-12-06T02:41:00.356Z","metadata":{"attempt":2,"tenantId":"12345678-1234-1234-1234-123456789abc","requestId":"req-example-002"},"stack":"' smartStack '"}'
    smartOtherError := '{"level":"error","message":"Different worker failure","timestamp":"2026-12-06T02:42:00Z","stack":"' smartStack '"}'
    smartFinal := '{"level":"info","message":"CommerceProjection retry succeeded","timestamp":"2026-12-06T02:43:00.407Z","metadata":{"attempt":3,"tenantId":"12345678-1234-1234-1234-123456789abc","requestId":"req-example-002"}}'
    smartHeaders := '{"level":"warn","message":"Synthetic request headers","headers":{"authorization":"Bearer fixture-secret-authorization","set-cookie":["fixture-secret-cookie1","fixture-secret-cookie2"],"x-api-key":"fixture-secret-api"},"connectionString":"Server=test;Password=fixture-secret-db"}'
    ; Repeat an ordinary error independently of HTTP, retry and protected
    ; lifecycle events so each grouping switch has its own positive fixture.
    smartLines := [smartHttpA, smartLifecycle, smartHttpB, smartRetryA, smartHttpOther,
        smartRetryB, smartHttpA, smartOtherError, smartFinal, smartLifecycle, smartOtherError,
        smartHeaders, "Unclassified diagnostic detail"]
    smartReport := UA_TC_Clean(UA_TC_Join(smartLines), smartOptions)
    smartText := smartReport["text"]
    AssertCleanup(smartReport["smartRecords"] = smartLines.Length && smartReport["repeated"] = 4
        && smartReport["exactDuplicates"] = 3 && smartReport["httpRecords"] = 4 && smartReport["httpGroups"] = 1,
        "Smart grouping across interleaved JSON records (records=" smartReport["smartRecords"]
        . ", grouped=" smartReport["repeated"] ", exact=" smartReport["exactDuplicates"]
        . ", HTTP=" smartReport["httpRecords"] ", HTTP groups=" smartReport["httpGroups"] ")")
    AssertCleanup(InStr(smartText, "[HTTP GET /api/v1/products -> 404 x3]") && InStr(smartText, "min=10, max=20")
        && InStr(smartText, "/api/v1/regions") && InStr(smartText, "02:36:00.002Z"), "HTTP group retains paths, statuses, occurrence timestamps and timing statistics")
    AssertCleanup(InStr(smartText, "metadata.attempt=1") && InStr(smartText, "metadata.attempt=2")
        && InStr(smartText, "02:40:00.336Z") && InStr(smartText, "02:41:00.356Z")
        && InStr(smartText, "CommerceProjection retry succeeded"), "Retry counters, individual times and distinct outcome retained")
    RegExReplace(smartText, "operational error pipeline registered", "", &lifecycleOccurrences)
    AssertCleanup(smartReport["protected"] = 2 && lifecycleOccurrences = 2 && smartReport["filtered"] = 0
        && InStr(smartText, "Unclassified diagnostic detail"), "Lifecycle and unknown records retained even when filtering was requested")
    AssertCleanup(smartReport["stacks"] = 1 && InStr(smartText, "[defines JSON stack JS1]")
        && InStr(smartText, "[same JSON stack JS1]") && InStr(smartText, "at Worker.run (worker.js:10:2)"), "Full first JSON stack and exact stack references")
    AssertCleanup(!InStr(smartText, "fixture-secret-") && smartReport["redacted"] >= 4
        && !InStr(smartText, "req-example-") && InStr(smartText, "metadata.requestid=CORR_1")
        && !InStr(smartText, "12345678-1234-1234-1234-123456789abc") && InStr(smartText, "UUID_1"), "Header and connection-string masking with stable correlation aliases")
    plainSmart := UA_TC_Clean(UA_TC_Join(["2026-12-06T02:35:00Z GET /products 404 in 2ms",
        "2026-12-06T02:35:01Z INFO readiness check", "2026-12-06T02:35:02Z GET /products 404 in 6ms"]), UA_TC_OptionsForPreset("Smart Log Cleanup"))
    AssertCleanup(plainSmart["repeated"] = 1 && plainSmart["httpGroups"] = 1
        && InStr(plainSmart["text"], "min=2, max=6, avg=4") && InStr(plainSmart["text"], "02:35:02Z"), "Plain access records aggregate without hiding readiness")
    AssertCleanup(UA_TC_BuildPresetActions(Map()).Has(UA_TC_PresetActionKey("Smart Log Cleanup"))
        && UA_TC_SanitizePreset(UA_TC_OptionsForPreset("Smart Log Cleanup"))["smart"], "Smart preset available to shared actions and saved options")
    ; Every aggregation operation is a real, independently selectable option.
    modularOptions := UA_TC_OptionsForPreset("Smart Log Cleanup")
    modularOptions["group"] := false
    modularOptions["smart_retries"] := false
    modularOptions["stacks"] := false
    modularOptions["timings"] := false
    modularOptions["smart_summary"] := false
    modularReport := UA_TC_Clean(UA_TC_Join(smartLines), modularOptions)
    AssertCleanup(modularReport["repeated"] = 2 && modularReport["httpGroups"] = 1
        && modularReport["stacks"] = 0 && !InStr(modularReport["text"], "  Timing ")
        && !InStr(modularReport["text"], "[Smart Log Cleanup]"), "HTTP aggregation independent of general grouping, stacks, timings and summary")
    modularOptions["smart_http"] := false
    modularOptions["smart_retries"] := true
    modularReport := UA_TC_Clean(UA_TC_Join(smartLines), modularOptions)
    AssertCleanup(modularReport["repeated"] = 1 && modularReport["httpGroups"] = 0
        && InStr(modularReport["text"], "metadata.attempt=2"), "Retry grouping independent of HTTP and general grouping")
    modularOptions["smart_retries"] := false
    modularOptions["group"] := true
    modularReport := UA_TC_Clean(UA_TC_Join(smartLines), modularOptions)
    AssertCleanup(modularReport["repeated"] = 1 && modularReport["httpGroups"] = 0, "General grouping only combines the repeated non-HTTP error")
    modularOptions["group"] := false
    modularOptions["structured"] := false
    modularReport := UA_TC_Clean(prettyWarn, modularOptions)
    AssertCleanup(InStr(modularReport["text"], '  "level": "warning",'), "JSON formatting toggle preserves original JSON layout")
    modularOptions["structured"] := true
    modularReport := UA_TC_Clean(prettyWarn, modularOptions)
    AssertCleanup(InStr(modularReport["text"], '{"level":"warning","message":"caution"}'), "JSON compaction toggle changes presentation only")
    legacySmart := UA_TC_SanitizePreset(Map("smart", true, "group", false))
    AssertCleanup(legacySmart["smart_http"] && legacySmart["smart_retries"] && legacySmart["group"], "Legacy bundled smart preset migrates")
    modularSaved := UA_TC_SanitizePreset(modularOptions)
    AssertCleanup(!modularSaved["smart_http"] && !modularSaved["smart_summary"] && !modularSaved["group"], "Explicit unchecked options survive preset round trip")
    AssertCleanup(UA_TC_PresetNames().Length = 6 && !UA_TC_BuildPresetActions(Map()).Has(UA_TC_PresetActionKey("Maximum Logs"))
        && IsObject(UA_TC_LegacyPresetAction(UA_TC_PresetActionKey("Exact Log Cleanup"))), "Redundant presets hidden while existing action IDs remain valid")
    ExitApp(0)
} catch as testErr {
    FileAppend("FAIL " testErr.Message Chr(10), "**")
    ExitApp(1)
}
