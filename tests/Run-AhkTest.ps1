param(
    [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
    [string]$Name = 'Syntax',
    [string]$AhkPath
)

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
$syntaxOnly = $Name -eq 'Syntax'
$test = if ($syntaxOnly) {
    Join-Path (Split-Path $PSScriptRoot -Parent) 'Unified-Assist-v2.ahk'
} else {
    Join-Path $PSScriptRoot ($Name + '.Tests.ahk')
}
if (-not (Test-Path -LiteralPath $test -PathType Leaf)) {
    throw "Unknown native test: $Name"
}
$root = Join-Path ([IO.Path]::GetTempPath()) ('UA-' + $Name + '-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $root
$stdout = Join-Path $root 'stdout.txt'
$stderr = Join-Path $root 'stderr.txt'
$arguments = @('/ErrorStdOut')
if ($syntaxOnly) { $arguments += '/Validate' }
$arguments += ('"' + $test + '"')
$process = Start-Process -FilePath $AhkPath -ArgumentList $arguments -WindowStyle Hidden -PassThru -Wait -RedirectStandardOutput $stdout -RedirectStandardError $stderr
Get-Content -LiteralPath $stdout
Get-Content -LiteralPath $stderr
if ($process.ExitCode -ne 0) {
    throw "$Name tests failed (exit $($process.ExitCode)). Artifacts: $root"
}
Remove-Item -LiteralPath $root -Recurse -Force
Write-Host "PASS $Name"
