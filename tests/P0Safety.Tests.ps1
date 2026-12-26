param([string]$AhkPath)
$ErrorActionPreference = 'Stop'
if (-not $AhkPath) {
    $AhkPath = @(
        "$env:LOCALAPPDATA\Programs\AutoHotkey\v2\AutoHotkey64.exe"
        "$env:ProgramFiles\AutoHotkey\v2\AutoHotkey64.exe"
    ) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
}
if (-not $AhkPath -or -not (Test-Path -LiteralPath $AhkPath -PathType Leaf)) {
    throw 'AutoHotkey v2 executable not found. Supply -AhkPath.'
}
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$source = Join-Path $repo '1- Running'
$root = Join-Path $env:TEMP ('UA-P0Safety-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $root
Copy-Item -LiteralPath (Join-Path $source 'Modules'), (Join-Path $source 'Lib') -Destination $root -Recurse
$utf8 = [Text.UTF8Encoding]::new($false)
$sharedPath = Join-Path $root 'Modules\sharedUtils.ahk'
$shared = [IO.File]::ReadAllText($sharedPath)
$shared = $shared.Replace('A_MyDocuments "\UnifiedAssist"', 'A_ScriptDir "\TestData"')
[IO.File]::WriteAllText($sharedPath, $shared, $utf8)
$master = [IO.File]::ReadAllText((Join-Path $source 'Unified-Assist-v2.ahk'))
$master = $master.Replace('#SingleInstance Force', '#SingleInstance Off')
if (-not $master.Contains('Tray := A_TrayMenu')) { throw 'Master entry point has changed.' }
$master = $master.Replace('Tray := A_TrayMenu', "UA_P0Safety_Run()`r`nExitApp()`r`nTray := A_TrayMenu")
$tests = @'

UA_P0Safety_Check(value, title) {
    if !value
        throw Error(title)
    FileAppend("PASS " title Chr(10), "*")
}
UA_P0Safety_Fails(callback) {
    try callback.Call()
    catch
        return true
    return false
}
UA_P0Safety_SetFileDropClipboard(paths) {
    size := 20 + 2
    for path in paths
        size += (StrLen(path) + 1) * 2
    hMem := DllCall("GlobalAlloc", "UInt", 0x42, "UPtr", size, "Ptr")
    if !hMem
        throw Error("GlobalAlloc failed")
    hDrop := DllCall("GlobalLock", "Ptr", hMem, "Ptr")
    if !hDrop {
        DllCall("GlobalFree", "Ptr", hMem)
        throw Error("GlobalLock failed")
    }
    NumPut("UInt", 20, hDrop, 0)
    NumPut("Int", 1, hDrop, 16)
    offset := 20
    for path in paths {
        StrPut(path, hDrop + offset, "UTF-16")
        offset += (StrLen(path) + 1) * 2
    }
    NumPut("UShort", 0, hDrop, offset)
    DllCall("GlobalUnlock", "Ptr", hMem)
    if !DllCall("OpenClipboard", "Ptr", 0, "Int") {
        DllCall("GlobalFree", "Ptr", hMem)
        throw Error("OpenClipboard failed")
    }
    try {
        DllCall("EmptyClipboard")
        if !DllCall("SetClipboardData", "UInt", 15, "Ptr", hMem, "Ptr")
            throw Error("SetClipboardData failed")
    } finally DllCall("CloseClipboard")
}
UA_P0Safety_Run() {
    global UA_ClipQueue, UA_Floater_Config, UA_Settings_Bindings
    try {
        root := A_ScriptDir "\Fixtures"
        DirCreate(root)

        ; PowerShell worker boundary: reject arbitrary scripts and unsafe quoting.
        UA_P0Safety_Check(UA_PS_Quote("C:\A B\file.json") == '"C:\A B\file.json"', "PowerShell quotes path arguments")
        UA_P0Safety_Check(UA_P0Safety_Fails((*) => UA_PS_Worker("..\external.ps1")),
            "PowerShell rejects arbitrary worker scripts")
        UA_P0Safety_Check(UA_P0Safety_Fails((*) => UA_PS_Quote('bad"argument')),
            "PowerShell rejects unsafe quoted arguments")
        UA_P0Safety_Check(InStr(UA_PS_Worker("localai"), "LocalAIWorker.ps1") > 0,
            "Local AI uses a fixed bundled PowerShell worker")
        UA_P0Safety_Check(InStr(UA_PS_WorkerCommand("localai", root "\request.json", root "\response.json"), "-RequestPath") > 0,
            "Local AI worker accepts only fixed request/response path arguments")

        ; Ungroup one level only, including hidden files and nested folders.
        container := root "\A"
        DirCreate(container "\child\grandchild")
        FileAppend("nested", container "\child\grandchild\deep.txt")
        FileAppend("loose", container "\top.txt")
        plan := UA_UnpackFolderPlan(container)
        UA_P0Safety_Check(plan["moves"].Length = 2, "Unpack includes immediate children only")
        UA_P0Safety_Check(UA_UnpackFolderApply(plan) = 2, "Unpack moves two immediate children")
        UA_P0Safety_Check(!DirExist(container), "Successful unpack removes empty wrapper")
        UA_P0Safety_Check(FileRead(root "\child\grandchild\deep.txt") = "nested",
            "Nested subfolder hierarchy preserved")
        UA_P0Safety_Check(FileRead(root "\top.txt") = "loose", "Loose file moved one level")

        DirCreate(root "\B")
        FileAppend("new", root "\B\top.txt")
        UA_P0Safety_Check(UA_P0Safety_Fails((*) => UA_UnpackFolderPlan(root "\B")),
            "Ungroup refuses to overwrite existing parent file")
        UA_P0Safety_Check(FileRead(root "\top.txt") = "loose"
            && FileRead(root "\B\top.txt") = "new",
            "Ungroup conflict preserves both files")
        DirCreate(root "\empty-wrapper")
        emptyPlan := UA_UnpackFolderPlan(root "\empty-wrapper")
        UA_P0Safety_Check(emptyPlan["moves"].Length = 0
            && UA_UnpackFolderApply(emptyPlan) = 0
            && !DirExist(root "\empty-wrapper"), "Empty wrapper unpacks safely")

        ; Simplify Structure promotes the only child folder, not its contents.
        wrapper := root "\SingleChildWrapper"
        DirCreate(wrapper "\KeepMyName\Nested")
        FileAppend("safe", wrapper "\KeepMyName\Nested\keep.txt")
        simplePlan := UA_SimplifyFolderPlan(wrapper)
        simplePreview := UA_SimplifySingleChild([wrapper], true)
        UA_P0Safety_Check(IsObject(simplePreview)
            && simplePreview["plans"].Length = 1 && simplePreview["mode"] = 1
            && DirExist(wrapper), "Simplify preview does not move folders")
        UA_P0Safety_Check(IsObject(simplePlan)
            && simplePlan["destination"] = root "\KeepMyName",
            "Simplify plans promotion of only child folder")
        UA_P0Safety_Check(UA_SimplifyFolderApply(simplePlan)
            && !DirExist(wrapper) && FileExist(root "\KeepMyName\Nested\keep.txt"),
            "Simplify preserves child name and nested contents")

        mixed := root "\MixedWrapper"
        DirCreate(mixed "\Child")
        FileAppend("extra", mixed "\note.txt")
        UA_P0Safety_Check(!IsObject(UA_SimplifyFolderPlan(mixed))
            && FileExist(mixed "\note.txt"),
            "Simplify skips parent containing a file beside child folder")
        emptyWrapper := root "\EmptyWrapper"
        DirCreate(emptyWrapper)
        UA_P0Safety_Check(!IsObject(UA_SimplifyFolderPlan(emptyWrapper)),
            "Simplify skips empty folders")
        collided := root "\CollisionWrapper"
        DirCreate(collided "\KeepMyName")
        UA_P0Safety_Check(UA_P0Safety_Fails((*) => UA_SimplifyFolderPlan(collided))
            && DirExist(collided "\KeepMyName"),
            "Simplify refuses destination name collisions")
        racing := root "\ChangedWrapper"
        DirCreate(racing "\One")
        changedPlan := UA_SimplifyFolderPlan(racing)
        FileAppend("arrived", racing "\extra.txt")
        UA_P0Safety_Check(UA_P0Safety_Fails((*) => UA_SimplifyFolderApply(changedPlan))
            && DirExist(racing "\One") && FileExist(racing "\extra.txt"),
            "Simplify refuses changes made after planning")

        ; Depth-based ungrouping keeps the selected root and removes 1/2/3/all layers.
        for depth in [1, 2, 3, 0] {
            source := root "\Flatten" (depth = 0 ? "All" : depth)
            DirCreate(source "\A\B\C")
            FileAppend("payload", source "\A\B\C\one.txt")
            plan := UA_FlattenFolderPlan(source, depth)
            previewBatch := UA_FlattenFolders([source], depth, true)
            UA_P0Safety_Check(IsObject(previewBatch) && previewBatch["mode"] = 2
                && previewBatch["plans"].Length = 1
                && FileExist(source "\A\B\C\one.txt"),
                "Ungroup before/after preview is read-only at depth " depth)
            expected := depth = 1 ? source "\B\C\one.txt"
                : depth = 2 ? source "\C\one.txt" : source "\one.txt"
            UA_P0Safety_Check(plan["moves"].Length = 1
                && plan["moves"][1]["destination"] = expected,
                "Ungroup plans correct path removal depth " depth)
            UA_P0Safety_Check(UA_FlattenFolderApply(plan) = 1
                && FileExist(expected) && DirExist(source)
                && !FileExist(source "\A\B\C\one.txt"),
                "Ungroup moves a file at depth " depth " without deleting root")
        }

        deep := root "\FlattenCustomDepth"
        DirCreate(deep "\A\B\C\D\E")
        FileAppend("deep", deep "\A\B\C\D\E\file.txt")
        deeperPlan := UA_FlattenFolderPlan(deep, 4)
        UA_P0Safety_Check(deeperPlan["moves"].Length = 1
            && deeperPlan["moves"][1]["destination"] = deep "\E\file.txt",
            "Numeric ungroup depth accepts values beyond 1-3")
        UA_P0Safety_Check(UA_FlattenFolderApply(deeperPlan) = 1
            && FileExist(deep "\E\file.txt"),
            "Four-level ungroup uses guarded move implementation")
        UA_P0Safety_Check(UA_P0Safety_Fails((*) => UA_FlattenFolderPlan(deep, -1))
            && UA_P0Safety_Fails((*) => UA_FlattenFolderPlan(deep, 1000)),
            "Ungroup rejects depth outside 0-999")

        ; Different branches may merge only if their file destinations stay unique.
        branched := root "\FlattenBranches"
        DirCreate(branched "\One")
        DirCreate(branched "\Two")
        FileAppend("first", branched "\One\first.txt")
        FileAppend("second", branched "\Two\second.txt")
        UA_P0Safety_Check(UA_FlattenFolderApply(UA_FlattenFolderPlan(branched, 0)) = 2
            && FileExist(branched "\first.txt") && FileExist(branched "\second.txt"),
            "Ungroup safely combines different branches with unique filenames")
        conflicts := root "\FlattenConflict"
        DirCreate(conflicts "\A")
        DirCreate(conflicts "\B")
        FileAppend("a", conflicts "\A\name.txt")
        FileAppend("b", conflicts "\B\name.txt")
        UA_P0Safety_Check(UA_P0Safety_Fails((*) => UA_FlattenFolderPlan(conflicts, 0))
            && FileExist(conflicts "\A\name.txt") && FileExist(conflicts "\B\name.txt"),
            "Ungroup detects same-name collisions before moving anything")
        existingFile := root "\FlattenExistingFile"
        DirCreate(existingFile "\Sub")
        FileAppend("original", existingFile "\same.txt")
        FileAppend("nested", existingFile "\Sub\same.txt")
        UA_P0Safety_Check(UA_P0Safety_Fails((*) => UA_FlattenFolderPlan(existingFile, 1))
            && FileRead(existingFile "\same.txt") = "original",
            "Ungroup refuses to overwrite an existing root file")
        emptyBranch := root "\FlattenEmpty"
        DirCreate(emptyBranch "\Outer\Empty")
        emptyPlan := UA_FlattenFolderPlan(emptyBranch, 1)
        UA_P0Safety_Check(UA_FlattenFolderApply(emptyPlan) = 0
            && DirExist(emptyBranch "\Empty"),
            "Ungroup preserves empty leaf directories at new depth")
        changed := root "\FlattenChanged"
        DirCreate(changed "\A")
        FileAppend("one", changed "\A\one.txt")
        changedPlan := UA_FlattenFolderPlan(changed, 1)
        FileAppend("two", changed "\A\two.txt")
        UA_P0Safety_Check(UA_P0Safety_Fails((*) => UA_FlattenFolderApply(changedPlan))
            && FileExist(changed "\A\one.txt"),
            "Ungroup refuses structural changes after preview")

        ; Named extraction atomically reserves a separate destination.
        DirCreate(root "\Bundle")
        FileAppend("existing", root "\Bundle\keep.txt")
        unique := UA_Archive_CreateUniqueFolder(root "\Bundle")
        UA_P0Safety_Check(unique != root "\Bundle" && DirExist(unique)
            && FileRead(root "\Bundle\keep.txt") = "existing",
            "Named extraction reserves a new destination without altering existing files")
        DirDelete(unique)
        stage := root "\Staging"
        DirCreate(stage)
        FileAppend("different", stage "\keep.txt")
        FileAppend("new payload", stage "\new.txt")
        conflictPlan := UA_Archive_StagePlan(stage, root "\Bundle")
        UA_P0Safety_Check(conflictPlan["conflicts"].Length = 1
            && conflictPlan["conflicts"][1]["destination"] = root "\Bundle\keep.txt"
            && FileRead(stage "\keep.txt") = "different"
            && !FileExist(root "\Bundle\new.txt"),
            "Extract Here collision is detected before moving any data")
        skippedResult := UA_Archive_ApplyStage(conflictPlan, false)
        UA_P0Safety_Check(skippedResult["skipped"] = 1 && skippedResult["written"] = 1
            && skippedResult["overwritten"] = 0 && skippedResult["failures"].Length = 0
            && FileRead(root "\Bundle\keep.txt") = "existing"
            && FileRead(stage "\keep.txt") = "different"
            && FileRead(root "\Bundle\new.txt") = "new payload",
            "Skip preserves conflicting files while publishing non-conflicting files")

        overwritePlan := UA_Archive_StagePlan(stage, root "\Bundle")
        overwrittenResult := UA_Archive_ApplyStage(overwritePlan, true)
        UA_P0Safety_Check(overwrittenResult["overwritten"] = 1
            && overwrittenResult["failures"].Length = 0
            && FileRead(root "\Bundle\keep.txt") = "different",
            "Explicit overwrite publishes the approved conflicting file")
        ; Restore the original fixture for the independent safe-merge test.
        FileDelete(root "\Bundle\keep.txt")
        FileAppend("existing", root "\Bundle\keep.txt")

        stage2 := root "\Staging2"
        DirCreate(stage2 "\inner\nested")
        FileAppend("extracted", stage2 "\inner\nested\payload.txt")
        DirCreate(root "\Bundle\inner")
        safePlan := UA_Archive_StagePlan(stage2, root "\Bundle")
        safeResult := UA_Archive_ApplyStage(safePlan, false)
        UA_P0Safety_Check(safeResult["written"] = 1 && safeResult["failures"].Length = 0
            && FileRead(root "\Bundle\inner\nested\payload.txt") = "extracted",
            "Safe staged extraction merges directories without flattening")
        UA_P0Safety_Check(FileRead(root "\Bundle\keep.txt") = "existing",
            "Safe staged extraction leaves unrelated files intact")
        archived := root "\sample.rar"
        FileAppend("original archive", archived)
        SplitPath(archived, &archiveName, &archiveDir, &archiveExt, &archiveStem)
        partialStage := root "\PartialExtraction"
        DirCreate(partialStage)
        FileAppend("partial output", partialStage "\partial.txt")
        archive := {file: archived, name: archiveName, dir: archiveDir, nameNoExt: archiveStem}
        attempt := UA_Archive_CompleteExtraction(
            Map("archive", archive, "targetDir", partialStage, "mode", "Folder"), 255)
        UA_P0Safety_Check(!attempt["ok"] && attempt["cancelled"]
            && FileRead(archived) = "original archive"
            && FileRead(partialStage "\partial.txt") = "partial output",
            "Cancelled extraction preserves the original archive and partial staging data")

        reservedBase := root "\ReservedExtraction"
        reservedOne := UA_Archive_CreateUniqueFolder(reservedBase)
        reservedTwo := UA_Archive_CreateUniqueFolder(reservedBase)
        UA_P0Safety_Check(reservedOne = reservedBase
            && reservedTwo = reservedBase " (2)"
            && DirExist(reservedOne) && DirExist(reservedTwo),
            "Extraction destinations are reserved without a path-creation race")
        DirDelete(reservedOne), DirDelete(reservedTwo)

        clipRoot := root "\ClipboardSelection"
        DirCreate(clipRoot)
        FileAppend("one", clipRoot "\one.txt")
        FileAppend("two", clipRoot "\two.txt")
        originalClipboard := ClipboardAll()
        try {
            UA_P0Safety_SetFileDropClipboard([clipRoot "\one.txt", clipRoot "\two.txt"])
            dropped := UA_Archive_ClipboardDropFiles()
            UA_P0Safety_Check(dropped.Length = 2
                && dropped[1] = clipRoot "\one.txt" && dropped[2] = clipRoot "\two.txt",
                "Clipboard file drops expose copied desktop/file-manager paths")
            seen := Map(), selected := []
            UA_Archive_AddSelectedPath(selected, seen, '"' clipRoot "\one.txt" '"', true)
            UA_Archive_AddSelectedPath(selected, seen, clipRoot "\one.txt", true)
            UA_Archive_AddSelectedPath(selected, seen, clipRoot "\missing.txt", true)
            UA_P0Safety_Check(selected.Length = 1 && selected[1] = clipRoot "\one.txt",
                "Clipboard selection parsing strips quotes, deduplicates and rejects missing paths")
        } finally {
            if IsObject(originalClipboard)
                try A_Clipboard := originalClipboard
        }

        ; Archive actions are available to custom actions and launchers from the
        ; shared catalog, without making their shortcut itself global.
        catalogActions := Map()
        for action in UA_GetActions()
            catalogActions[action.key] := action
        UA_P0Safety_Check(catalogActions.Has("archive") && catalogActions["archive"].context = "global"
            && catalogActions.Has("extract_here") && catalogActions["extract_here"].context = "global"
            && catalogActions.Has("extract_folder") && catalogActions["extract_folder"].context = "global",
            "Archive and extraction actions appear in the shared action catalog")
        UA_P0Safety_Check(UA_Action_Availability("archive", Map("uaContext", "global"))["available"]
            && UA_Action_Availability("extract_here", Map("uaContext", "global"))["available"]
            && UA_Action_Availability("extract_folder", Map("uaContext", "global"))["available"],
            "Catalog archive actions are available in application-scoped custom actions")
        ; Application scenarios are editable custom actions: Everything remains
        ; the seeded default but can be changed or removed through Setup actions.
        scenarioDefaults := UA_Chord_DefaultScenarios()
        everythingScenario := scenarioDefaults.Get("custom_archive_everything", 0)
        UA_P0Safety_Check(IsObject(everythingScenario)
            && everythingScenario["type"] = "ua_action" && everythingScenario["action"] = "archive"
            && everythingScenario["exe"] = "Everything.exe" && everythingScenario["defaultKey"] = "#+z",
            "Everything archive scenario ships as an editable default")
        scenarioLegacy := Map("custom", Map())
        UA_P0Safety_Check(UA_Chord_AddScenarioDefaults(scenarioLegacy)
            && scenarioLegacy["custom"].Has("custom_archive_everything")
            && !UA_Chord_AddScenarioDefaults(scenarioLegacy),
            "Existing configurations seed the Everything scenario once")
        scenarioLegacy["custom"].Delete("custom_archive_everything")
        UA_P0Safety_Check(!UA_Chord_AddScenarioDefaults(scenarioLegacy)
            && !scenarioLegacy["custom"].Has("custom_archive_everything"),
            "Removed default scenario does not return after upgrade")
        scenarioBuilt := UA_Scenario_BuildItem("archive", "XYplorer.exe", "", "Win+Shift+Z", "F Z")
        UA_P0Safety_Check(scenarioBuilt["item"]["label"] = "Archive Selection in XYplorer"
            && scenarioBuilt["key"] = "+#Z" && scenarioBuilt["chord"] = "F Z"
            && UA_Chord_AppScope(scenarioBuilt["item"]) = "App: xyplorer.exe",
            "Scenario editor builds app-scoped custom actions with default label and shortcuts")
        UA_P0Safety_Check(UA_Scenario_IsDefaultLabel("archive", "Everything.exe", "Archive selection in Everything")
            && !UA_Scenario_IsDefaultLabel("archive", "Everything.exe", "My archive workflow"),
            "Scenario editor preserves custom labels while tracking generated defaults")
        UA_P0Safety_Check(UA_P0Safety_Fails((*) => UA_Scenario_BuildItem("archive", "", "", "", ""))
            && UA_P0Safety_Fails((*) => UA_Scenario_BuildItem("archive", "not-a-path.txt", "", "", "")),
            "Scenario editor requires an executable application name")
        UA_P0Safety_Check(UA_P0Safety_Fails((*) => UA_Chord_Validate(Map("chords", Map(),
            "custom", Map("custom_bad_default", Map("type", "ua_action", "action", "archive",
                "label", "Bad default", "exe", "Example.exe", "defaultKey", "Ctrl+NotARealKey"))))),
            "Scenario default shortcuts are validated")
        UA_Settings_Define()
        archiveBinding := 0, scenarioBinding := 0
        for binding in UA_Settings_Bindings {
            if binding["Id"] = "archive"
                archiveBinding := binding
            else if binding["Id"] = "custom_archive_everything"
                scenarioBinding := binding
        }
        UA_P0Safety_Check(IsObject(archiveBinding) && archiveBinding["Scope"] = "Files"
            && archiveBinding["Default"] = "#+z", "Files archive shortcut remains window-scoped")
        UA_P0Safety_Check(IsObject(scenarioBinding) && scenarioBinding.Get("Custom", false)
            && scenarioBinding["Scope"] = "App: everything.exe"
            && scenarioBinding["Default"] = "#+z",
            "Seeded Everything scenario registers with the default application-scoped shortcut")
        UA_P0Safety_Check(UA_Settings_FindConflicts(
            Map("archive", "#+z", "custom_archive_everything", "#+z"), Map(),
            [archiveBinding, scenarioBinding]).Length = 0,
            "Application archive binding overrides the Files fallback without a conflict")
        chordOverrideValid := true
        try UA_Chord_Validate(Map("chords",
            Map("archive", "F Z", "custom_archive_everything", "F Z"),
            "custom", Map("custom_archive_everything", everythingScenario)))
        catch
            chordOverrideValid := false
        UA_P0Safety_Check(chordOverrideValid,
            "Everything chord can override the Files archive chord without a conflict")

        ; Exercise the same CreateProcess/handle path used by WinRAR without
        ; depending on a local WinRAR installation.
        processPid := 0
        processHandle := UA_Archive_CreateProcess(A_ComSpec,
            UA_Archive_QuoteArgument(A_ComSpec) " /c exit 0", A_Temp, &processPid, 0x08000000)
        try {
            waitResult := DllCall("WaitForSingleObject", "Ptr", processHandle, "UInt", 5000, "UInt")
            processExitCode := -1
            UA_P0Safety_Check(waitResult = 0
                && DllCall("GetExitCodeProcess", "Ptr", processHandle, "UInt*", &processExitCode, "Int")
                && processExitCode = 0 && processPid > 0,
                "Async process handle reports completion and the real exit code")
        } finally {
            DllCall("CloseHandle", "Ptr", processHandle, "Int")
        }

        ; Queue retry must not drop failed operations or replace existing data.
        sourceDir := root "\queueSource"
        targetDir := root "\queueTarget"
        DirCreate(sourceDir), DirCreate(targetDir)
        FileAppend("original", sourceDir "\same.txt")
        FileAppend("occupied", targetDir "\same.txt")
        FileAppend("move me", sourceDir "\move.txt")
        UA_ClipQueue := [
            {path: sourceDir "\same.txt", mode: "copy"},
            {path: sourceDir "\move.txt", mode: "cut"}
        ]
        result := UA_Queue_Process(targetDir)
        UA_P0Safety_Check(result["succeeded"] = 1 && result["failed"] = 1,
            "Queue processes independent items and reports partial failure")
        UA_P0Safety_Check(UA_ClipQueue.Length = 1
            && UA_ClipQueue[1].path = sourceDir "\same.txt",
            "Failed queue entry remains available for retry")
        UA_P0Safety_Check(FileRead(targetDir "\same.txt") = "occupied",
            "Queue does not overwrite destination")
        UA_P0Safety_Check(FileRead(targetDir "\move.txt") = "move me"
            && !FileExist(sourceDir "\move.txt"), "Queue cut moves successful item")
        FileDelete(targetDir "\same.txt")
        retry := UA_Queue_Process(targetDir)
        UA_P0Safety_Check(retry["succeeded"] = 1 && UA_ClipQueue.Length = 0
            && FileRead(targetDir "\same.txt") = "original",
            "Retry clears successful queue item only")

        ; Reconcile gesture bindings in candidate only; canceled edits
        ; must never alter the global Floater configuration.
        UA_Floater_Config := UA_Floater_DefaultConfig()
        UA_Floater_Config["gestures"]["left_double"] := Map("type", "surface",
            "surface", "power-menu", "label", "Power menu")
        candidate := UA_Item_Clone(UA_Floater_Config)
        UA_FS_ArrayDelete(candidate["surfaces"], "power-menu")
        UA_FS_ReconcileGestureBindings(candidate)
        UA_P0Safety_Check(candidate["gestures"]["left_double"] = "none",
            "Saving removed surface resets its gesture")
        UA_P0Safety_Check(UA_Floater_Config["gestures"]["left_double"] is Map,
            "Cancel leaves live surface gesture intact")
        FileAppend("PASS P0 safety fixtures completed" Chr(10), "*")
        ExitApp(0)
    } catch as err {
        FileAppend("FAIL " err.Message Chr(10) err.Stack Chr(10), "*")
        ExitApp(1)
    }
}
'@
$master += $tests
[IO.File]::WriteAllText((Join-Path $root 'P0Safety.ahk'), $master, $utf8)
$quickCapture = [IO.File]::ReadAllText((Join-Path $source 'Modules\quickCaptureInbox.ahk'))
if ($quickCapture.Contains('VarSetStrCapacity(&UA_clipSaved')) {
    throw 'Quick Capture still misuses VarSetStrCapacity on a ClipboardAll object.'
}
$selectionReader = [regex]::Match($quickCapture, '(?ms)^UA_QC_ReadSelectedText\([^\r\n]*\)\s*\{.*?^\}').Value
if (-not $selectionReader -or
    $selectionReader -notmatch '(?m)^[ \t]*(?:\}[ \t]*)?finally[ \t]*\{\s*if IsObject\(saved\)\s*try A_Clipboard := saved\b') {
    throw 'Clipboard restoration guard missing from selected-text capture.'
}
$stdout = Join-Path $root 'stdout.txt'
$stderr = Join-Path $root 'stderr.txt'
$testScript = Join-Path $root 'P0Safety.ahk'
$process = Start-Process -FilePath $AhkPath -ArgumentList '/ErrorStdOut', ('"' + $testScript + '"') -WindowStyle Hidden -PassThru -Wait -RedirectStandardOutput $stdout -RedirectStandardError $stderr
Get-Content $stdout
Get-Content $stderr
if ($process.ExitCode -ne 0) { throw "P0 regression tests failed. Artifacts: $root" }
