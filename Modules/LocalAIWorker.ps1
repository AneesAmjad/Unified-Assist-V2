#Requires -Version 5.1
[CmdletBinding()]
param(
    [string]$RequestPath,
    [string]$ResponsePath,
    [switch]$LibraryOnly
)

$ErrorActionPreference = 'Stop'

function ConvertTo-LocalAIBaseUrl {
    param([Parameter(Mandatory=$true)][string]$BaseUrl)

    $value = $BaseUrl.Trim()
    # Match the AHK controller's literal loopback origins. Preserve bracketed
    # IPv6 and explicit ports instead of depending on System.Uri normalization.
    $origin = [regex]::Match($value, '\Ahttps?://(?:localhost|127\.0\.0\.1|\[::1\])(?::([0-9]{1,5}))?/?\z', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $origin.Success) {
        throw 'LOCALAI:Only localhost or loopback HTTP(S) runtime origins are allowed. Remote hosts and URL credentials are blocked.'
    }
    if ($origin.Groups[1].Success) {
        $port = [int]$origin.Groups[1].Value
        if ($port -lt 1 -or $port -gt 65535) {
            throw 'LOCALAI:The local runtime port must be between 1 and 65535.'
        }
    }
    return $value.TrimEnd('/')
}

function Get-LocalAIHeaders {
    param([string]$AuthEnv = '')

    if ([string]::IsNullOrWhiteSpace($AuthEnv)) { return @{} }
    if ($AuthEnv -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,127}$') {
        throw 'LOCALAI:The API-key environment variable name is invalid.'
    }
    $key = [Environment]::GetEnvironmentVariable($AuthEnv, 'Process')
    if ([string]::IsNullOrWhiteSpace($key)) {
        throw "LOCALAI:Set the $AuthEnv environment variable before starting Unified Assist."
    }
    return @{ Authorization = 'Bearer ' + $key }
}

function New-LocalAIChatPayload {
    param(
        [Parameter(Mandatory=$true)][string]$Model,
        [Parameter(Mandatory=$true)][object[]]$Messages,
        [int]$MaxTokens = 1024,
        [double]$Temperature = 0.2
    )

    if ([string]::IsNullOrWhiteSpace($Model) -or $Model.Length -gt 512) {
        throw 'LOCALAI:A valid model ID is required.'
    }
    if ($Messages.Count -lt 1 -or $Messages.Count -gt 100) {
        throw 'LOCALAI:Provide between 1 and 100 chat messages.'
    }
    if ($MaxTokens -lt 1 -or $MaxTokens -gt 32768) {
        throw 'LOCALAI:maxTokens must be between 1 and 32768.'
    }
    if ($Temperature -lt 0 -or $Temperature -gt 2) {
        throw 'LOCALAI:temperature must be between 0 and 2.'
    }

    $normalized = @()
    foreach ($message in $Messages) {
        $role = ([string]$message.role).ToLowerInvariant()
        if ($role -notin @('system', 'user', 'assistant')) {
            throw 'LOCALAI:Only system, user and assistant message roles are supported in this foundation.'
        }
        if ($message.content -isnot [string] -or $message.content.Length -gt 200000) {
            throw 'LOCALAI:Message content must be plain text and no longer than 200,000 characters.'
        }
        $normalized += [ordered]@{ role = $role; content = [string]$message.content }
    }

    return [ordered]@{
        model = $Model
        messages = $normalized
        stream = $false
        max_tokens = $MaxTokens
        temperature = $Temperature
    }
}

function ConvertTo-LocalAIModelList {
    param([Parameter(Mandatory=$true)][object]$Response)

    if ($null -eq $Response.data) {
        throw 'LOCALAI:The runtime response did not contain a models list.'
    }
    $models = @()
    foreach ($item in @($Response.data)) {
        $modelId = [string]$item.id
        if ([string]::IsNullOrWhiteSpace($modelId)) { continue }
        $capabilities = @()
        $capabilityProperty = $item.PSObject.Properties['capabilities']
        if ($null -ne $capabilityProperty -and $null -ne $capabilityProperty.Value) {
            $capabilities = @($capabilityProperty.Value | Where-Object {
                $_ -is [string] -and -not [string]::IsNullOrWhiteSpace($_)
            })
        }
        $state = ''
        if ($null -ne $item.status -and $item.status.value -is [string] -and
            $item.status.value -in @('loaded','unloaded','loading','sleeping','downloading','incomplete')) {
            $state = [string]$item.status.value
        }
        $modalities = @()
        if ($null -ne $item.architecture -and $null -ne $item.architecture.output_modalities) {
            $modalities = @($item.architecture.output_modalities | Where-Object { $_ -is [string] })
        }
        $models += [ordered]@{
            id = $modelId
            ownedBy = [string]$item.owned_by
            created = $item.created
            capabilities = $capabilities
            state = $state
            outputModalities = $modalities
        }
    }
    return ,$models
}

function Get-LocalAIHardwareSnapshot {
    $cpuInfo = [ordered]@{ name = $null; physicalCores = $null; logicalProcessors = $null }
    $memoryInfo = [ordered]@{ totalMiB = $null; freeMiB = $null }
    $gpuList = New-Object 'System.Collections.Generic.List[object]'
    $npuNames = @()
    $computerName = [Environment]::MachineName
    $osName = $null

    try {
        $processors = @(Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop)
        if ($processors.Count -gt 0) {
            $cpuInfo.name = [string]$processors[0].Name
            $cpuInfo.physicalCores = [int](($processors | Measure-Object -Property NumberOfCores -Sum).Sum)
            $cpuInfo.logicalProcessors = [int](($processors | Measure-Object -Property NumberOfLogicalProcessors -Sum).Sum)
        }
    } catch {}

    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        $osName = [string]$os.Caption
        $memoryInfo.totalMiB = [int][math]::Round(([double]$os.TotalVisibleMemorySize / 1024), 0)
        $memoryInfo.freeMiB = [int][math]::Round(([double]$os.FreePhysicalMemory / 1024), 0)
    } catch {}

    $nvidiaSmi = Get-Command 'nvidia-smi.exe' -ErrorAction SilentlyContinue
    if ($null -eq $nvidiaSmi) {
        $nvidiaSmi = Get-Command 'nvidia-smi' -ErrorAction SilentlyContinue
    }
    if ($null -ne $nvidiaSmi) {
        try {
            $rows = @(& $nvidiaSmi.Source '--query-gpu=name,memory.total,memory.free,driver_version' '--format=csv,noheader,nounits' 2>$null)
            if ($LASTEXITCODE -eq 0) {
                foreach ($row in $rows) {
                    $parts = ([string]$row) -split ',\s*', 4
                    if ($parts.Count -lt 4) { continue }
                    $total = 0
                    $free = 0
                    if (-not [int]::TryParse($parts[1], [ref]$total)) { continue }
                    if (-not [int]::TryParse($parts[2], [ref]$free)) { continue }
                    $gpuList.Add([ordered]@{
                        name = $parts[0]
                        memoryTotalMiB = $total
                        memoryFreeMiB = $free
                        driverVersion = $parts[3]
                        source = 'nvidia-smi'
                    })
                }
            }
        } catch {}
    }

    if ($gpuList.Count -eq 0) {
        try {
            foreach ($controller in @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction Stop)) {
                if ([string]::IsNullOrWhiteSpace([string]$controller.Name)) { continue }
                $gpuList.Add([ordered]@{
                    name = [string]$controller.Name
                    memoryTotalMiB = $null
                    memoryFreeMiB = $null
                    driverVersion = [string]$controller.DriverVersion
                    source = 'Windows device inventory; VRAM unavailable'
                })
            }
        } catch {}
    }

    try {
        $devices = @(Get-CimInstance -ClassName Win32_PnPEntity -ErrorAction Stop |
            Where-Object { $_.Name -match '(?i)\bNPU\b|Neural Processing|AI Boost|Hexagon' } |
            Select-Object -First 8)
        $npuNames = @($devices | ForEach-Object { [string]$_.Name })
    } catch {}

    return [ordered]@{
        computerName = $computerName
        operatingSystem = $osName
        collectedAt = [DateTime]::UtcNow.ToString('o')
        cpu = $cpuInfo
        memory = $memoryInfo
        gpus = @($gpuList.ToArray())
        npus = $npuNames
        resourceNote = 'Resource values are a point-in-time inventory, not a model-fit guarantee. GPU memory is reported only when a supported vendor utility exposes it.'
    }
}

function Write-LocalAIResult {
    param([Parameter(Mandatory=$true)][string]$Path, [Parameter(Mandatory=$true)][object]$Result)

    $directory = [IO.Path]::GetDirectoryName($Path)
    if (-not [string]::IsNullOrWhiteSpace($directory)) {
        [IO.Directory]::CreateDirectory($directory) | Out-Null
    }
    $temporary = $Path + '.partial'
    $json = ConvertTo-Json -InputObject $Result -Depth 16 -Compress
    [IO.File]::WriteAllText($temporary, $json, [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temporary -Destination $Path -Force | Out-Null
}

# Use direct loopback HTTP only: no proxy, redirects, or runtime-specific
# execution endpoints. The client owns only its request, not the model process.
function Invoke-LocalAIHttp {
    param([string]$Uri, [string]$Method, [hashtable]$Headers,
        [int]$TimeoutSec, [string]$Body = '')
    Add-Type -AssemblyName System.Net.Http
    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.UseProxy = $false
    $handler.AllowAutoRedirect = $false
    $client = [System.Net.Http.HttpClient]::new($handler)
    $requestMessage = $null
    $responseMessage = $null
    try {
        $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
        $requestMessage = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::new($Method), $Uri)
        foreach ($name in $Headers.Keys) {
            if (-not $requestMessage.Headers.TryAddWithoutValidation($name, [string]$Headers[$name])) {
                throw 'LOCALAI:Could not configure runtime request headers.'
            }
        }
        if ($Method -eq 'POST') {
            $requestMessage.Content = [System.Net.Http.StringContent]::new($Body, [Text.Encoding]::UTF8, 'application/json')
        }
        $responseMessage = $client.SendAsync($requestMessage).GetAwaiter().GetResult()
        if (-not $responseMessage.IsSuccessStatusCode) {
            throw ('LOCALAI:The local runtime returned HTTP ' + [int]$responseMessage.StatusCode + '.')
        }
        $json = $responseMessage.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        return ($json | ConvertFrom-Json)
    } catch {
        if ($_.Exception.Message.StartsWith('LOCALAI:')) { throw }
        throw 'LOCALAI:Local runtime request failed or timed out. Confirm the local server and model are available.'
    } finally {
        if ($null -ne $responseMessage) { $responseMessage.Dispose() }
        if ($null -ne $requestMessage) { $requestMessage.Dispose() }
        $client.Dispose()
    }
}

function Invoke-LocalAIChatCompletion {
    param([string]$BaseUrl, [hashtable]$Headers, [object]$Payload, [int]$TimeoutSec)
    $body = ConvertTo-Json -InputObject $Payload -Depth 16 -Compress
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $response = Invoke-LocalAIHttp -Uri ($BaseUrl + '/v1/chat/completions') -Method POST -Headers $Headers -TimeoutSec $TimeoutSec -Body $body
    $timer.Stop()
    $choice = @($response.choices) | Select-Object -First 1
    if ($null -eq $choice -or $null -eq $choice.message) {
        throw 'LOCALAI:The runtime returned no assistant message.'
    }
    if ($choice.message.content -isnot [string] -or @($choice.message.tool_calls | Where-Object { $null -ne $_ }).Count -gt 0) {
        throw 'LOCALAI:The runtime returned a non-text response or tool call.'
    }
    return @{
        ok = $true
        id = [string]$response.id
        model = [string]$response.model
        content = [string]$choice.message.content
        finishReason = [string]$choice.finish_reason
        usage = $response.usage
        elapsedMs = [long]$timer.ElapsedMilliseconds
    }
}

function New-LocalAIBenchmarkPayload {
    param([string]$Model)
    $messages = @(
        [pscustomobject]@{ role = 'system'; content = 'Clean the supplied synthetic log. Return only the exact final ERROR line, without markdown, explanation, or changes.' },
        [pscustomobject]@{ role = 'user'; content = "INFO Starting worker" + [Environment]::NewLine + "INFO Starting worker" + [Environment]::NewLine + "WARN Retry 1" + [Environment]::NewLine + "ERROR E42: connection timed out" }
    )
    return (New-LocalAIChatPayload -Model $Model -Messages $messages -MaxTokens 128 -Temperature 0)
}

function ConvertTo-LocalAIBenchmarkSample {
    param([hashtable]$Result, [int]$Run)
    $tokens = $null
    $rate = $null
    if ($null -ne $Result.usage -and $null -ne $Result.usage.completion_tokens) {
        $tokens = [int]$Result.usage.completion_tokens
        if ($tokens -ge 0 -and $Result.elapsedMs -gt 0) {
            $rate = [math]::Round($tokens * 1000.0 / $Result.elapsedMs, 2)
        }
    }
    return @{
        run = $Run
        elapsedMs = $Result.elapsedMs
        completionTokens = $tokens
        endToEndTokensPerSecond = $rate
        exactMatch = ($Result.finishReason -eq 'stop' -and $Result.content.Trim() -ceq 'ERROR E42: connection timed out')
        finishReason = $Result.finishReason
    }
}

function Invoke-LocalAIWorker {
    if ([string]::IsNullOrWhiteSpace($RequestPath) -or [string]::IsNullOrWhiteSpace($ResponsePath)) {
        throw 'RequestPath and ResponsePath are required.'
    }

    $action = 'request'
    try {
        $requestText = [IO.File]::ReadAllText($RequestPath, [Text.Encoding]::UTF8)
        Remove-Item -LiteralPath $RequestPath -Force -ErrorAction SilentlyContinue
        $request = $requestText | ConvertFrom-Json
        $action = [string]$request.action
        $timeoutSec = 60
        if ($null -ne $request.timeoutSec) { $timeoutSec = [int]$request.timeoutSec }
        if ($timeoutSec -lt 5 -or $timeoutSec -gt 180) {
            throw 'LOCALAI:Request timeout must be between 5 and 180 seconds.'
        }

        switch ($action) {
            'hardware' {
                $result = @{ ok = $true; hardware = (Get-LocalAIHardwareSnapshot) }
            }
            { $_ -in @('models', 'chat', 'benchmark') } {
                $runtimeId = [string]$request.runtimeId
                if ($runtimeId -notmatch '^[a-z0-9_]+$' -or [string]$request.protocol -ne 'openai-compatible') {
                    throw 'LOCALAI:The requested runtime adapter protocol is not registered.'
                }
                $baseUrl = ConvertTo-LocalAIBaseUrl -BaseUrl ([string]$request.baseUrl)
                $headers = Get-LocalAIHeaders -AuthEnv ([string]$request.authEnv)

                if ($action -eq 'models') {
                    $response = Invoke-LocalAIHttp -Uri ($baseUrl + '/v1/models') -Method GET -Headers $headers -TimeoutSec $timeoutSec
                    $result = @{ ok = $true; models = (ConvertTo-LocalAIModelList -Response $response) }
                } elseif ($action -eq 'benchmark') {
                    $payload = New-LocalAIBenchmarkPayload -Model ([string]$request.model)
                    # Two sequential bounded requests. The first is not assumed cold.
                    $perRun = [math]::Max(5, [math]::Min(80, [math]::Floor(($timeoutSec - 10) / 2)))
                    $samples = @()
                    for ($run = 1; $run -le 2; $run++) {
                        $completion = Invoke-LocalAIChatCompletion -BaseUrl $baseUrl -Headers $headers -Payload $payload -TimeoutSec $perRun
                        $samples += ConvertTo-LocalAIBenchmarkSample -Result $completion -Run $run
                    }
                    $result = @{ ok = $true; model = [string]$request.model; samples = $samples }
                } else {
                    $payload = New-LocalAIChatPayload -Model ([string]$request.model) -Messages @($request.messages) -MaxTokens ([int]$request.maxTokens) -Temperature ([double]$request.temperature)
                    $result = Invoke-LocalAIChatCompletion -BaseUrl $baseUrl -Headers $headers -Payload $payload -TimeoutSec $timeoutSec
                }
            }
            default {
                throw 'LOCALAI:Unsupported Local AI worker action.'
            }
        }

        Write-LocalAIResult -Path $ResponsePath -Result $result
        return 0
    } catch {
        $safeError = 'Local AI worker failed (' + $_.Exception.GetType().Name + ').'
        $statusCode = 0
        try {
            if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
                $statusCode = [int]$_.Exception.Response.StatusCode
            }
        } catch {}
        if ($_.Exception.Message.StartsWith('LOCALAI:')) {
            $safeError = $_.Exception.Message.Substring(8)
        } elseif ($statusCode -gt 0) {
            $safeError = 'The local runtime returned HTTP ' + $statusCode + '.'
        } elseif ($_.Exception -is [System.Net.WebException] -or
            $_.Exception.GetType().FullName -eq 'System.Net.Http.HttpRequestException') {
            $safeError = 'Could not reach the configured local runtime. Confirm it is running and bound to localhost.'
        } elseif ($action -eq 'hardware') {
            $safeError = 'Hardware inventory could not be completed. Check Windows management services and PowerShell permissions.'
        }
        try {
            Write-LocalAIResult -Path $ResponsePath -Result @{ ok = $false; error = $safeError; statusCode = $statusCode }
        } catch {}
        return 1
    }
}

if (-not $LibraryOnly) {
    $exitCode = Invoke-LocalAIWorker
    exit $exitCode
}
