# Fixed, noninteractive command workflow adapter for Unified Assist.
# The provider command schema is reused; no arbitrary AHK callbacks or UI actions.
param([Parameter(Mandatory = $true)][string]$TaskDir, [string]$AhkPath = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'UnifiedAssist\Automation\Tasks'))
$dir = [IO.Path]::GetFullPath($TaskDir)
if (-not [string]::Equals([IO.Path]::GetDirectoryName($dir), $root, [StringComparison]::OrdinalIgnoreCase) -or
    [IO.Path]::GetFileName($dir) -notmatch '^UnifiedAssist\.Automation\.\d{14}\.\d{6}$') { exit 2 }
if (-not [IO.Directory]::Exists($dir)) { exit 2 }
# Protect against accidental manual duplicate execution as well as native task overlap.
$lock = $null
try {
    $lock = [IO.File]::Open((Join-Path $dir 'run.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
} catch { exit 3 }
$history = Join-Path $dir 'History'
$runId = [DateTime]::UtcNow.ToString('yyyyMMddHHmmssfff') + '-' + [Guid]::NewGuid().ToString('N')
$path = Join-Path $history ($runId + '.json')
$entry = [ordered]@{ started = [DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss'); status = 'Running'; step = 0; exitCode = $null }
$exitCode = 1
function Save-Entry {
    $temp = $path + '.tmp'
    [IO.File]::WriteAllText($temp, ($entry | ConvertTo-Json -Compress), [Text.UTF8Encoding]::new($false))
    if ([IO.File]::Exists($path)) { [IO.File]::Replace($temp, $path, $null) }
    else { [IO.File]::Move($temp, $path) }
}
try {
    [IO.Directory]::CreateDirectory($history) | Out-Null
    # Bounded metadata only. No command arguments, output, paths or secrets.
    Get-ChildItem -LiteralPath $history -Filter '*.json' -File |
        Sort-Object Name -Descending | Select-Object -Skip 49 |
        Remove-Item -Force
    Save-Entry
    $definitionPath = Join-Path $dir 'task.json'
    if ((Get-Item -LiteralPath $definitionPath).Length -gt 262144) { throw 'Definition too large.' }
    $definition = Get-Content -LiteralPath $definitionPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $steps = @($definition.steps)
    if ($definition.version -ne 1 -or $steps.Count -lt 1 -or $steps.Count -gt 32) { throw 'Invalid workflow definition.' }
    # Validate every step before starting anything.
    foreach ($step in $steps) {
        if ($step.type -eq 'module') {
            if ($step.action -notin @('archive_create', 'archive_extract', 'folder_move', 'transfer_missing', 'transfer_changed') -or -not [IO.File]::Exists($AhkPath)) { throw 'Invalid module step.' }
            continue
        }
        if ($step.type -ne 'command' -or $step.target -notmatch '^[a-zA-Z]:\\.*\.exe$' -or
            -not [IO.File]::Exists([string]$step.target) -or
            ($step.workingDir -ne '' -and ($step.workingDir -notmatch '^[a-zA-Z]:\\' -or -not [IO.Directory]::Exists([string]$step.workingDir))) -or
            [string]$step.args -match '[\r\n\x00]') { throw 'Invalid command step.' }
    }
    foreach ($step in $steps) {
        $entry.step++
        Save-Entry
        $info = [Diagnostics.ProcessStartInfo]::new()
        if ($step.type -eq 'module') {
            $bridge = Join-Path $PSScriptRoot 'automationMacroBridge.ahk'
            if (-not [IO.File]::Exists($bridge)) { throw 'Module bridge missing.' }
            $info.FileName = $AhkPath
            $info.Arguments = '"' + $bridge + '" "' + [IO.Path]::GetFileName($dir) + '" ' + $entry.step + ' ' + $PID
            $info.WorkingDirectory = $PSScriptRoot
        } else {
            $info.FileName = [string]$step.target
            $info.Arguments = [string]$step.args
            $info.WorkingDirectory = if ($step.workingDir) { [string]$step.workingDir } else { [IO.Path]::GetDirectoryName($info.FileName) }
        }
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $process = [Diagnostics.Process]::Start($info)
        try {
            $process.WaitForExit()
            $exitCode = $process.ExitCode
        } finally { $process.Dispose() }
        $entry.exitCode = $exitCode
        if ($exitCode -ne 0) {
            $entry.status = 'Failed'
            break
        }
    }
    if ($exitCode -eq 0) { $entry.status = 'Completed' }
} catch {
    # Exception messages can include secrets or paths. Record a stable category only.
    $entry.status = 'Worker error'
    $exitCode = 1
    $entry.exitCode = $exitCode
} finally {
    try { Save-Entry } finally { $lock.Dispose() }
}
exit $exitCode
