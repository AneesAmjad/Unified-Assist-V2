param([Parameter(Mandatory=$true)][string]$WorkDir)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
try {
    $Text = [IO.File]::ReadAllText((Join-Path $WorkDir 'request.txt'), $utf8)
    $SourceLang = [IO.File]::ReadAllText((Join-Path $WorkDir 'source-language.txt'), $utf8)
    $TargetLang = [IO.File]::ReadAllText((Join-Path $WorkDir 'language.txt'), $utf8)
    if ($SourceLang -cnotmatch '^[a-z]{2}(?:-[A-Z]{2})?$' -or $TargetLang -cnotmatch '^[a-z]{2}(?:-[A-Z]{2})?$' -or $SourceLang -eq $TargetLang -or [string]::IsNullOrWhiteSpace($Text) -or $utf8.GetByteCount($Text) -gt 500) {
        throw 'Invalid translation input.'
    }
    # Use the same native PowerShell GET method as the previous translation worker.
    $pair = [uri]::EscapeDataString("$SourceLang|$TargetLang")
    $url = "https://api.mymemory.translated.net/get?q=$([uri]::EscapeDataString($Text))&langpair=$pair"
    $response = Invoke-RestMethod -Uri $url -Method Get -TimeoutSec 25 -ErrorAction Stop
    # Preserve MyMemory's status, quota and translation fields for the AHK parser.
    $json = ConvertTo-Json -InputObject $response -Depth 20 -Compress
    [IO.File]::WriteAllText((Join-Path $WorkDir 'response.json'), $json, $utf8)
} catch {
    $message = 'Request failed: ' + $_.Exception.GetType().Name + ' / ' + $_.FullyQualifiedErrorId
    if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
        $message = 'HTTP ' + [int]$_.Exception.Response.StatusCode
        if ([int]$_.Exception.Response.StatusCode -eq 429) {
            $retryAfter = $_.Exception.Response.Headers['Retry-After']
            if ($retryAfter) { $message += "`n" + $retryAfter }
        }
    } elseif ($_.Exception -is [System.Net.WebException]) {
        $message = 'Network error: ' + $_.Exception.Status
    }
    [IO.File]::WriteAllText((Join-Path $WorkDir 'error.txt'), $message, $utf8)
    exit 1
}
