param([string]$AhkPath = 'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe')
$ErrorActionPreference = 'Stop'
$sourceRoot = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) '1- Running'
$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('UA-capture-test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $testRoot
try {
    Copy-Item -LiteralPath (Join-Path $sourceRoot 'Modules'), (Join-Path $sourceRoot 'Lib') -Destination $testRoot -Recurse
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $utilsPath = Join-Path $testRoot 'Modules\sharedUtils.ahk'
    $utils = [IO.File]::ReadAllText($utilsPath)
    $utils = $utils.Replace('A_MyDocuments "\UnifiedAssist"', 'A_ScriptDir "\TestData"')
    $utils = $utils.Replace('return A_MyDocuments . "\UnifiedAssist\Inbox"', 'return A_ScriptDir . "\TestData\Inbox"')
    [IO.File]::WriteAllText($utilsPath, $utils, $utf8)

    $stickyPath = Join-Path $testRoot 'Modules\stickyNotes.ahk'
    $sticky = [IO.File]::ReadAllText($stickyPath)
    $sticky = $sticky.Replace('EnvGet("LOCALAPPDATA") "\UnifiedAssist\Scratchpad.txt"', 'A_ScriptDir "\TestData\Scratchpad.txt"')
    [IO.File]::WriteAllText($stickyPath, $sticky, $utf8)

    $main = [IO.File]::ReadAllText((Join-Path $sourceRoot 'Unified-Assist-v2.ahk'))
    $main = $main.Replace('#SingleInstance Force', '#SingleInstance Off')
    $main = $main.Replace('Tray := A_TrayMenu', "OnError(QC_TestError)`r`nQC_TestRun()`r`nExitApp()`r`nTray := A_TrayMenu")
    $checks = @'
QC_Assert(condition, description) {
    if !condition
        throw Error(description)
    FileAppend("PASS " description "`n", "*")
}

QC_TestError(err, *) {
    FileAppend("FAIL " err.Message "`n", "*")
    ExitApp(1)
}

QC_TestCleanupRequest(phrase, sourceLanguage, targetLanguage, networkState, tick) {
    return "[" phrase ":translated]"
}

QC_TestTextCleanup() {
    nl := Chr(10)
    inputLogs := "12:00:01 ERROR request_id=aaaaaaaaaaaaaaaa status 500" nl "    at checkout (a.js:10:1)" nl
        . "12:00:02 INFO ready" nl
        . "12:00:03 ERROR request_id=bbbbbbbbbbbbbbbb status 500" nl "    at checkout (a.js:10:1)" nl
        . "12:00:04 ERROR request_id=cccccccccccccccc status 401" nl "    at checkout (a.js:10:1)" nl
        . "12:00:05 ERROR request_id=dddddddddddddddd status 500" nl "    at checkout (a.js:11:1)"
    grouped := UA_TC_Clean(inputLogs, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(grouped["repeated"] = 1 && InStr(grouped["text"], "[x2;")
        && InStr(grouped["text"], "12:00:03") && InStr(grouped["text"], "status 401")
        && InStr(grouped["text"], "a.js:11:1"),
        "Similar log grouping retains different statuses and stack locations, with last timestamp")
    ; Phase 1: structured records retain exact payload and meaningful differences.
    jsonA := '{ "level":50, "time":1795860000000, "requestId":"aaaaaaaaaaaaaaaa", "msg":"Checkout failed", "status":500, "context":{"id":123,"note":"a  b"} }'
    jsonB := '{"level":50,"time":1795860001000,"requestId":"bbbbbbbbbbbbbbbb","msg":"Checkout failed","status":500,"context":{"id":123,"note":"a  b"}}'
    jsonC := StrReplace(StrReplace(jsonB, '"status":500', '"status":401'), "bbbbbbbbbbbbbbbb", "cccccccccccccccc")
    jsonD := StrReplace(StrReplace(jsonB, '"id":123', '"id":456'), "bbbbbbbbbbbbbbbb", "dddddddddddddddd")
    jsonResult := UA_TC_Clean(jsonA nl jsonB nl jsonC nl jsonD, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(jsonResult["repeated"] = 1 && InStr(jsonResult["text"], "1795860001000")
        && InStr(jsonResult["text"], '"status":401') && InStr(jsonResult["text"], '"id":456')
        && InStr(jsonResult["text"], '"note":"a  b"'),
        "JSON logs group timestamps and labeled IDs only; preserve nested payload, status and string spacing")
    linkedInput := "ERROR Checkout failed request_id=aaaaaaaaaaaaaaaa status=500" nl
        . "ERROR Checkout failed request_id=bbbbbbbbbbbbbbbb status=500" nl
        . "INFO Retrying checkout request_id=bbbbbbbbbbbbbbbb"
    linkedResult := UA_TC_Clean(linkedInput, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(linkedResult["repeated"] = 0 && InStr(linkedResult["text"], "aaaaaaaaaaaaaaaa")
        && InStr(linkedResult["text"], "bbbbbbbbbbbbbbbb"),
        "Correlation identity linking different event signatures stays distinct")
    prettyJson := "{" nl '  "level": "error",' nl '  "message": "Cannot connect",' nl '  "status": 503' nl "}"
    prettyResult := UA_TC_Clean(prettyJson nl prettyJson, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(prettyResult["repeated"] = 1 && InStr(prettyResult["text"], '"status":503'),
        "Bounded pretty JSON records compact as complete events")
    jsonFailure := '{"level":30,"msg":"request completed","status":500}'
    jsonFilter := UA_TC_Clean('{"level":30,"msg":"ready"}' nl jsonFailure, UA_TC_OptionsForPreset("Errors and Warnings"))
    QC_Assert(InStr(jsonFilter["text"], jsonFailure) && !InStr(jsonFilter["text"], "ready"),
        "JSON low-severity envelope does not hide explicit HTTP failure")
    blockText := "Connection diagnostic report: timeout" nl "Remote socket closed without response"
    blockInput := blockText nl blockText nl blockText
    blockResult := UA_TC_Clean(blockInput, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(blockResult["blocks"] = 2 && InStr(blockResult["text"], "[block x3")
        && InStr(blockResult["text"], blockText) && StrLen(blockResult["text"]) < StrLen(blockInput),
        "Exact adjacent unknown multiline blocks retain one full representative and count")
    sharedTail := "    at sendRequest (src/transport/client.js:101:4)" nl "    at runCheckout (src/checkout/submit.js:51:9)"
    stackInput := "ERROR Failed with 500" nl sharedTail nl "ERROR Failed with 401" nl sharedTail
    sharedResult := UA_TC_Clean(stackInput, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(sharedResult["stacks"] = 1 && InStr(sharedResult["text"], "[stack S1]")
        && InStr(sharedResult["text"], "[same stack S1]") && InStr(sharedResult["text"], "401")
        && InStr(sharedResult["text"], sharedTail) && StrLen(sharedResult["text"]) < StrLen(stackInput),
        "Distinct errors reference only a completely identical stack tail")
    suffixInput := "ERROR First failure" nl "    at uniqueOne (one.js:1:2)" nl sharedTail
        . nl "ERROR Second failure" nl "    at uniqueTwo (two.js:3:4)" nl sharedTail
    suffixResult := UA_TC_Clean(suffixInput, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(suffixResult["stacks"] = 1 && InStr(suffixResult["text"], "uniqueOne (one.js:1:2)")
        && InStr(suffixResult["text"], "uniqueTwo (two.js:3:4)") && InStr(suffixResult["text"], "[same stack S1]"),
        "Common stack suffix compression preserves distinct leading frames")
    shortInput := "12:00:01 INFO" nl "12:00:02 INFO"
    shortResult := UA_TC_Clean(shortInput, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(StrLen(shortResult["text"]) <= StrLen(shortInput), "Group annotations never inflate short events")
    ; Phase 2: format-specific fixtures.
    nextInput := "GET /api/orders 200 in 120ms" nl "GET /api/orders 200 in 480ms" nl "GET /api/orders 500 in 100ms"
    nextResult := UA_TC_Clean(nextInput, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(nextResult["repeated"] = 1 && InStr(nextResult["text"], "120-480ms")
        && InStr(nextResult["text"], "500 in 100ms"), "Next.js timings retain min/max and separate HTTP failures")
    goInput := "2026/11/28 15:22:01 level=error msg=connection_failed" nl "2026/11/28 15:22:02 level=error msg=connection_failed"
    goResult := UA_TC_Clean(goInput, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(goResult["repeated"] = 1 && InStr(goResult["text"], "15:22:02"), "Go-style timestamps and logfmt severity are recognized")
    shellError := "Error: database preparation failed" nl "At C:\src\scripts\start-dev.ps1:38 char:9" nl " + throw failure" nl " + CategoryInfo : OperationStopped" nl " + FullyQualifiedErrorId : TestError"
    shellResult := UA_TC_Clean(shellError nl shellError, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(shellResult["repeated"] = 1 && InStr(shellResult["text"], "FullyQualifiedErrorId : TestError"),
        "PowerShell diagnostics preserve command and error context")
    buildInput := "#5 transferring context: 1MB" nl "#5 transferring context: 2MB" nl "#5 transferring context: 3MB" nl "#5 transferring context: 4MB" nl "#5 DONE 0.9s" nl "#6 ERROR: failed"
    buildResult := UA_TC_Clean(buildInput, UA_TC_OptionsForPreset("Maximum Logs"))
    QC_Assert(buildResult["progress"] = 2 && InStr(buildResult["text"], "1MB") && InStr(buildResult["text"], "4MB")
        && InStr(buildResult["text"], "#5 DONE") && InStr(buildResult["text"], "#6 ERROR"),
        "BuildKit progress keeps boundary samples and terminal results")
    directoryText := "C:\Users\example\Documents\long-project-directory\src\checkout\"
    pathInput := "    at send (" directoryText "client.js:10:1)" nl "    at run (" directoryText "submit.js:15:2)" nl "    at fail (" directoryText "handler.js:19:3)"
    aliasResult := UA_TC_Clean(pathInput, Map("paths", true))
    QC_Assert(aliasResult["paths"] = 1 && InStr(aliasResult["text"], "{path P1} = " directoryText)
        && InStr(aliasResult["text"], "{path P1}handler.js:19:3") && StrLen(aliasResult["text"]) < StrLen(pathInput),
        "Maximum path aliases retain full reversible directory legend and source lines")
    exact := UA_TC_Clean(inputLogs, UA_TC_OptionsForPreset("Exact Log Cleanup"))
    QC_Assert(exact["repeated"] = 0, "Exact log grouping does not discard different timestamps or IDs")
    unknown := "ERROR failed" nl "unknown context A" nl "ERROR failed" nl "unknown context B"
    ambiguous := UA_TC_Clean(unknown, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(ambiguous["repeated"] = 0 && ambiguous["text"] = unknown,
        "Ambiguous multiline errors are not grouped")
    stackOne := "Error: test" nl "Specifically: x" nl nl "---- C:\test.ahk" nl "   123: action()"
    stackTwo := "Error: test" nl "Specifically: x" nl nl "---- C:\test.ahk" nl "   124: action()"
    stackResult := UA_TC_Clean(stackOne nl stackTwo nl stackOne, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(stackResult["repeated"] = 1 && InStr(stackResult["text"], "124: action()"),
        "AHK diagnostic blocks are grouped only when their source frames match")
    browserEvent := "6003-a.js:1 Select is changing from uncontrolled to controlled."
    browserResult := UA_TC_Clean(browserEvent nl browserEvent, UA_TC_OptionsForPreset("AI-ready Logs"))
    QC_Assert(browserResult["repeated"] = 1, "Repeated browser console events are compacted")
    filterResult := UA_TC_Clean("INFO ready" nl "unknown context" nl "DEBUG trace" nl "WARN retry" nl "ERROR failed",
        UA_TC_OptionsForPreset("Errors and Warnings"))
    QC_Assert(InStr(filterResult["text"], "unknown context") && InStr(filterResult["text"], "INFO ready")
        && !InStr(filterResult["text"], "DEBUG trace") && InStr(filterResult["text"], "WARN retry"),
        "Severity filtering retains unknown context and ambiguous parent events")
    codeInput := '    let x = "a  b";  ' nl "    x++; " nl
    codeResult := UA_TC_Clean(codeInput, UA_TC_OptionsForPreset("Code Cleanup"))
    QC_Assert(codeResult["text"] = '    let x = "a  b";' nl "    x++;" nl,
        "Code Cleanup retains indentation and internal string spacing")
    textResult := UA_TC_Clean("  one   two  " nl "one two" nl "One two", UA_TC_OptionsForPreset("General Text"))
    QC_Assert(textResult["text"] == "one two" nl "One two", "General Text reuses whitespace cleanup and case-sensitive exact deduplication")
    ansiResult := UA_TC_Clean(Chr(27) "[31mERROR" Chr(27) "[0m", Map("ansi", true))
    QC_Assert(ansiResult["text"] = "ERROR", "ANSI terminal formatting is removed")
    masked := UA_TC_MaskSecrets('{"password":"exampleSecret","status":401}' nl "Authorization: Bearer testToken" nl "https://x.test/?token=abcdef&status=500")
    QC_Assert(InStr(masked, '"password":"[REDACTED]"') && !InStr(masked, "exampleSecret")
        && !InStr(masked, "testToken") && !InStr(masked, "abcdef") && InStr(masked, "status=500"),
        "Best-effort redaction preserves JSON quoting and diagnostic status")
    nonLatin := UA_TC_Clean("English 中文 café 123", Map("nonlatin", true))
    QC_Assert(nonLatin["text"] = "English  café 123", "Non-Latin letter removal preserves Latin letters and numbers")
    translated := UA_TC_Translate("File 中文 / 中文 401", "zh-CN", QC_TestCleanupRequest, (*) => 0)
    QC_Assert(translated = "File [中文:translated] / [中文:translated] 401",
        "Translation reuses request callback and preserves surrounding text without live network")
}

QC_TestRun() {
    QC_TestTextCleanup()
    local := UA_QC_DefaultSettings()
    QC_Assert(local["mode"] = "local", "Unconfigured capture retains local Inbox")
    QC_Assert(local["simpleCloseAfterSave"] = "1", "Quick Note closes after simple save by default")
    QC_Assert(local["scratchWidth"] = "350" && local["scratchAutoHide"] = "1"
        && local["scratchHideDelay"] = "500" && local["scratchPinned"] = "0"
        && local["scratchEdge"] = "auto", "Scratchpad defaults preserve previous behavior")
    QC_Assert(InStr(UA_QC_TargetDir(local), "TestData\Inbox") > 0, "Local Inbox path remains stable")

    rejected := false
    try UA_QC_InboxSubfolder("Inbox\..\Other")
    catch
        rejected := true
    QC_Assert(rejected, "Path traversal is rejected")
    rejected := false
    try UA_QC_InboxSubfolder(".obsidian\plugins")
    catch
        rejected := true
    QC_Assert(rejected, "Internal Obsidian folder is rejected")

    capture := Map("when", "2026-11-08 12:34:56",
        "note", "First line`nSecond line",
        "selected", "Selected text", "clipboard", "",
        "paths", ["C:\example.txt"],
        "source", Map("exe", "notepad.exe", "title", "Draft", "folder", ""))
    first := UA_QC_Store(capture)
    QC_Assert(FileExist(first), "Capture saved as an individual Markdown file")
    content := FileRead(first, "UTF-8")
    QC_Assert(InStr(content, "capture_id: Capture-")
        && InStr(content, "First line`nSecond line")
        && InStr(content, "## Selected text"), "Captured content and metadata are preserved")
    QC_Assert(!InStr(content, "## Clipboard text"), "Clipboard content is not implicitly persisted")
    second := UA_QC_Store(capture)
    QC_Assert(first != second && FileExist(first) && FileExist(second),
        "Distinct captures never overwrite earlier content")

    customLocal := A_ScriptDir "\CustomLocalInbox"
    customDefault := Map("mode", "local", "localFolder", customLocal,
        "vault", "", "inbox", "Inbox")
    UA_QC_SaveSettings(customDefault)
    savedDefault := UA_QC_ReadSettings()
    QC_Assert(savedDefault["mode"] = "local"
        && savedDefault["localFolder"] = customLocal
        && savedDefault["simpleCloseAfterSave"] = "1",
        "Local Inbox and default close-on-save setting persist")
    customFile := UA_QC_Store(capture)
    QC_Assert(InStr(customFile, customLocal "\") = 1 && FileExist(customFile),
        "Local captures use the configured Unified Assist Inbox")
    taskCapture := Map("when", "2026-11-08 12:50:00", "note", "Buy groceries",
        "selected", "", "clipboard", "", "paths", [])
    savedTask := UA_QC_AppendToInbox(taskCapture)
    savedAgain := UA_QC_AppendToInbox(taskCapture)
    QC_Assert(savedTask["path"] = customLocal "\Inbox.md" && savedAgain["path"] = savedTask["path"]
        && savedTask["kind"] = "task", "QuickNotes share one local Inbox.md")
    inboxText := FileRead(savedTask["path"], "UTF-8")
    QC_Assert(InStr(inboxText, "## " FormatTime(, "yyyy-MM-dd"))
        && (StrLen(inboxText) - StrLen(StrReplace(inboxText, "- [ ] Buy groceries")))
            = 2 * StrLen("- [ ] Buy groceries"),
        "Short QuickNotes append two tasks to one dated group")
    longCapture := Map("when", "2026-11-08 12:51:02",
        "note", "Long paragraph`nSecond paragraph", "selected", "",
        "clipboard", "", "paths", [])
    savedLong := UA_QC_AppendToInbox(longCapture)
    QC_Assert(savedLong["path"] = savedTask["path"] && savedLong["kind"] = "note"
        && InStr(FileRead(savedLong["path"], "UTF-8"), "Long paragraph`nSecond paragraph"),
        "Multiline QuickNotes append full text to the same file")

    old := UA_GetInboxDir() "\Inbox-2026-11-08.md"
    FileAppend("`n---`n## Capture - 2026-11-08 10:00:00`nOlder data", old, "UTF-8")
    fakeVault := A_ScriptDir "\MockVault"
    DirCreate(fakeVault)
    rejected := false
    try UA_QC_SaveSettings(Map("mode", "obsidian", "vault", fakeVault, "inbox", "Inbox"))
    catch
        rejected := true
    QC_Assert(rejected, "An uninitialized folder is not accepted as an Obsidian vault")
    DirCreate(fakeVault "\.obsidian")
    next := Map("mode", "obsidian", "localFolder", customLocal,
        "vault", fakeVault, "inbox", "00_Inbox")
    UA_QC_SaveSettings(next)
    restored := UA_QC_ReadSettings()
    QC_Assert(restored["mode"] = "obsidian" && restored["inbox"] = "00_Inbox",
        "Obsidian destination survives settings reload")
    third := UA_QC_Store(capture)
    QC_Assert(InStr(third, fakeVault "\00_Inbox\") = 1 && FileExist(third),
        "Capture writes directly inside the configured vault Inbox")
    vaultTask := UA_QC_AppendToInbox(taskCapture)
    QC_Assert(vaultTask["path"] = fakeVault "\00_Inbox\Inbox.md"
        && FileExist(vaultTask["path"]), "QuickNote obeys configured Obsidian Inbox destination")
    QC_Assert(FileExist(old) && FileExist(first) && FileExist(second)
        && FileExist(customFile), "Old and custom local captures remain untouched")
    QC_Assert(UA_QC_StorageDirs().Length = 3,
        "Viewer discovers original Inbox, custom local Inbox and Obsidian Inbox")
    next["mode"] := "local"
    next["simpleMode"] := "local"
    next["advancedMode"] := "obsidian"
    next["simpleSelected"] := "0"
    next["simpleFiles"] := "1"
    next["simpleCloseAfterSave"] := "0"
    next["advancedSelected"] := "1"
    next["advancedFiles"] := "0"
    next["advancedClipboard"] := "1"
    next["advancedScreenshot"] := "0"
    UA_QC_SaveSettings(next)
    independent := UA_QC_ReadSettings()
    QC_Assert(independent["simpleMode"] = "local"
        && independent["advancedMode"] = "obsidian"
        && independent["simpleSelected"] = "0"
        && independent["simpleCloseAfterSave"] = "0"
        && independent["advancedScreenshot"] = "0",
        "Separate simple and advanced settings persist without changing each other")
    QC_Assert(InStr(UA_QC_TargetDir(independent, "quick"), customLocal "\") = 1
        || UA_QC_TargetDir(independent, "quick") = customLocal,
        "Simple capture resolves configured local destination")
    QC_Assert(InStr(UA_QC_TargetDir(independent, "detailed"), fakeVault "\00_Inbox") = 1,
        "Advanced capture resolves a different Obsidian destination")
    independentSimpleFile := UA_QC_Store(capture, 0, "", "quick")
    independentAdvancedFile := UA_QC_Store(capture, 0, "", "detailed")
    QC_Assert(InStr(independentSimpleFile, customLocal "\") = 1
        && InStr(independentAdvancedFile, fakeVault "\00_Inbox\") = 1,
        "The same storage engine writes each capture to its own mode destination")
    ; A missing advanced vault must not break the independent simple Inbox.
    DirDelete(fakeVault "\.obsidian")
    simpleOfflineFile := UA_QC_Store(capture, 0, "", "quick")
    QC_Assert(FileExist(simpleOfflineFile),
        "Simple local capture works even when advanced Obsidian vault is offline")
    advancedRejected := false
    try UA_QC_Store(capture, 0, "", "detailed")
    catch
        advancedRejected := true
    QC_Assert(advancedRejected,
        "Offline advanced vault fails visibly instead of redirecting into local Inbox")
    DirCreate(fakeVault "\.obsidian")
    QC_Assert(UA_QC_StorageDirs().Length = 3,
        "Changing the defaults retains saved local and Obsidian Inbox folders")
    ; Each mode can save to a separate subfolder of the same Obsidian vault.
    next["simpleMode"] := "obsidian"
    next["simpleCloseAfterSave"] := "1"
    next["advancedMode"] := "obsidian"
    next["simpleInbox"] := "Folder_A\Simple"
    next["advancedInbox"] := "Folder_B\Advanced"
    UA_QC_SaveSettings(next)
    separateFolders := UA_QC_ReadSettings()
    QC_Assert(separateFolders["simpleInbox"] = "Folder_A\Simple"
        && separateFolders["advancedInbox"] = "Folder_B\Advanced",
        "Simple and advanced Obsidian folders persist independently")
    simpleVaultFile := UA_QC_Store(capture, 0, "", "quick")
    advancedVaultFile := UA_QC_Store(capture, 0, "", "detailed")
    QC_Assert(InStr(simpleVaultFile, fakeVault "\Folder_A\Simple\") = 1
        && InStr(advancedVaultFile, fakeVault "\Folder_B\Advanced\") = 1
        && FileExist(simpleVaultFile) && FileExist(advancedVaultFile),
        "Simple and advanced captures save in their own Obsidian subfolders")
    QC_Assert(UA_QC_StorageDirs().Length = 4,
        "Embedded Inbox viewer indexes both Obsidian subfolders and local Inboxes")
    rejected := false
    next["advancedInbox"] := "Folder_B\..\Escape"
    try UA_QC_SaveSettings(next)
    catch
        rejected := true
    QC_Assert(rejected, "Unsafe advanced Obsidian folder is rejected")
    next["simpleMode"] := "local"
    next["advancedInbox"] := "00_Inbox"
    next["simpleInbox"] := "00_Inbox"
    UA_QC_SaveSettings(next)

    ; Unified Win+A QuickNote uses the same individual capture payload and
    ; never pulls clipboard text or maintains a separate daily-Inbox writer.
    testQuickNote := Gui(, "QuickNote 9001")
    testQuickEdit := testQuickNote.Add("Edit", "Multi WantTab", "Unified draft")
    NoteGuis[9001] := testQuickNote
    NoteEdits[9001] := testQuickEdit
    UA_QN_Sessions[9001] := Map("when", "2026-11-08 12:34:56",
        "source", Map("exe", "explorer.exe", "title", "Files", "folder", "",
            "selection", ["C:\sample.txt"]),
        "selected", "Source excerpt",
        "preferences", Map("simpleSelected", "1", "simpleFiles", "1"))
    unified := UA_QuickNote_BuildCapture(9001)
    QC_Assert(unified["note"] = "Unified draft"
        && unified["selected"] = "Source excerpt"
        && unified["paths"].Length = 1 && unified["clipboard"] = "",
        "QuickNote builds the Simple Capture payload with selected source content")
    QC_Assert(UA_QuickNote_HasContent(unified),
        "QuickNote's unified capture recognizes note content")
    key1 := UA_QuickNote_SimpleSaveKey(unified, customLocal "\Inbox.md")
    key2 := UA_QuickNote_SimpleSaveKey(unified, customLocal "\Inbox.md")
    QC_Assert(key1 = key2, "Unchanged QuickNote content and destination reuse the same save key")
    edited := unified.Clone()
    edited["note"] := unified["note"] " edited"
    QC_Assert(UA_QuickNote_SimpleSaveKey(edited, customLocal "\Inbox.md") != key1,
        "Editing the QuickNote allows a new Inbox save")
    QC_Assert(UA_QuickNote_SimpleSaveKey(unified, fakeVault "\00_Inbox\Inbox.md") != key1,
        "Changing the QuickNote destination allows a new Inbox save")
    UA_QN_Sessions[9001]["preferences"] := Map("simpleSelected", "0", "simpleFiles", "0")
    minimal := UA_QuickNote_BuildCapture(9001)
    QC_Assert(minimal["selected"] = "" && minimal["paths"].Length = 0,
        "QuickNote respects Simple Capture source-inclusion settings")
    ; Context routing is scoped to registered note windows and their Edit HWNDs.
    QC_Assert(UA_QN_MenuTarget(testQuickNote.Hwnd) = 9001
        && UA_QN_MenuTarget(testQuickEdit.Hwnd) = 9001
        && UA_QN_MenuTarget(0, testQuickEdit.Hwnd) = 9001
        && UA_QN_MenuTarget(0) = 0,
        "Quick Note context routing recognizes its window and edit only")
    QC_Assert(UA_QN_RightDown(0, 0, 0x204, testQuickEdit.Hwnd) = 0,
        "Quick Note suppresses native right-button down for its editor")
    dockCommand := UA_QN_DockNote.Bind(9001)
    menuItems := [["Dock as Scratchpad", dockCommand, true], ["Disabled", dockCommand, false], ["Cancel", 0, true]]
    QC_Assert(UA_QN_MenuAction(menuItems, 1) = dockCommand
        && !UA_QN_MenuAction(menuItems, 2) && !UA_QN_MenuAction(menuItems, 3)
        && !UA_QN_MenuAction(menuItems, 0) && !UA_QN_MenuAction(menuItems, 4),
        "Native menu command resolves exactly one enabled action, never a canceled or disabled action")

    ; Draft storage is isolated from the user's local scratchpad.
    QC_Assert(UA_QN_AppendText("", "new") = "new"
        && UA_QN_AppendText("old", "") = "old"
        && UA_QN_AppendText("old", "new") = "old" Chr(13) Chr(10) Chr(13) Chr(10) "new",
        "Scratchpad append preserves both notes with one separator")
    QC_Assert(UA_QN_WriteDraft("First draft") && FileRead(UA_QN_DraftPath(), "UTF-8") = "First draft",
        "Scratchpad creates a separate local draft")
    QC_Assert(UA_QN_WriteDraft("Updated draft") && FileRead(UA_QN_DraftPath(), "UTF-8") = "Updated draft",
        "Scratchpad replaces its draft without appending Inbox entries")
    QC_Assert(UA_QN_ClearDraft() && !FileExist(UA_QN_DraftPath()),
        "Scratchpad draft is removed after explicit completion")

    testQuickEdit.Value := "one teh two"
    originalNoteText := UA_QN_ReadEdit(9001)
    clipboardBeforeSpell := A_Clipboard
    UA_QN_ApplySpelling(9001, testQuickEdit.Hwnd, originalNoteText, 4, 7, "the")
    QC_Assert(UA_QN_ReadEdit(9001) == "one the two" && A_Clipboard == clipboardBeforeSpell,
        "Note spelling replaces only the selected span without touching clipboard")
    staleRejected := false
    try UA_QN_ApplySpelling(9001, testQuickEdit.Hwnd, originalNoteText, 4, 7, "other")
    catch
        staleRejected := true
    QC_Assert(staleRejected && UA_QN_ReadEdit(9001) == "one the two",
        "Spelling review rejects stale note contents")

    ; Scratchpad settings survive older capture-only saves and validate ranges.
    scratchConfig := UA_QC_ReadSettings(false)
    scratchConfig["scratchWidth"] := "480"
    scratchConfig["scratchEdge"] := "left"
    scratchConfig["scratchAutoHide"] := "0"
    scratchConfig["scratchHideDelay"] := "900"
    scratchConfig["scratchPinned"] := "1"
    UA_QC_SaveSettings(scratchConfig)
    scratchRead := UA_QC_ReadScratchSettings()
    QC_Assert(scratchRead["scratchWidth"] = "480" && scratchRead["scratchEdge"] = "left"
        && scratchRead["scratchAutoHide"] = "0" && scratchRead["scratchHideDelay"] = "900"
        && scratchRead["scratchPinned"] = "1", "Scratchpad settings round trip")
    legacyCaptureSettings := UA_QC_ReadSettings(false)
    for scratchField, scratchIniKey in UA_QC_ScratchFields()
        legacyCaptureSettings.Delete(scratchField)
    UA_QC_SaveSettings(legacyCaptureSettings)
    QC_Assert(UA_QC_ReadScratchSettings()["scratchWidth"] = "480", "Older capture saves preserve Scratchpad settings")
    invalidScratch := scratchRead.Clone(), invalidScratch["scratchWidth"] := "199"
    invalidRejected := false
    try UA_QC_ValidateScratchSettings(invalidScratch)
    catch
        invalidRejected := true
    QC_Assert(invalidRejected, "Out-of-range Scratchpad width is rejected")
    invalidScratch := scratchRead.Clone(), invalidScratch["scratchHideDelay"] := "5.5"
    invalidRejected := false
    try UA_QC_ValidateScratchSettings(invalidScratch)
    catch
        invalidRejected := true
    QC_Assert(invalidRejected, "Fractional Scratchpad delay is rejected")
    scratchWork := Map("left", -1920, "right", 0, "top", 0, "bottom", 1040)
    scratchBounds := UA_QN_DockBounds(scratchWork, scratchRead)
    QC_Assert(scratchBounds[1] = -1920 && scratchBounds[3] = 480 && scratchBounds[4] = 1040,
        "Configured left edge and width work on negative-origin displays")
    scratchRead["scratchEdge"] := "right"
    QC_Assert(UA_QN_DockBounds(scratchWork, scratchRead)[1] = -480, "Configured right edge positions against work area")
    scratchRead["scratchEdge"] := "auto"
    QC_Assert(UA_QN_DockBounds(scratchWork, scratchRead, "left")[1] = -1920, "Auto edge follows left-edge trigger")

    ; Dispatch the actual dock command against a live editor and verify the
    ; original HWND, note text and physical placement, not only a callback flag.
    testQuickNote.Show("w400 h200")
    originalBounds := UA_FL_WindowRect(testQuickNote.Hwnd)
    originalHwnd := testQuickNote.Hwnd
    QC_Assert(UA_QN_RunMenuAction(UA_QN_MenuAction(menuItems, 1)), "Dock command dispatch completes")
    dockedBounds := UA_FL_WindowRect(originalHwnd)
    dockedWork := UA_FL_WorkAreaFor(originalHwnd)
    QC_Assert(UA_QN_DockedId = 9001 && NoteGuis[9001].Hwnd = originalHwnd
        && UA_QN_ReadEdit(9001) == "one the two" && FileExist(UA_QN_DraftPath())
        && dockedBounds["bottom"] - dockedBounds["top"] = dockedWork["bottom"] - dockedWork["top"]
        && dockedBounds["left"] = dockedWork["left"] && UA_QN_DockPinned,
        "Dock menu command converts the existing window, preserves text, and fills the monitor work area")
    scratchRead["scratchEdge"] := "right", scratchRead["scratchWidth"] := "550", scratchRead["scratchPinned"] := "0"
    UA_QN_ApplyScratchSettings(scratchRead)
    adjustedBounds := UA_FL_WindowRect(originalHwnd)
    QC_Assert(adjustedBounds["right"] = dockedWork["right"] && !UA_QN_DockPinned
        && adjustedBounds["right"] - adjustedBounds["left"] = Min(550, dockedWork["right"] - dockedWork["left"]),
        "Applying settings repositions the existing panel and updates default pin")
    UA_QN_Undock(9001)
    restoredBounds := UA_FL_WindowRect(originalHwnd)
    QC_Assert(!UA_QN_DockedId && !FileExist(UA_QN_DraftPath())
        && restoredBounds["left"] = originalBounds["left"] && restoredBounds["top"] = originalBounds["top"]
        && restoredBounds["right"] = originalBounds["right"] && restoredBounds["bottom"] = originalBounds["bottom"],
        "Undock restores the original floating bounds and clears the docked draft")

    testQuickNote.Destroy()
    NoteGuis.Delete(9001)
    NoteEdits.Delete(9001)
    UA_QN_Sessions.Delete(9001)

    markdown := UA_QC_RenderMarkdown(capture, "Capture-test", "Capture-test.png")
    QC_Assert(InStr(markdown, "![](_attachments/Capture-test.png)"),
        "Screenshot links are relative to the vault note")
    ; Phase 2: QuickAdd settings do not change the normal local default.
    next["quickAddCli"] := "C:\Tools\Obsidian.com"
    next["quickAddVault"] := "my-vault-id"
    next["quickAddTemplates"] := "_System\_Templates"
    UA_QC_SaveSettings(next)
    qaSettings := UA_QC_ReadSettings()
    QC_Assert(qaSettings["quickAddCli"] = "C:\Tools\Obsidian.com"
        && qaSettings["quickAddVault"] = "my-vault-id"
        && qaSettings["quickAddTemplates"] = "_System\_Templates",
        "QuickAdd CLI and template settings persist independently of local capture")

    templateDir := fakeVault "\_System\_Templates"
    DirCreate(templateDir)
    FileAppend("# {{VALUE}}", templateDir "\Feature.md", "UTF-8-RAW")
    localTemplates := UA_QA_LocalTemplates()
    QC_Assert(localTemplates.Length = 1
        && localTemplates[1]["path"] = "_System/_Templates/Feature.md",
        "Vault template files are discovered without copying their content")

    listed := '[{"name":"Add task","id":"task-id","type":"Capture","currentNote":"none","writes":{"target":"Projects/00_tasks.md"}},{"name":"Meeting","id":"meeting-id","type":"Template","currentNote":"optional","writes":{"template":"Templates/Meeting.md"}}]'
    choices := UA_QA_ParseChoices(listed)
    QC_Assert(choices.Length = 2 && choices[1]["id"] = "task-id"
        && choices[2]["type"] = "Template",
        "QuickAdd structured choice listing supports capture and template workflows")
    ndjson := '{"name":"Task","type":"Capture"}' "`n" '{"name":"Journal","type":"Capture"}'
    ndChoices := UA_QA_ParseChoices(ndjson)
    QC_Assert(ndChoices.Length = 2, "QuickAdd newline-separated JSON listing is supported")

    value := UA_QA_FormatValue(Map("note", "Idea", "selected", "Selection",
        "clipboard", "Copied", "paths", ["C:\example.txt"]))
    QC_Assert(InStr(value, "Idea") && InStr(value, "Selection")
        && InStr(value, "Copied") && InStr(value, "C:\example.txt"),
        "QuickAdd receives all opted-in text sources without modifying templates")
    rejected := false
    try UA_QC_InboxSubfolder("..\OtherTemplates")
    catch
        rejected := true
    QC_Assert(rejected, "Vault template folder traversal is rejected")
    QC_Assert(UA_QA_UrlEncode("My Vault/Project") = "My%20Vault%2FProject",
        "Obsidian native URI navigation encodes vault names and paths correctly")
    pending := UA_QC_Store(capture)
    archived := UA_QA_ArchiveBackup(pending, A_ScriptDir "\ArchivedCaptures")
    QC_Assert(!FileExist(pending) && FileExist(archived)
        && InStr(FileRead(archived, "UTF-8"), "First line"),
        "Confirmed QuickAdd source note is archived without losing its text")
}
'@
    [IO.File]::WriteAllText((Join-Path $testRoot 'Capture.Tests.ahk'), $main + "`r`n" + $checks, $utf8)
    $process = Start-Process -FilePath $AhkPath -ArgumentList ('"' + (Join-Path $testRoot 'Capture.Tests.ahk') + '"') -NoNewWindow -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "AHK Quick Capture tests failed with exit code $($process.ExitCode)." }
} finally {
    Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
}
