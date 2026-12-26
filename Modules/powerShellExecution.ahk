; PowerShell policy applies only to fixed bundled workers; arbitrary paths and
; commands never receive the optional process-level policy flag.
UA_PS_AllowBypass() {
    global UA_MM_ConfigFile
    return IniRead(UA_MM_ConfigFile, "PowerShell", "TrustedBypass", "0") = "1"
}

UA_PS_Executable() {
    executable := A_WinDir "\System32\WindowsPowerShell\v1.0\powershell.exe"
    if !FileExist(executable)
        throw Error("Windows PowerShell is unavailable.")
    return executable
}

UA_PS_Worker(id) {
    ; IDs are internal, not settings or user-supplied paths.
    workers := Map(
        "translation", "SmartRenameTranslation.ps1",
        "quickadd", "QuickAddCliBridge.ps1",
        "github", "GitHubIssueBridge.ps1",
        "gitsync", "GitSyncWorker.ps1",
        "automation", "AutomationCommandWorker.ps1",
        "fileutils", "FileUtilitiesWorker.ps1",
        "screenshot", "CaptureScreen.ps1",
        "screenocr", "ScreenOcrWorker.ps1",
        "localai", "LocalAIWorker.ps1")
    if !workers.Has(id)
        throw ValueError("Unknown Unified Assist PowerShell worker.")
    workerPath := A_ScriptDir "\Modules\" workers[id]
    if !FileExist(workerPath)
        throw Error("Bundled PowerShell worker missing: " workers[id])
    return workerPath
}

UA_PS_Quote(value) {
    ; Windows paths cannot contain double quotes. Reject rather than allow
    ; a value to inject PowerShell options into the process command line.
    if InStr(value, Chr(34)) || InStr(value, Chr(10)) || InStr(value, Chr(13))
        throw ValueError("Invalid PowerShell argument.")
    return Chr(34) value Chr(34)
}

UA_PS_Prefix() {
    return UA_PS_Quote(UA_PS_Executable()) " -NoLogo -NoProfile -NonInteractive"
}

UA_PS_WorkerPrefix(id) {
    UA_PS_Worker(id)
    return UA_PS_Prefix() (UA_PS_AllowBypass() ? " -ExecutionPolicy Bypass" : "")
}

UA_PS_WorkerCommand(id, args*) {
    ; Only fixed parameter names can be passed. Values are individually quoted.
    expected := Map("translation", ["-WorkDir"], "quickadd", ["-RequestPath", "-ResponsePath"],
        "github", ["-RequestPath", "-ResponsePath"], "gitsync", ["-RequestPath", "-ResponsePath"],
        "screenshot", ["-OutPath"], "automation", ["-TaskDir"], "fileutils", ["-WorkDir"],
        "screenocr", ["-WorkDir"], "localai", ["-RequestPath", "-ResponsePath"])
    workerPath := UA_PS_Worker(id)
    if args.Length != expected[id].Length
        throw ValueError("Incorrect PowerShell worker argument count.")
    command := UA_PS_WorkerPrefix(id) " -File " UA_PS_Quote(workerPath)
    for idx, arg in args
        command .= " " expected[id][idx] " " UA_PS_Quote(arg)
    return command
}

UA_PS_TranslationCommand(workDir) {
    ; The wrapper is fixed and invokes exactly the approved translation worker.
    ; Its catch also records errors before the worker starts (e.g. execution policy).
    workerPath := UA_PS_Worker("translation")
    literalWorker := StrReplace(workerPath, "'", "''")
    literalDir := StrReplace(workDir, "'", "''")
    literalError := StrReplace(workDir "\launch-error.txt", "'", "''")
    scriptText := "$ErrorActionPreference='Stop'; try { & '" literalWorker "' -WorkDir '" literalDir
    scriptText .= "' } catch { [IO.File]::WriteAllText('" literalError "', $_.Exception.GetType().Name + ': ' + $_.FullyQualifiedErrorId, [Text.Encoding]::UTF8); exit 1 }"
    return UA_PS_WorkerPrefix("translation") " -Command " UA_PS_Quote(scriptText)
}

UA_PS_Diagnostics(*) {
    ; Diagnostics always respect system policy, regardless of the preference.
    reportPath := A_Temp "\UA-PS-Policy-" A_TickCount "-" Random(100000,999999) ".txt"
    pid := 0
    try {
        scriptText := "$ErrorActionPreference='Stop'; $r = 'PowerShell version: ' + $PSVersionTable.PSVersion.ToString() + [Environment]::NewLine + 'Effective policy: ' + (Get-ExecutionPolicy) + [Environment]::NewLine + (Get-ExecutionPolicy -List | Out-String); [IO.File]::WriteAllText('" StrReplace(reportPath, "'", "''") "', $r, [Text.Encoding]::UTF8)"
        Run(UA_PS_Prefix() " -Command " UA_PS_Quote(scriptText), , "Hide", &pid)
        if !ProcessWaitClose(pid, 8) {
            try ProcessClose(pid)
            throw Error("PowerShell diagnostics timed out.")
        }
        if !FileExist(reportPath)
            throw Error("PowerShell did not produce a policy report. Check application restrictions.")
        report := FileRead(reportPath, "UTF-8")
        report .= Chr(10) "Unified Assist trusted-worker bypass: " (UA_PS_AllowBypass() ? "Enabled" : "Disabled")
        report .= Chr(10) "MachinePolicy and UserPolicy take precedence over process policy."
        MsgBox(report, "PowerShell diagnostics")
    } catch as err {
        MsgBox(err.Message, "PowerShell diagnostics", 48)
    } finally {
        try FileDelete(reportPath)
    }
}
