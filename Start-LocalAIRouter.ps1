#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ServerPath,
    [Parameter(Mandatory=$true)][string]$ModelsDir,
    [ValidateSet('Auto','CPU')][string]$Device = 'Auto',
    [ValidateRange(1,65535)][int]$Port = 9931,
    [ValidateRange(10,3600)][int]$IdleSeconds = 60,
    [ValidateRange(1024,32768)][int]$ContextSize = 4096,
    [ValidateRange(0,8192)][int]$DeviceMemoryMarginMiB = 512,
    [string]$AuthEnv = ''
)
$ErrorActionPreference = 'Stop'

$server = Get-Item -LiteralPath $ServerPath
$models = Get-Item -LiteralPath $ModelsDir
if ($server.PSIsContainer -or $server.Name -ne 'llama-server.exe') {
    throw 'Select a trusted llama-server.exe from your installed llama.cpp build.'
}
if (-not $models.PSIsContainer) { throw 'ModelsDir must be a local GGUF directory.' }
if (-not (Get-ChildItem -LiteralPath $models.FullName -Filter '*.gguf' -File -Recurse | Select-Object -First 1)) {
    throw 'No local GGUF files were found. Download models separately before starting the router.'
}

# Fail clearly on older builds instead of silently disabling lifecycle or offline mode.
$helpText = (& $server.FullName --help 2>&1 | Out-String)
foreach ($requiredFlag in @('--models-dir','--models-max','--sleep-idle-seconds','--offline','--models-autoload','--n-gpu-layers')) {
    if (-not $helpText.Contains($requiredFlag)) {
        throw "Installed llama.cpp lacks $requiredFlag. Update to a compatible build."
    }
}
$arguments = @('--host','127.0.0.1','--port',"$Port",'--models-dir',$models.FullName,
    '--models-max','1','--models-autoload','--sleep-idle-seconds',"$IdleSeconds",
    '--offline','--ctx-size',"$ContextSize",'--parallel','1')
if ($Device -eq 'CPU') {
    $arguments += @('--n-gpu-layers','0')
} else {
    $arguments += @('--n-gpu-layers','auto')
    if ($DeviceMemoryMarginMiB -gt 0 -and $helpText.Contains('--models-memory-margin')) {
        $arguments += @('--models-memory-margin',"$DeviceMemoryMarginMiB")
    }
}
$oldKey = [Environment]::GetEnvironmentVariable('LLAMA_API_KEY','Process')
try {
    if ($AuthEnv) {
        if ($AuthEnv -notmatch '\A[A-Za-z_][A-Za-z0-9_]{0,127}\z') { throw 'Invalid AuthEnv name.' }
        $key = [Environment]::GetEnvironmentVariable($AuthEnv,'Process')
        if ([string]::IsNullOrWhiteSpace($key)) { throw 'The chosen API-key environment variable is empty.' }
        [Environment]::SetEnvironmentVariable('LLAMA_API_KEY',$key,'Process')
    } else {
        [Environment]::SetEnvironmentVariable('LLAMA_API_KEY',$null,'Process')
    }
    Write-Host "Local router: http://127.0.0.1:$Port | $Device | one model | sleep after $IdleSeconds s idle"
    Write-Host 'Keep this console open. Ctrl+C stops this dedicated runtime. No models are downloaded by this launcher.'
    & $server.FullName @arguments
    if ($LASTEXITCODE -ne 0) { throw "llama-server exited with code $LASTEXITCODE." }
} finally {
    [Environment]::SetEnvironmentVariable('LLAMA_API_KEY',$oldKey,'Process')
}
