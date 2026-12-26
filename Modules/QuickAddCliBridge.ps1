#Requires -Version 5.1
param(
    [Parameter(Mandatory=$true)][string]$RequestPath,
    [Parameter(Mandatory=$true)][string]$ResponsePath
)
$ErrorActionPreference = 'Stop'

function Quote-Argument([string]$Value) {
    # Windows CommandLineToArgvW quoting, without invoking cmd.exe.
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $slashes = 0
    foreach ($ch in $Value.ToCharArray()) {
        if ($ch -eq '\') {
            $slashes++
            continue
        }
        if ($ch -eq '"') {
            [void]$sb.Append(('\' * ($slashes * 2 + 1)))
            [void]$sb.Append('"')
        } else {
            if ($slashes) { [void]$sb.Append(('\' * $slashes)) }
            [void]$sb.Append($ch)
        }
        $slashes = 0
    }
    if ($slashes) { [void]$sb.Append(('\' * ($slashes * 2))) }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Write-Result([hashtable]$Result) {
    $temp = $ResponsePath + '.partial'
    $json = ConvertTo-Json -InputObject $Result -Depth 10 -Compress
    [System.IO.File]::WriteAllText($temp, $json, [System.Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temp -Destination $ResponsePath -Force
}

try {
    $job = [System.IO.File]::ReadAllText($RequestPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    if ($job.command -notin @('list','run','template')) { throw 'Unrecognized QuickAdd command.' }
    if ([string]::IsNullOrWhiteSpace($job.cli)) { throw 'Obsidian CLI executable is not configured.' }
    if ([string]::IsNullOrWhiteSpace($job.vault)) { throw 'Obsidian vault selector is missing.' }

    $cliArgs = New-Object 'System.Collections.Generic.List[string]'
    [void]$cliArgs.Add('vault=' + [string]$job.vault)
    if ($job.command -eq 'list') {
        [void]$cliArgs.Add('quickadd:list')
    } else {
        if ($job.command -eq 'template') {
            if ([string]::IsNullOrWhiteSpace($job.path)) { throw 'Vault template path is missing.' }
            [void]$cliArgs.Add('quickadd:run-template')
            [void]$cliArgs.Add('path=' + [string]$job.path)
        } else {
            if ([string]::IsNullOrWhiteSpace($job.choice)) { throw 'QuickAdd choice is missing.' }
            [void]$cliArgs.Add('quickadd:run')
            # Using choice ID avoids duplicate name ambiguity.
            if (-not [string]::IsNullOrWhiteSpace($job.id)) {
                [void]$cliArgs.Add('id=' + [string]$job.id)
            } else {
                [void]$cliArgs.Add('choice=' + [string]$job.choice)
            }
        }
        [void]$cliArgs.Add('current=none')
        [void]$cliArgs.Add('verify=true')
        $values = [ordered]@{}
        $variableName = [string]$job.variable
        if ([string]::IsNullOrWhiteSpace($variableName)) { $variableName = 'value' }
        $values[$variableName] = [string]$job.value
        $values['body'] = [string]$job.value
        $values['app'] = [string]$job.app
        $values['window'] = [string]$job.window
        $values['folder'] = [string]$job.folder
        $values['captured'] = [string]$job.captured
        if (-not [string]::IsNullOrWhiteSpace($job.title)) {
            $values['title'] = [string]$job.title
            if ($job.type -eq 'Template' -or $job.command -eq 'template') {
                $values['value'] = [string]$job.title
            }
        }
        $vars = ConvertTo-Json -InputObject $values -Depth 4 -Compress
        [void]$cliArgs.Add('vars=' + $vars)
        if ($job.command -eq 'template') {
            # QuickAdd run-template resolves {{VALUE}} from value-value.
            [void]$cliArgs.Add('value-value=' + [string]$job.title)
        }
    }

    $pinfo = New-Object System.Diagnostics.ProcessStartInfo
    $pinfo.FileName = [string]$job.cli
    $pinfo.Arguments = ($cliArgs | ForEach-Object { Quote-Argument $_ }) -join ' '
    if ($pinfo.Arguments.Length -gt 28000) {
        throw 'QuickAdd payload is too long for Windows command-line arguments. The capture backup was kept.'
    }
    $pinfo.UseShellExecute = $false
    $pinfo.CreateNoWindow = $true
    $pinfo.RedirectStandardOutput = $true
    $pinfo.RedirectStandardError = $true
    $pinfo.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $pinfo.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
    $pinfo.WorkingDirectory = [string]$job.vaultPath

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $pinfo
    if (-not $process.Start()) { throw 'Unable to start Obsidian CLI.' }
    $stdOutTask = $process.StandardOutput.ReadToEndAsync()
    $stdErrTask = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit(15000)) {
        try { $process.Kill() } catch {}
        throw 'Obsidian CLI timed out. The outcome is uncertain; no automatic retry was attempted.'
    }
    $out = $stdOutTask.GetAwaiter().GetResult()
    $err = $stdErrTask.GetAwaiter().GetResult()
    if ($process.ExitCode -ne 0) {
        $reason = if ($err.Trim()) { $err.Trim() } elseif ($out.Trim()) { $out.Trim() } else { 'Exit code: ' + $process.ExitCode }
        throw "Obsidian CLI failed: $reason"
    }
    if ([string]::IsNullOrWhiteSpace($out)) {
        throw 'Obsidian CLI returned no response; cannot confirm the result.'
    }
    Write-Result @{ ok=$true; stdout=$out; stderr=$err }
} catch {
    Write-Result @{ ok=$false; error=$_.Exception.Message }
}
