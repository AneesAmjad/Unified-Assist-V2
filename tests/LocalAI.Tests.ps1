$ErrorActionPreference = 'Stop'
$workerPath = Join-Path $PSScriptRoot '..\Modules\LocalAIWorker.ps1'
$workerPath = [IO.Path]::GetFullPath($workerPath)
if (-not (Test-Path -LiteralPath $workerPath -PathType Leaf)) { throw 'Local AI worker not found.' }

. $workerPath -LibraryOnly

$script:Checks = 0
function Assert-LocalAI([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw "FAIL $Message" }
    $script:Checks++
    Write-Output "PASS $Message"
}
function Assert-LocalAIThrows([scriptblock]$Action, [string]$Message) {
    $failed = $false
    try { & $Action } catch { $failed = $true }
    Assert-LocalAI $failed $Message
}

# Endpoint policy: only loopback HTTP(S) origins are accepted.
Assert-LocalAI ((ConvertTo-LocalAIBaseUrl 'http://127.0.0.1:8888/') -eq 'http://127.0.0.1:8888') 'Normalize localhost runtime URL'
Assert-LocalAI ((ConvertTo-LocalAIBaseUrl 'http://localhost:8080') -eq 'http://localhost:8080') 'Accept localhost hostname'
Assert-LocalAI ((ConvertTo-LocalAIBaseUrl 'http://[::1]:8080') -eq 'http://[::1]:8080') 'Accept IPv6 loopback'
Assert-LocalAI ((ConvertTo-LocalAIBaseUrl 'http://[::1]:8080/') -eq 'http://[::1]:8080') 'Normalize IPv6 loopback trailing slash'
Assert-LocalAIThrows { ConvertTo-LocalAIBaseUrl 'http://[2001:db8::1]:8080' } 'Reject non-loopback IPv6 hosts'
Assert-LocalAIThrows { ConvertTo-LocalAIBaseUrl 'http://127.0.0.1:0' } 'Reject port zero'
Assert-LocalAIThrows { ConvertTo-LocalAIBaseUrl 'http://127.0.0.1:65536' } 'Reject out-of-range ports'
Assert-LocalAIThrows { ConvertTo-LocalAIBaseUrl 'http://localhost:8080?remote=1' } 'Reject URL query strings'
Assert-LocalAIThrows { ConvertTo-LocalAIBaseUrl 'https://example.com:8888' } 'Reject remote runtime hosts'
Assert-LocalAIThrows { ConvertTo-LocalAIBaseUrl 'http://127.0.0.1:8888/v1' } 'Reject endpoint paths in base URL'
Assert-LocalAIThrows { ConvertTo-LocalAIBaseUrl 'http://user:secret@127.0.0.1:8888' } 'Reject credentials embedded in URL'
Assert-LocalAIThrows { ConvertTo-LocalAIBaseUrl 'file://127.0.0.1/runtime' } 'Reject non-HTTP protocols'

# Credentials are resolved from process environment and never placed in request files.
$testEnvName = 'UA_LOCALAI_TEST_KEY'
$testSecret = 'local-ai-test-secret-value'
[Environment]::SetEnvironmentVariable($testEnvName, $testSecret, 'Process')
try {
    $headers = Get-LocalAIHeaders -AuthEnv $testEnvName
    Assert-LocalAI ($headers.Authorization -eq ('Bearer ' + $testSecret)) 'Resolve API key from environment'
    Assert-LocalAIThrows { Get-LocalAIHeaders -AuthEnv 'UA_LOCALAI_MISSING_KEY' } 'Fail clearly when API-key environment variable is missing'
    Assert-LocalAIThrows { Get-LocalAIHeaders -AuthEnv 'bad;environment' } 'Reject invalid environment variable names'
} finally {
    [Environment]::SetEnvironmentVariable($testEnvName, $null, 'Process')
}

# Chat request validation and payload shape.
$messages = @(
    [pscustomobject]@{ role = 'system'; content = 'Be concise.' },
    [pscustomobject]@{ role = 'user'; content = 'Hello.' }
)
$payload = New-LocalAIChatPayload -Model 'test-model' -Messages $messages
Assert-LocalAI ($payload.stream -eq $false) 'Disable streaming for the initial worker contract'
Assert-LocalAI ($payload.max_tokens -eq 1024) 'Apply bounded default output token count'
Assert-LocalAI ($payload.messages.Count -eq 2) 'Preserve validated chat messages'
$upperRolePayload = New-LocalAIChatPayload -Model 'test-model' -Messages @([pscustomobject]@{ role = 'USER'; content = 'Hello.' })
Assert-LocalAI ($upperRolePayload.messages[0].role -eq 'user') 'Normalize chat role casing'
Assert-LocalAIThrows { New-LocalAIChatPayload -Model 'test-model' -Messages @([pscustomobject]@{ role = 'tool'; content = 'run code' }) } 'Reject tool roles in initial chat contract'
Assert-LocalAIThrows { New-LocalAIChatPayload -Model '' -Messages $messages } 'Reject empty model IDs'
Assert-LocalAIThrows { New-LocalAIChatPayload -Model 'test-model' -Messages $messages -MaxTokens 0 } 'Reject invalid output token limits'

# Benchmark input is synthetic, fixed, and independent of clipboard data.
$benchmarkPayload = New-LocalAIBenchmarkPayload -Model 'test-model'
Assert-LocalAI ($benchmarkPayload.max_tokens -eq 128 -and $benchmarkPayload.temperature -eq 0) 'Benchmark uses fixed generation settings'
$sample = ConvertTo-LocalAIBenchmarkSample -Run 1 -Result @{
    usage = @{ completion_tokens = 20 }; elapsedMs = 2000
    content = 'ERROR E42: connection timed out'; finishReason = 'stop'
}
Assert-LocalAI ($sample.exactMatch -and $sample.endToEndTokensPerSecond -eq 10) 'Benchmark reports exact match and end-to-end throughput'
$sample = ConvertTo-LocalAIBenchmarkSample -Run 2 -Result @{
    usage = $null; elapsedMs = 1000
    content = 'ERROR E42: connection timed out'; finishReason = 'length'
}
Assert-LocalAI (-not $sample.exactMatch -and $null -eq $sample.endToEndTokensPerSecond) 'Benchmark does not invent missing token counts or accept truncated answers'

# Model registry normalization preserves only explicit capabilities.
$modelsResponse = '{"data":[{"id":"text-model","owned_by":"local"},{"id":"vision-model","owned_by":"local","capabilities":["chat","vision"]}]}' | ConvertFrom-Json
$models = ConvertTo-LocalAIModelList -Response $modelsResponse
Assert-LocalAI ($models.Count -eq 2) 'Normalize discovered model list'
Assert-LocalAI ($models[0].capabilities.Count -eq 0) 'Do not guess missing model capabilities'
Assert-LocalAI ($models[1].capabilities -contains 'vision') 'Preserve explicitly declared model capabilities'

# Worker contract: remote endpoint requests fail before any network operation and
# return a sanitized response file for the AHK polling loop.
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('UA-LocalAI-Test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $tempRoot
try {
    $RequestPath = Join-Path $tempRoot 'request.json'
    $ResponsePath = Join-Path $tempRoot 'response.json'
    $remoteRequest = @{
        action = 'models'
        runtimeId = 'unsloth'
        protocol = 'openai-compatible'
        baseUrl = 'https://example.com'
        authEnv = ''
        timeoutSec = 10
    } | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($RequestPath, $remoteRequest, [Text.UTF8Encoding]::new($false))
    $exitCode = Invoke-LocalAIWorker
    $response = [IO.File]::ReadAllText($ResponsePath) | ConvertFrom-Json
    Assert-LocalAI ($exitCode -ne 0 -and -not $response.ok) 'Reject remote worker request before HTTP access'
    Assert-LocalAI ($response.error -match 'localhost') 'Return a safe endpoint policy error'
    Assert-LocalAI (-not (Test-Path -LiteralPath $RequestPath)) 'Delete request payload immediately after worker read'

    Remove-Item -LiteralPath $ResponsePath -Force
    $RequestPath = Join-Path $tempRoot 'hardware-request.json'
    $ResponsePath = Join-Path $tempRoot 'hardware-response.json'
    [IO.File]::WriteAllText($RequestPath, (@{ action = 'hardware'; timeoutSec = 10 } | ConvertTo-Json -Compress), [Text.UTF8Encoding]::new($false))
    $exitCode = Invoke-LocalAIWorker
    $hardwareResponse = [IO.File]::ReadAllText($ResponsePath) | ConvertFrom-Json
    Assert-LocalAI ($exitCode -eq 0 -and $hardwareResponse.ok) 'Complete on-demand hardware inventory worker'
    Assert-LocalAI ($null -ne $hardwareResponse.hardware.cpu -and $null -ne $hardwareResponse.hardware.memory) 'Return CPU and memory inventory fields'
    Assert-LocalAI ($null -ne $hardwareResponse.hardware.gpus -and $null -ne $hardwareResponse.hardware.npus) 'Return GPU and best-effort NPU inventory fields'
} finally {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Output "PASS Local AI worker checks ($script:Checks assertions)"
