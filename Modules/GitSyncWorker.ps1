#Requires -Version 5.1
param(
    [Parameter(Mandatory=$true)][string]$RequestPath,
    [Parameter(Mandatory=$true)][string]$ResponsePath
)
$ErrorActionPreference = 'Stop'
$script:GitExe = $null
$script:GhExe = $null
$script:GhAuthChecked = $false
$script:GhAuthCode = ''
$script:GhAuthError = ''
$script:LogPath = $null
$script:Stage = 'request'
$script:FailureCode = 'error'
$script:RepoPath = ''
$script:Context = @{}
$script:SlugCache = @{}
$script:NetworkTimeoutMs = 300000
$script:StatusConcurrency = [Math]::Max(2, [Math]::Min(6, [Environment]::ProcessorCount))

function Limit-Text([string]$Text, [int]$Limit = 900) {
    if ($null -eq $Text) { return '' }
    $clean = $Text.Trim()
    if ($clean.Length -le $Limit) { return $clean }
    return $clean.Substring(0, $Limit) + '...'
}

function Write-OperationLog([string]$Message) {
    if ([string]::IsNullOrEmpty($script:LogPath)) { return }
    try {
        $line = '[{0}] {1}{2}' -f ([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss')), $Message, [Environment]::NewLine
        [IO.File]::AppendAllText($script:LogPath, $line, [Text.UTF8Encoding]::new($false))
    } catch { }
}

function Write-Result([hashtable]$Result) {
    $temp = $ResponsePath + '.partial'
    [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $Result -Depth 20 -Compress), [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temp -Destination $ResponsePath -Force
}

function Quote-Argument([string]$Value) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $slashes = 0
    foreach ($ch in $Value.ToCharArray()) {
        if ($ch -eq '\') { $slashes++; continue }
        if ($ch -eq '"') {
            [void]$sb.Append(('\' * ($slashes * 2 + 1)))
        } elseif ($slashes) {
            [void]$sb.Append(('\' * $slashes))
        }
        [void]$sb.Append($ch)
        $slashes = 0
    }
    if ($slashes) { [void]$sb.Append(('\' * ($slashes * 2))) }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Invoke-Tool {
    param(
        [Parameter(Mandatory=$true)][string]$FilePath,
        [string[]]$Arguments = @(),
        [int]$TimeoutMs = 0,
        [switch]$AllowFailure
    )
    $argLine = ($Arguments | ForEach-Object { Quote-Argument ([string]$_) }) -join ' '
    $display = ((Split-Path -Leaf $FilePath) + ' ' + $argLine).Trim()
    Write-OperationLog ('> ' + $display)

    $pinfo = New-Object System.Diagnostics.ProcessStartInfo
    $pinfo.FileName = $FilePath
    $pinfo.Arguments = $argLine
    $pinfo.UseShellExecute = $false
    $pinfo.CreateNoWindow = $true
    $pinfo.RedirectStandardInput = $true
    $pinfo.RedirectStandardOutput = $true
    $pinfo.RedirectStandardError = $true
    $pinfo.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $pinfo.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    $pinfo.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'
    $pinfo.EnvironmentVariables['GCM_INTERACTIVE'] = 'never'
    $pinfo.EnvironmentVariables['GH_PROMPT_DISABLED'] = '1'
    $pinfo.EnvironmentVariables['GH_PAGER'] = 'cat'
    if ($Arguments -contains 'status') {
        $pinfo.EnvironmentVariables['GIT_OPTIONAL_LOCKS'] = '0'
    }

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $pinfo
    $out = ''
    $err = ''
    $code = -1
    try {
        if (-not $process.Start()) { throw ('Could not start ' + $FilePath + '.') }
        try { $process.StandardInput.Close() } catch { }
        $outTask = $process.StandardOutput.ReadToEndAsync()
        $errTask = $process.StandardError.ReadToEndAsync()
        if ($TimeoutMs -gt 0) {
            if (-not $process.WaitForExit($TimeoutMs)) {
                try { $process.Kill() } catch { }
                throw ('Command timed out after ' + [int]($TimeoutMs / 1000) + ' seconds: ' + $display)
            }
        } else {
            $process.WaitForExit()
        }
        $out = $outTask.GetAwaiter().GetResult()
        $err = $errTask.GetAwaiter().GetResult()
        $code = $process.ExitCode
    } finally {
        $process.Dispose()
    }

    if ($out -and $out.Trim()) { Write-OperationLog ('[stdout] ' + (Limit-Text $out 4000)) }
    if ($err -and $err.Trim()) { Write-OperationLog ('[stderr] ' + (Limit-Text $err 4000)) }
    Write-OperationLog ('[exit ' + $code + '] ' + $display)

    if (($code -ne 0) -and (-not $AllowFailure)) {
        $message = $(if ($err.Trim()) { $err.Trim() } elseif ($out.Trim()) { $out.Trim() } else { 'Command failed: ' + $display })
        throw $message
    }
    return @{ Code = $code; Out = $out; Err = $err; Display = $display }
}

function Get-CommandDetail($Result) {
    $text = [string]$Result.Err
    if ([string]::IsNullOrWhiteSpace($text)) { $text = [string]$Result.Out }
    if ([string]::IsNullOrWhiteSpace($text)) { $text = [string]$Result.Display }
    return (Limit-Text $text)
}

function Stop-WithFailure([string]$Code, [string]$Message, [string]$Stage) {
    $script:FailureCode = $Code
    if ($Stage) { $script:Stage = $Stage }
    throw (New-Object System.InvalidOperationException($Message))
}

function Find-Executable([string]$Name, [string]$FailureCode, [string]$Message) {
    $script:FailureCode = $FailureCode
    $command = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $command) { throw $Message }
    return $command.Source
}

function Invoke-Git {
    param(
        [string[]]$Arguments,
        [switch]$AllowFailure,
        [int]$TimeoutMs = 0
    )
    $all = @('-C', $script:RepoPath) + @($Arguments)
    return Invoke-Tool -FilePath $script:GitExe -Arguments $all -TimeoutMs $TimeoutMs -AllowFailure:$AllowFailure
}

function Invoke-Step {
    param(
        [string[]]$Arguments,
        [string]$FailureCode,
        [string]$Stage,
        [int]$TimeoutMs = 0,
        [switch]$AllowFailure
    )
    if ($Stage) { $script:Stage = $Stage }
    $script:FailureCode = $FailureCode
    return Invoke-Tool -FilePath $script:GitExe -Arguments (@('-C', $script:RepoPath) + @($Arguments)) -TimeoutMs $TimeoutMs -AllowFailure:$AllowFailure
}

$script:GhAuthCachePath = Join-Path ([IO.Path]::GetTempPath()) 'UA-GitSync-gh-auth-ok.stamp'
$script:GhAuthCacheTtlSeconds = 900

function Test-GhAuthCacheValid {
    if (-not [IO.File]::Exists($script:GhAuthCachePath)) { return $false }
    try {
        $age = ([DateTime]::UtcNow - [IO.File]::GetLastWriteTimeUtc($script:GhAuthCachePath)).TotalSeconds
        return ($age -ge 0 -and $age -lt $script:GhAuthCacheTtlSeconds)
    } catch {
        return $false
    }
}

function Set-GhAuthCache([bool]$Valid) {
    try {
        if ($Valid) {
            [IO.File]::WriteAllText($script:GhAuthCachePath, [DateTime]::UtcNow.ToString('o'))
        } elseif ([IO.File]::Exists($script:GhAuthCachePath)) {
            [IO.File]::Delete($script:GhAuthCachePath)
        }
    } catch { }
}

function Initialize-Tools([switch]$NeedGhAuth) {
    if (-not $script:GitExe) {
        $script:FailureCode = 'git_missing'
        $script:GitExe = Find-Executable 'git.exe' 'git_missing' 'Git is not installed or git.exe is not on PATH. Install Git and restart Unified Assist.'
    }
    if ($NeedGhAuth) {
        if ($script:GhAuthChecked) {
            if ($script:GhAuthCode) {
                Stop-WithFailure $script:GhAuthCode $script:GhAuthError 'gh_auth'
            }
            $script:FailureCode = 'error'
            return
        }
        if ((Test-GhAuthCacheValid) -and (Test-GhCredentialHelper)) {
            $script:GhAuthChecked = $true
            $script:GhAuthCode = ''
            $script:GhAuthError = ''
            $script:FailureCode = 'error'
            return
        }
        $script:Stage = 'gh_auth'
        $script:FailureCode = 'gh_missing'
        try {
            if (-not $script:GhExe) {
                $script:GhExe = Find-Executable 'gh.exe' 'gh_missing' 'GitHub CLI is not installed or gh.exe is not on PATH. Install GitHub CLI and authenticate with gh auth login.'
            }
        } catch {
            $script:GhAuthChecked = $true
            $script:GhAuthCode = 'gh_missing'
            $script:GhAuthError = $_.Exception.Message
            throw
        }
        $script:FailureCode = 'gh_auth'
        $check = Invoke-Tool -FilePath $script:GhExe -Arguments @('auth', 'status') -TimeoutMs 30000 -AllowFailure
        $script:GhAuthChecked = $true
        if ($check.Code -ne 0) {
            Set-GhAuthCache $false
            $detail = ($check.Err + ' ' + $check.Out).Trim()
            if (-not $detail) { $detail = 'GitHub CLI reported no authenticated account.' }
            $script:GhAuthCode = 'gh_auth'
            $script:GhAuthError = 'GitHub CLI authentication check failed. Run gh auth login. ' + (Limit-Text $detail 500)
            Stop-WithFailure $script:GhAuthCode $script:GhAuthError 'gh_auth'
        }
        Set-GhAuthCache $true
        $script:GhAuthCode = ''
        $script:GhAuthError = ''
    }
    $script:FailureCode = 'error'
}

function Resolve-Repository([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) {
        Stop-WithFailure 'not_repo' 'No repository folder was provided.' 'verify'
    }
    if (-not [IO.Directory]::Exists($Path)) {
        Stop-WithFailure 'not_repo' ('Folder not found: ' + $Path) 'verify'
    }
    $script:RepoPath = $Path
    $check = Invoke-Step @('rev-parse', '--show-toplevel') 'not_repo' 'verify' -AllowFailure
    if ($check.Code -ne 0) {
        Stop-WithFailure 'not_repo' ('Not a Git repository: ' + $Path) 'verify'
    }
    $root = @(($check.Out -split '\r?\n') | Where-Object { $_.Trim() -ne '' } | Select-Object -First 1)
    if (-not $root.Count) {
        Stop-WithFailure 'not_repo' ('Not a Git repository: ' + $Path) 'verify'
    }
    $rootText = [string]$root[0].Trim()
    try { $rootText = [IO.Path]::GetFullPath($rootText) } catch { }
    $script:RepoPath = $rootText
    return $rootText
}

function Get-CurrentBranch {
    $script:Stage = 'verify'
    $script:FailureCode = 'branch_error'
    $branch = Invoke-Git -Arguments @('symbolic-ref', '--quiet', '--short', 'HEAD') -AllowFailure
    if ($branch.Code -eq 0 -and $branch.Out.Trim()) { return $branch.Out.Trim() }
    $head = Invoke-Git -Arguments @('rev-parse', '--verify', '--quiet', 'HEAD') -AllowFailure
    if ($head.Code -eq 0) {
        Stop-WithFailure 'detached' 'HEAD is detached. Check out a branch before syncing.' 'verify'
    }
    Stop-WithFailure 'unborn' 'The repository has no current commit or branch yet.' 'verify'
}

function Parse-PorcelainV2Status([string]$Output) {
    $info = @{
        Oid = ''
        Branch = ''
        Detached = $false
        Unborn = $false
        Upstream = ''
        Ahead = 0
        Behind = 0
        DirtyCount = 0
    }
    foreach ($line in @($Output -split '\r?\n')) {
        if ($line -eq '') { continue }
        if ($line.StartsWith('# ')) {
            if ($line.StartsWith('# branch.oid ')) {
                $oid = $line.Substring(13).Trim()
                $info.Oid = $oid
                if ($oid -eq '(initial)') { $info.Unborn = $true }
            } elseif ($line.StartsWith('# branch.head ')) {
                $head = $line.Substring(14).Trim()
                if ($head -eq '(detached)') {
                    $info.Detached = $true
                    $info.Branch = ''
                } else {
                    $info.Branch = $head
                }
            } elseif ($line.StartsWith('# branch.upstream ')) {
                $info.Upstream = $line.Substring(18).Trim()
            } elseif ($line.StartsWith('# branch.ab ')) {
                if ($line -match '^# branch\.ab \+(\d+) -(\d+)') {
                    $info.Ahead = [int]$Matches[1]
                    $info.Behind = [int]$Matches[2]
                }
            }
        } else {
            $info.DirtyCount++
        }
    }
    return $info
}

function Get-UpstreamConfig([string]$Branch, [string]$UpstreamName) {
    if ([string]::IsNullOrWhiteSpace($UpstreamName)) { return $null }
    $escaped = [regex]::Replace($Branch, '([.\[\]{}()*+?^$|\\])', '\$1')
    $pattern = '^branch\.' + $escaped + '\.(remote|merge)$'
    $r = Invoke-Git -Arguments @('config', '--get-regexp', $pattern) -AllowFailure
    $remote = ''
    $merge = ''
    if ($r.Code -eq 0 -and $r.Out) {
        $remotePrefix = 'branch.' + $Branch + '.remote '
        $mergePrefix = 'branch.' + $Branch + '.merge '
        foreach ($line in @($r.Out -split '\r?\n')) {
            if ($line.StartsWith($remotePrefix)) { $remote = $line.Substring($remotePrefix.Length).Trim() }
            elseif ($line.StartsWith($mergePrefix)) { $merge = $line.Substring($mergePrefix.Length).Trim() }
        }
    }
    return @{
        Name = $UpstreamName
        Remote = $remote
        Merge = $merge
    }
}

function Get-UpstreamInfo([string]$Branch) {
    $r = Invoke-Git -Arguments @('rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{u}') -AllowFailure
    if ($r.Code -ne 0 -or -not $r.Out.Trim()) { return $null }
    $lines = @(($r.Out -split '\r?\n') | Where-Object { $_.Trim() -ne '' } | Select-Object -First 1)
    if (-not $lines.Count) { return $null }
    $name = ([string]$lines[0]).Trim()
    return Get-UpstreamConfig $Branch $name
}

function Get-AheadBehind([string]$Upstream) {
    $r = Invoke-Git -Arguments @('rev-list', '--left-right', '--count', ($Upstream + '...HEAD')) -AllowFailure
    if ($r.Code -ne 0) { return @{ Behind = 0; Ahead = 0 } }
    $parts = @($r.Out.Trim() -split '\s+')
    if ($parts.Count -lt 2) { return @{ Behind = 0; Ahead = 0 } }
    return @{ Behind = [int]$parts[0]; Ahead = [int]$parts[1] }
}

function Get-RemoteUrlsForRemote([string]$RemoteName) {
    if ([string]::IsNullOrWhiteSpace($RemoteName)) { return @() }
    $urls = New-Object 'System.Collections.Generic.List[string]'
    $fetchUrl = Invoke-Git -Arguments @('remote', 'get-url', '--all', $RemoteName) -AllowFailure
    if ($fetchUrl.Code -eq 0 -and $fetchUrl.Out) {
        foreach ($line in @($fetchUrl.Out -split '\r?\n')) {
            $u = $line.Trim()
            if ($u) { $urls.Add($u) }
        }
    }
    $pushUrl = Invoke-Git -Arguments @('remote', 'get-url', '--push', '--all', $RemoteName) -AllowFailure
    if ($pushUrl.Code -eq 0 -and $pushUrl.Out) {
        foreach ($line in @($pushUrl.Out -split '\r?\n')) {
            $u = $line.Trim()
            if ($u) { $urls.Add($u) }
        }
    }
    return @($urls.ToArray())
}

function Get-RemoteUrls {
    $urls = New-Object 'System.Collections.Generic.List[string]'
    $names = Invoke-Git -Arguments @('remote') -AllowFailure
    if ($names.Code -ne 0) { return @() }
    foreach ($name in @(($names.Out -split '\r?\n') | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
        foreach ($u in @(Get-RemoteUrlsForRemote $name)) { $urls.Add($u) }
    }
    return @($urls.ToArray())
}

function Test-GitHubHttpsUrl([string]$Url) {
    return ($Url -match '^(?i:https)://(?:[^/@\s]+@)?github\.com(?::\d+)?/')
}

# owner/repo from an https or ssh GitHub remote URL; '' when it cannot be derived.
# This is the join key that lets other modules map a local working copy to GitHub.
function Get-GitHubSlug([string]$Url) {
    if (-not $Url) { return '' }
    $i = $Url.IndexOf('github.com', [StringComparison]::OrdinalIgnoreCase)
    if ($i -lt 0) { return '' }
    $tail = $Url.Substring($i + 10)
    # scp-style uses ":owner/repo", an ssh:// URL may carry ":22/owner/repo".
    if ($tail -match '^:\d+/') { $tail = $tail -replace '^:\d+', '' }
    elseif ($tail.StartsWith(':')) { $tail = $tail.Substring(1) }
    $tail = $tail.TrimStart('/')
    $tail = ($tail -replace '(?i)\.git$', '').Trim('/')
    if ($tail -notmatch '^[^/\s]+/[^/\s]+$') { return '' }
    return $tail
}

# One local `git config` call per repository per run; never Invoke-Git here, because the
# batch status path does not set $script:RepoPath for each repository.
function Get-GitHubSlugForRoot([string]$Root) {
    if (-not $Root -or -not $script:GitExe) { return '' }
    if ($script:SlugCache.ContainsKey($Root)) { return $script:SlugCache[$Root] }
    $slug = ''
    $r = Invoke-Tool -FilePath $script:GitExe -Arguments @('-C', $Root, 'config', '--get-regexp', 'remote\..*\.url') -AllowFailure
    if ($r.Code -eq 0) {
        foreach ($line in @($r.Out -split '\r?\n')) {
            $parts = $line.Trim() -split '\s+', 2
            if ($parts.Count -lt 2) { continue }
            $candidate = Get-GitHubSlug ([string]$parts[1])
            if (-not $candidate) { continue }
            if ($parts[0] -ieq 'remote.origin.url') { $slug = $candidate; break }
            if (-not $slug) { $slug = $candidate }
        }
    }
    $script:SlugCache[$Root] = $slug
    return $slug
}

function Test-GhCredentialHelper {
    $r = Invoke-Git -Arguments @('config', '--get-urlmatch', 'credential.helper', 'https://github.com') -AllowFailure
    if ($r.Code -ne 0) { return $false }
    foreach ($line in @($r.Out -split '\r?\n')) {
        if ($line -match '(?i)gh(?:\.exe)?.*auth\s+git-credential') { return $true }
    }
    return $false
}

function Ensure-GitHubCredentialHelper([bool]$AllowSetup, [string[]]$GitHubHttpsRemotes) {
    if (-not $GitHubHttpsRemotes -or $GitHubHttpsRemotes.Count -eq 0) { return }
    $script:Stage = 'credentials'
    $script:FailureCode = 'gh_helper_missing'
    if (Test-GhCredentialHelper) {
        Write-OperationLog 'GitHub CLI credential helper is configured for https://github.com.'
        return
    }
    if (-not $AllowSetup) {
        Stop-WithFailure 'gh_helper_missing' 'GitHub HTTPS remotes are configured, but GitHub CLI is not the Git credential helper for github.com. Approve running gh auth setup-git to use your existing gh authentication.' 'credentials'
    }
    Write-OperationLog 'Running gh auth setup-git with user consent.'
    $script:FailureCode = 'gh_setup_failed'
    $setup = Invoke-Tool -FilePath $script:GhExe -Arguments @('auth', 'setup-git') -TimeoutMs 60000 -AllowFailure
    if ($setup.Code -ne 0) {
        Stop-WithFailure 'gh_setup_failed' ('Could not configure GitHub CLI as the Git credential helper: ' + (Get-CommandDetail $setup)) 'credentials'
    }
    if (-not (Test-GhCredentialHelper)) {
        Stop-WithFailure 'gh_setup_failed' 'GitHub CLI credential helper is still not configured for https://github.com after gh auth setup-git.' 'credentials'
    }
    Write-OperationLog 'GitHub CLI credential helper configured for https://github.com.'
}

function Start-StatusProcess([string]$Path, [string[]]$Arguments) {
    $argLine = ($Arguments | ForEach-Object { Quote-Argument ([string]$_) }) -join ' '
    $pinfo = New-Object System.Diagnostics.ProcessStartInfo
    $pinfo.FileName = $script:GitExe
    $pinfo.Arguments = $argLine
    $pinfo.UseShellExecute = $false
    $pinfo.CreateNoWindow = $true
    $pinfo.RedirectStandardInput = $true
    $pinfo.RedirectStandardOutput = $true
    $pinfo.RedirectStandardError = $true
    $pinfo.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $pinfo.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    $pinfo.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'
    $pinfo.EnvironmentVariables['GCM_INTERACTIVE'] = 'never'
    $pinfo.EnvironmentVariables['GH_PROMPT_DISABLED'] = '1'
    $pinfo.EnvironmentVariables['GH_PAGER'] = 'cat'
    $pinfo.EnvironmentVariables['GIT_OPTIONAL_LOCKS'] = '0'

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $pinfo
    if (-not $process.Start()) {
        $process.Dispose()
        throw ('Could not start ' + $script:GitExe + '.')
    }
    try { $process.StandardInput.Close() } catch { }
    return @{
        Process = $process
        OutTask = $process.StandardOutput.ReadToEndAsync()
        ErrTask = $process.StandardError.ReadToEndAsync()
    }
}

function Complete-StatusProcess($Handle) {
    $process = $Handle.Process
    try {
        if (-not $process.WaitForExit(30000)) {
            try { $process.Kill() } catch { }
            return @{ Code = -1; Out = ''; Err = 'Status check timed out after 30 seconds.' }
        }
        return @{
            Code = $process.ExitCode
            Out = $Handle.OutTask.GetAwaiter().GetResult()
            Err = $Handle.ErrTask.GetAwaiter().GetResult()
        }
    } finally {
        $process.Dispose()
    }
}

function New-StatusEntry([string]$Path) {
    return @{
        path = $Path; root = ''; name = ''; ownerRepo = ''; valid = $false; branch = ''; detached = $false
        dirty = $false; dirtyCount = 0; upstream = ''; ahead = 0; behind = 0; error = ''
    }
}

function Apply-StatusOutput($Entry, [string]$Root, [string]$Output) {
    $parsed = Parse-PorcelainV2Status $Output
    $Entry.root = $Root
    $Entry.name = Split-Path -Leaf $Root
    $Entry.ownerRepo = Get-GitHubSlugForRoot $Root
    $Entry.valid = $true
    $Entry.branch = $parsed.Branch
    $Entry.detached = $parsed.Detached
    $Entry.dirty = ($parsed.DirtyCount -gt 0)
    $Entry.dirtyCount = $parsed.DirtyCount
    if ($parsed.Branch -and -not $parsed.Detached -and $parsed.Upstream) {
        $Entry.upstream = $parsed.Upstream
        $Entry.ahead = $parsed.Ahead
        $Entry.behind = $parsed.Behind
    }
}

function Test-HasGitMarker([string]$DirPath) {
    $marker = Join-Path $DirPath '.git'
    return ([IO.Directory]::Exists($marker) -or [IO.File]::Exists($marker))
}

function Get-RepositoryStatuses([string[]]$Paths) {
    $count = $Paths.Count
    $entries = New-Object 'object[]' $count
    $work = New-Object 'System.Collections.Generic.List[hashtable]'

    for ($i = 0; $i -lt $count; $i++) {
        $p = [string]$Paths[$i]
        $entry = New-StatusEntry $p
        $entries[$i] = $entry
        if ([string]::IsNullOrWhiteSpace($p) -or -not [IO.Directory]::Exists($p)) {
            $entry.error = 'Folder not found.'
            continue
        }
        $full = $p
        try { $full = [IO.Path]::GetFullPath($p) } catch { }
        $isRoot = Test-HasGitMarker $full
        $work.Add(@{ Index = $i; Path = $p; Full = $full; Root = $(if ($isRoot) { $full } else { '' }); Phase = $(if ($isRoot) { 'status' } else { 'toplevel' }); Handle = $null })
    }

    $maxParallel = $script:StatusConcurrency
    $active = New-Object 'System.Collections.Generic.List[hashtable]'
    $nextIdx = 0

    while ($nextIdx -lt $work.Count -or $active.Count -gt 0) {
        while ($nextIdx -lt $work.Count -and $active.Count -lt $maxParallel) {
            $item = $work[$nextIdx]
            $nextIdx++
            $entry = $entries[$item.Index]
            try {
                if ($item.Phase -eq 'status') {
                    $item.Handle = Start-StatusProcess $item.Root @('-C', $item.Root, 'status', '--porcelain=v2', '--branch', '--untracked-files=normal')
                } else {
                    $item.Handle = Start-StatusProcess $item.Path @('-C', $item.Path, 'rev-parse', '--show-toplevel')
                }
                $active.Add($item)
            } catch {
                $entry.valid = $false
                $entry.error = $_.Exception.Message
            }
        }

        if ($active.Count -eq 0) { continue }

        $completedIdx = -1
        for ($j = 0; $j -lt $active.Count; $j++) {
            if ($active[$j].Handle.Process.HasExited) { $completedIdx = $j; break }
        }
        if ($completedIdx -lt 0) {
            Start-Sleep -Milliseconds 15
            continue
        }

        $item = $active[$completedIdx]
        $active.RemoveAt($completedIdx)
        $entry = $entries[$item.Index]
        $res = Complete-StatusProcess $item.Handle

        if ($item.Phase -eq 'toplevel') {
            if ($res.Code -ne 0) {
                $entry.valid = $false
                $entry.error = 'Not a Git repository: ' + $item.Path
                continue
            }
            $lines = @(($res.Out -split '\r?\n') | Where-Object { $_.Trim() -ne '' } | Select-Object -First 1)
            if (-not $lines.Count) {
                $entry.valid = $false
                $entry.error = 'Not a Git repository: ' + $item.Path
                continue
            }
            $rootText = [string]$lines[0].Trim()
            try { $rootText = [IO.Path]::GetFullPath($rootText) } catch { }
            $item.Root = $rootText
            $item.Phase = 'status'
            $work.Add($item)
        } else {
            if ($res.Code -ne 0) {
                $detail = $(if ($res.Err.Trim()) { $res.Err.Trim() } elseif ($res.Out.Trim()) { $res.Out.Trim() } else { '' })
                if ($detail -match 'not a git repository') {
                    $entry.valid = $false
                    $entry.error = 'Not a Git repository: ' + $item.Path
                } else {
                    $entry.valid = $false
                    $entry.error = 'Could not read working tree status: ' + (Limit-Text $detail)
                }
                continue
            }
            try {
                Apply-StatusOutput $entry $item.Root $res.Out
            } catch {
                $entry.valid = $false
                $entry.error = $_.Exception.Message
            }
        }
    }

    return @($entries)
}

function Get-CurrentBranchName {
    $r = Invoke-Git -Arguments @('symbolic-ref', '--quiet', '--short', 'HEAD') -AllowFailure
    if ($r.Code -eq 0 -and $r.Out.Trim()) { return $r.Out.Trim() }
    return ''
}

function Invoke-RepositoryBranches([string]$Path) {
    $script:Context.path = $Path
    Initialize-Tools
    $root = Resolve-Repository $Path
    $repoName = Split-Path -Leaf $root
    $script:Context.repo = $repoName
    $script:Context.repoRoot = $root
    $current = Get-CurrentBranchName
    $list = Invoke-Step @('for-each-ref', '--format=%(refname:short)', 'refs/heads') 'branches_failed' 'branches' -AllowFailure
    if ($list.Code -ne 0) {
        Stop-WithFailure 'branches_failed' ('Could not list local branches: ' + (Get-CommandDetail $list)) 'branches'
    }
    $names = @(($list.Out -split '\r?\n') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    return @{
        ok = $true; code = 'branches'; stage = 'complete'
        repo = $repoName; repoRoot = $root; path = $Path
        current = $current; detached = ($current -eq ''); branches = @($names)
        error = ''
    }
}

function Invoke-RepositorySwitchBranch($Job) {
    $requestedPath = [string]$Job.path
    $targetBranch = ([string]$Job.branch).Trim()
    $script:Context.path = $requestedPath
    $script:Stage = 'switch'
    $script:FailureCode = 'switch_failed'
    Initialize-Tools
    $root = Resolve-Repository $requestedPath
    $repoName = Split-Path -Leaf $root
    $script:Context.repo = $repoName
    $script:Context.repoRoot = $root
    if (-not $targetBranch -or $targetBranch.StartsWith('-')) {
        Stop-WithFailure 'invalid_branch' 'No valid local branch was selected.' 'switch'
    }
    $refCheck = Invoke-Git -Arguments @('show-ref', '--verify', '--quiet', ('refs/heads/' + $targetBranch)) -AllowFailure
    if ($refCheck.Code -ne 0) {
        Stop-WithFailure 'branch_missing' ('Local branch does not exist: ' + $targetBranch) 'switch'
    }
    $current = Get-CurrentBranchName
    if ($current -eq $targetBranch) {
        return @{
            ok = $true; code = 'branch_unchanged'; stage = 'complete'
            repo = $repoName; repoRoot = $root; path = $requestedPath
            branch = $current; previous = $current; current = $current; changed = $false
            error = ''
        }
    }
    $status = Invoke-Step @('status', '--porcelain', '--untracked-files=normal') 'status_failed' 'switch' -AllowFailure
    if ($status.Code -ne 0) {
        Stop-WithFailure 'status_failed' ('Could not check working tree status: ' + (Get-CommandDetail $status)) 'switch'
    }
    $changes = @(($status.Out -split '\r?\n') | Where-Object { $_ -ne '' })
    if ($changes.Count -gt 0) {
        Stop-WithFailure 'dirty' ('Working tree has ' + $changes.Count + ' uncommitted or untracked change(s). Commit, discard or stash them manually before switching branches.') 'switch'
    }
    Write-OperationLog ('Switching local branch from ' + $(if ($current) { $current } else { '(detached HEAD)' }) + ' to ' + $targetBranch + '.')
    $sw = Invoke-Step @('switch', '--no-guess', $targetBranch) 'switch_failed' 'switch' -AllowFailure -TimeoutMs 120000
    if ($sw.Code -ne 0) {
        Stop-WithFailure 'switch_failed' ('Could not switch branch. No changes were stashed or discarded. ' + (Get-CommandDetail $sw)) 'switch'
    }
    $newBranch = Get-CurrentBranchName
    if ($newBranch -ne $targetBranch) {
        Stop-WithFailure 'switch_failed' ('Git did not switch to branch ' + $targetBranch + '.') 'switch'
    }
    return @{
        ok = $true; code = 'branch_changed'; stage = 'complete'
        repo = $repoName; repoRoot = $root; path = $requestedPath
        branch = $newBranch; previous = $current; current = $newBranch; changed = $true
        error = ''
    }
}

function Invoke-RepositoryCommit($Job) {
    $requestedPath = [string]$Job.path
    $message = [string]$Job.message
    if ($null -eq $message) { $message = '' }
    $message = $message.Trim()
    $script:Context = @{ path = $requestedPath; mode = 'commit' }
    $script:Stage = 'verify'
    $script:FailureCode = 'commit_failed'
    $script:RepoPath = ''

    if ([string]::IsNullOrWhiteSpace($requestedPath)) {
        Stop-WithFailure 'not_repo' 'No repository folder was provided.' 'verify'
    }
    if ([string]::IsNullOrWhiteSpace($message)) {
        Stop-WithFailure 'invalid_message' 'Enter a commit message.' 'commit'
    }
    Initialize-Tools
    $root = Resolve-Repository $requestedPath
    $repoName = Split-Path -Leaf $root
    $script:Context.repo = $repoName
    $script:Context.repoRoot = $root

    $script:Stage = 'verify'
    $script:FailureCode = 'status_failed'
    $status = Invoke-Step @('status', '--porcelain=v2', '--branch', '--untracked-files=normal') 'status_failed' 'verify' -AllowFailure
    if ($status.Code -ne 0) {
        Stop-WithFailure 'status_failed' ('Could not check working tree status: ' + (Get-CommandDetail $status)) 'verify'
    }
    $parsed = Parse-PorcelainV2Status $status.Out
    if ($parsed.Detached) {
        Stop-WithFailure 'detached' 'HEAD is detached. Check out a branch before committing.' 'verify'
    }
    if (-not $parsed.Branch -or $parsed.Unborn) {
        Stop-WithFailure 'unborn' 'The repository has no current commit or branch yet.' 'verify'
    }
    $script:Context.branch = $parsed.Branch

    $gitDirResult = Invoke-Git -Arguments @('rev-parse', '--absolute-git-dir') -AllowFailure
    if ($gitDirResult.Code -ne 0 -or -not $gitDirResult.Out.Trim()) {
        Stop-WithFailure 'status_failed' ('Could not locate the Git directory: ' + (Get-CommandDetail $gitDirResult)) 'verify'
    }
    $gitDir = $gitDirResult.Out.Trim()
    $markers = @(
        @{ File = 'MERGE_HEAD'; Label = 'merge' },
        @{ File = 'CHERRY_PICK_HEAD'; Label = 'cherry-pick' },
        @{ File = 'REVERT_HEAD'; Label = 'revert' },
        @{ File = 'BISECT_LOG'; Label = 'bisect' },
        @{ Dir = 'rebase-merge'; Label = 'rebase' },
        @{ Dir = 'rebase-apply'; Label = 'rebase' }
    )
    foreach ($marker in $markers) {
        $exists = $false
        if ($marker.ContainsKey('File')) {
            $exists = [IO.File]::Exists((Join-Path $gitDir $marker.File))
        } else {
            $exists = [IO.Directory]::Exists((Join-Path $gitDir $marker.Dir))
        }
        if ($exists) {
            Stop-WithFailure 'operation_in_progress' ('A Git ' + $marker.Label + ' is in progress. Finish or abort it manually before committing.') 'verify'
        }
    }

    $unmerged = Invoke-Git -Arguments @('ls-files', '-u') -AllowFailure
    if ($unmerged.Code -eq 0 -and $unmerged.Out.Trim()) {
        Stop-WithFailure 'unmerged' 'Resolve unmerged paths before committing. No changes were staged or committed.' 'verify'
    }
    if ($parsed.DirtyCount -le 0) {
        return @{
            ok = $false; code = 'nothing_to_commit'; mode = 'commit'; stage = 'verify'; skipped = $true
            error = 'No changes to commit.'
            repo = $repoName; repoRoot = $root; path = $requestedPath; branch = $parsed.Branch
        }
    }

    $script:Stage = 'stage'
    $script:FailureCode = 'stage_failed'
    Write-OperationLog ('Staging all changes including untracked files in ' + $repoName + ' on ' + $parsed.Branch + '.')
    Invoke-Step @('add', '-A') 'stage_failed' 'stage' | Out-Null
    $staged = Invoke-Git -Arguments @('diff', '--cached', '--quiet') -AllowFailure
    if ($staged.Code -eq 0) {
        return @{
            ok = $false; code = 'nothing_to_commit'; mode = 'commit'; stage = 'stage'; skipped = $true
            error = 'No changes to commit after staging.'
            repo = $repoName; repoRoot = $root; path = $requestedPath; branch = $parsed.Branch
        }
    }
    if ($staged.Code -ne 1) {
        Stop-WithFailure 'stage_failed' ('Could not verify staged changes: ' + (Get-CommandDetail $staged)) 'stage'
    }

    $script:Stage = 'commit'
    $script:FailureCode = 'commit_failed'
    $commit = Invoke-Step @('commit', '-m', $message) 'commit_failed' 'commit' -AllowFailure
    if ($commit.Code -ne 0) {
        Stop-WithFailure 'commit_failed' ('Git commit failed. Nothing was pushed. ' + (Get-CommandDetail $commit)) 'commit'
    }
    $head = Invoke-Git -Arguments @('rev-parse', '--short', 'HEAD') -AllowFailure
    $commitHash = if ($head.Code -eq 0) { $head.Out.Trim() } else { '' }
    Write-OperationLog ('Committed ' + $commitHash + ' on ' + $parsed.Branch + ' in ' + $repoName + '.')
    return @{
        ok = $true; code = 'committed'; mode = 'commit'; stage = 'complete'
        repo = $repoName; repoRoot = $root; path = $requestedPath; branch = $parsed.Branch
        commit = $commitHash; message = $message
        error = ''
    }
}

function Invoke-RepositoryCommitPush($Job) {
    $requestedPath = [string]$Job.path
    $message = [string]$Job.message
    if ($null -eq $message) { $message = '' }
    $message = $message.Trim()
    if ([string]::IsNullOrWhiteSpace($message)) {
        Stop-WithFailure 'invalid_message' 'Enter a commit message.' 'commit'
    }

    $alreadyCommitted = [bool]$Job.alreadyCommitted
    $committed = $false
    $commitHash = ''
    $branch = ''
    $repo = ''
    $repoRoot = ''
    if ($alreadyCommitted) {
        $committed = $true
        $commitHash = [string]$Job.commit
        Write-OperationLog ('Commit already completed for this request' + $(if ($commitHash) { ' (' + $commitHash + ')' } else { '' }) + '; continuing with push.')
    } else {
        $commitResult = Invoke-RepositoryCommit $Job
        $committed = [bool]$commitResult.ok
        $commitHash = if ($committed) { [string]$commitResult.commit } else { '' }
        $branch = [string]$commitResult.branch
        $repo = [string]$commitResult.repo
        $repoRoot = [string]$commitResult.repoRoot
    }

    $pushJob = @{
        path = $requestedPath
        mode = 'push'
        setUpstream = [bool]$Job.setUpstream
        allowCredentialSetup = [bool]$Job.allowCredentialSetup
    }
    try {
        $pushResult = Invoke-RepositorySync $pushJob
    } catch {
        if ($script:FailureCode -eq 'gh_helper_missing') {
            $script:Context.committed = $committed
            if ($commitHash) { $script:Context.commit = $commitHash }
            throw
        }
        if (-not $branch -and $script:Context.ContainsKey('branch')) { $branch = [string]$script:Context.branch }
        if (-not $repo -and $script:Context.ContainsKey('repo')) { $repo = [string]$script:Context.repo }
        if (-not $repoRoot -and $script:Context.ContainsKey('repoRoot')) { $repoRoot = [string]$script:Context.repoRoot }
        $failure = @{
            ok = $false; code = $script:FailureCode; stage = $script:Stage
            error = $_.Exception.Message; skipped = $false
            committed = $committed; repo = $repo; repoRoot = $repoRoot
            path = $requestedPath; branch = $branch; message = $message
        }
        if ($commitHash) { $failure['commit'] = $commitHash }
        Write-OperationLog ('Failure: code=' + $failure.code + ' stage=' + $failure.stage + ' error=' + $failure.error)
        return $failure
    }

    if (-not $branch) { $branch = [string]$pushResult.branch }
    if (-not $repo) { $repo = [string]$pushResult.repo }
    if (-not $repoRoot) { $repoRoot = [string]$pushResult.repoRoot }
    if ($committed -and $pushResult.ok) {
        $pushResult['code'] = 'committed_pushed'
        $pushResult['committed'] = $true
        $pushResult['commit'] = $commitHash
    } else {
        $pushResult['committed'] = $committed
        if ($committed) { $pushResult['commit'] = $commitHash }
    }
    $pushResult['message'] = $message
    $pushResult['branch'] = $branch
    $pushResult['repo'] = $repo
    $pushResult['repoRoot'] = $repoRoot
    $pushResult['path'] = $requestedPath
    Write-OperationLog ('Commit & push result: ok=' + $pushResult.ok + ' code=' + $pushResult.code + ' committed=' + $committed + $(if ($commitHash) { ' commit=' + $commitHash } else { '' }))
    return $pushResult
}

function Invoke-RepositorySync($Job) {
    $requestedPath = [string]$Job.path
    $mode = if ($Job.mode) { ([string]$Job.mode).Trim().ToLowerInvariant() } else { 'sync' }
    if ($mode -eq 'commit_push') {
        return Invoke-RepositoryCommitPush $Job
    }
    if ($mode -notin @('sync', 'fetch', 'pull', 'push')) {
        Stop-WithFailure 'invalid_mode' ('Unknown Git Sync mode: ' + $mode) 'request'
    }
    $script:Context = @{ path = $requestedPath; mode = $mode }
    $script:Stage = 'preflight'
    $script:FailureCode = 'error'
    $script:RepoPath = ''

    Initialize-Tools
    $root = Resolve-Repository $requestedPath
    $repoName = Split-Path -Leaf $root
    $script:Context.repo = $repoName
    $script:Context.repoRoot = $root
    Write-OperationLog ('Repository: ' + $root + ' (' + $repoName + ') [mode=' + $mode + ']')

    $script:Stage = 'verify'
    $status = Invoke-Step @('status', '--porcelain=v2', '--branch', '--untracked-files=normal') 'status_failed' 'verify' -AllowFailure
    if ($status.Code -ne 0) {
        Stop-WithFailure 'status_failed' ('Could not check working tree status: ' + (Get-CommandDetail $status)) 'verify'
    }
    $parsed = Parse-PorcelainV2Status $status.Out
    $branch = $parsed.Branch
    $headBefore = $parsed.Oid
    $upstream = if ($branch -and -not $parsed.Detached -and $parsed.Upstream) { Get-UpstreamConfig $branch $parsed.Upstream } else { $null }

    if ($mode -eq 'fetch') {
        if ($branch) { $script:Context.branch = $branch }
        $targetRemote = 'origin'
        if ($upstream -and $upstream.Remote) {
            $targetRemote = $upstream.Remote
        } else {
            $originCheck = Invoke-Git -Arguments @('remote', 'get-url', 'origin') -AllowFailure
            if ($originCheck.Code -ne 0 -or -not $originCheck.Out.Trim()) {
                Stop-WithFailure 'missing_origin' 'No tracking remote or "origin" remote is configured.' 'verify'
            }
        }
        $remoteUrls = @(Get-RemoteUrlsForRemote $targetRemote)
        $githubHttps = @($remoteUrls | Where-Object { Test-GitHubHttpsUrl ([string]$_) } | Sort-Object -Unique)
        if ($githubHttps.Count -gt 0) {
            Initialize-Tools -NeedGhAuth
            Ensure-GitHubCredentialHelper ([bool]$Job.allowCredentialSetup) $githubHttps
        }
        Write-OperationLog ('Fetching remote ' + $targetRemote + ' including tags for ' + $repoName + $(if ($branch) { ' (' + $branch + ')' } else { '' }) + '.')
        Invoke-Step @('fetch', '--prune', '--tags', $targetRemote) 'fetch_failed' 'fetch' -TimeoutMs $script:NetworkTimeoutMs | Out-Null
        return @{
            ok = $true; code = 'fetched'; mode = 'fetch'; stage = 'complete'
            repo = $repoName; repoRoot = $root; branch = $branch
            upstream = $(if ($upstream) { $upstream.Name } else { '' }); remote = $targetRemote; path = $requestedPath
            fetched = $true; pulled = $false; submodules = $false; pushed = $false; newUpstream = $false
            error = ''
        }
    }

    if ($parsed.Detached) {
        Stop-WithFailure 'detached' 'HEAD is detached. Check out a branch before syncing.' 'verify'
    }
    if (-not $branch -or $parsed.Unborn) {
        Stop-WithFailure 'unborn' 'The repository has no current commit or branch yet.' 'verify'
    }
    $script:Context.branch = $branch
    Write-OperationLog ('Current branch: ' + $branch)

    if ($parsed.DirtyCount -gt 0) {
        Stop-WithFailure 'dirty' ('Working tree has ' + $parsed.DirtyCount + ' uncommitted or untracked change(s). Commit, discard or stash them manually before syncing.') 'verify'
    }

    $setUpstream = [bool]$Job.setUpstream
    if (-not $upstream -and ($mode -eq 'pull' -or -not $setUpstream)) {
        Write-OperationLog 'Branch has no upstream; operation stopped before fetching.'
        return @{
            ok = $false; code = 'missing_upstream'; mode = $mode; stage = 'verify'; skipped = $true
            error = ('Branch "' + $branch + '" has no upstream configured.')
            repo = $repoName; repoRoot = $root; branch = $branch; path = $requestedPath
        }
    }

    $targetRemote = 'origin'
    if ($upstream) {
        if (-not $upstream.Remote -or -not $upstream.Merge) {
            Stop-WithFailure 'upstream_invalid' 'Upstream configuration is incomplete; cannot safely sync.' 'verify'
        }
        $targetRemote = $upstream.Remote
    } else {
        $originCheck = Invoke-Git -Arguments @('remote', 'get-url', 'origin') -AllowFailure
        if ($originCheck.Code -ne 0 -or -not $originCheck.Out.Trim()) {
            Stop-WithFailure 'missing_origin' 'This branch has no upstream and no "origin" remote is configured.' 'verify'
        }
    }

    $remoteUrls = @(Get-RemoteUrlsForRemote $targetRemote)
    $githubHttps = @($remoteUrls | Where-Object { Test-GitHubHttpsUrl ([string]$_) } | Sort-Object -Unique)
    if ($githubHttps.Count -gt 0) {
        Initialize-Tools -NeedGhAuth
        Ensure-GitHubCredentialHelper ([bool]$Job.allowCredentialSetup) $githubHttps
    }

    if ($mode -eq 'push') {
        if ($upstream) {
            if ($parsed.Ahead -gt 0) {
                Write-OperationLog ('Pushing ' + $parsed.Ahead + ' local commit(s) on ' + $branch + ' to ' + $upstream.Remote + ' ' + $upstream.Merge + ' (tags are not pushed).')
                $pushArgs = @('-c', 'push.followTags=false', 'push', '--no-follow-tags', $upstream.Remote, ('HEAD:' + $upstream.Merge))
                $push = Invoke-Step $pushArgs 'push_failed' 'push' -AllowFailure -TimeoutMs $script:NetworkTimeoutMs
                if ($push.Code -ne 0) {
                    Stop-WithFailure 'push_failed' ('Git push failed. Nothing was forced and no tags were pushed. ' + (Get-CommandDetail $push)) 'push'
                }
                return @{
                    ok = $true; code = 'pushed'; mode = 'push'; stage = 'complete'
                    repo = $repoName; repoRoot = $root; branch = $branch
                    upstream = $upstream.Name; path = $requestedPath
                    pulled = $false; submodules = $false; pushed = $true; newUpstream = $false
                    error = ''
                }
            }
            Write-OperationLog 'No local commits to push.'
            return @{
                ok = $true; code = 'pushed'; mode = 'push'; stage = 'complete'
                repo = $repoName; repoRoot = $root; branch = $branch
                upstream = $upstream.Name; path = $requestedPath
                pulled = $false; submodules = $false; pushed = $false; newUpstream = $false
                error = ''
            }
        }
        Write-OperationLog ('Branch ' + $branch + ' has no upstream; user confirmed pushing it with push -u origin ' + $branch + '.')
        $pushArgs = @('-c', 'push.followTags=false', 'push', '--no-follow-tags', '-u', 'origin', $branch)
        $push = Invoke-Step $pushArgs 'push_failed' 'push' -AllowFailure -TimeoutMs $script:NetworkTimeoutMs
        if ($push.Code -ne 0) {
            Stop-WithFailure 'push_failed' ('git push -u origin ' + $branch + ' failed. Nothing was forced and no tags were pushed. ' + (Get-CommandDetail $push)) 'push'
        }
        return @{
            ok = $true; code = 'pushed'; mode = 'push'; stage = 'complete'
            repo = $repoName; repoRoot = $root; branch = $branch
            upstream = ('origin/' + $branch); path = $requestedPath
            pulled = $false; submodules = $false; pushed = $true; newUpstream = $true
            error = ''
        }
    }

    Write-OperationLog ('Fetching remote ' + $targetRemote + ' including tags for ' + $repoName + ' (' + $branch + ').')
    Invoke-Step @('fetch', '--prune', '--tags', $targetRemote) 'fetch_failed' 'fetch' -TimeoutMs $script:NetworkTimeoutMs | Out-Null

    $pulled = $false
    $submodules = $false
    $pushed = $false
    $newUpstream = $false
    $resultUpstream = ''
    $hasGitModules = [IO.File]::Exists((Join-Path $root '.gitmodules'))

    if ($upstream) {
        # Fetch already ran above; fast-forward locally without a second remote round-trip.
        $pullArgs = @('-c', 'merge.autoStash=false', 'merge', '--ff-only', $upstream.Name)
        $pull = Invoke-Step $pullArgs 'diverged' 'pull' -AllowFailure -TimeoutMs $script:NetworkTimeoutMs
        if ($pull.Code -ne 0) {
            Stop-WithFailure 'diverged' ('Fast-forward pull failed; the branch may have diverged or another error occurred. No merge, rebase, reset, stash or force-push was attempted. ' + (Get-CommandDetail $pull)) 'pull'
        }
        $headAfterRes = Invoke-Git -Arguments @('rev-parse', 'HEAD') -AllowFailure
        $headAfter = if ($headAfterRes.Code -eq 0) { $headAfterRes.Out.Trim() } else { $headBefore }
        $pulled = ($headBefore -ne '' -and $headAfter -ne '' -and $headAfter -ne $headBefore)
        if ($pulled) {
            Write-OperationLog 'Fast-forward pull updated HEAD.'
            if ($hasGitModules) {
                Invoke-Step @('submodule', 'update', '--init', '--recursive') 'submodule_failed' 'submodules' -TimeoutMs $script:NetworkTimeoutMs | Out-Null
                $submodules = $true
                Write-OperationLog 'Submodules updated.'
            }
        } else {
            Write-OperationLog 'Already up to date (HEAD unchanged).'
        }

        $resultUpstream = $upstream.Name
        if ($mode -eq 'pull') {
            return @{
                ok = $true; code = 'pulled'; mode = 'pull'; stage = 'complete'
                repo = $repoName; repoRoot = $root; branch = $branch
                upstream = $resultUpstream; path = $requestedPath
                pulled = $pulled; submodules = $submodules; pushed = $false; newUpstream = $false
                error = ''
            }
        }
        $aheadCount = if ($pulled) { (Get-AheadBehind $upstream.Name).Ahead } else { $parsed.Ahead }
        if ($aheadCount -gt 0) {
            Write-OperationLog ('Pushing ' + $aheadCount + ' local commit(s) on ' + $branch + ' to ' + $upstream.Remote + ' ' + $upstream.Merge + ' (tags are not pushed).')
            $pushArgs = @('-c', 'push.followTags=false', 'push', '--no-follow-tags', $upstream.Remote, ('HEAD:' + $upstream.Merge))
            $push = Invoke-Step $pushArgs 'push_failed' 'push' -AllowFailure -TimeoutMs $script:NetworkTimeoutMs
            if ($push.Code -ne 0) {
                Stop-WithFailure 'push_failed' ('Git push failed. Nothing was forced and no tags were pushed. ' + (Get-CommandDetail $push)) 'push'
            }
            $pushed = $true
        } else {
            Write-OperationLog 'No local commits to push.'
        }
    } else {
        Write-OperationLog ('Branch ' + $branch + ' has no upstream; user confirmed pushing it with push -u origin ' + $branch + '.')
        $remoteRef = 'refs/remotes/origin/' + $branch
        $hasRemote = Invoke-Git -Arguments @('rev-parse', '--verify', '--quiet', $remoteRef) -AllowFailure
        if ($hasRemote.Code -eq 0) {
            # Fetch already ran above; fast-forward locally without a second remote round-trip.
            $pullArgs = @('-c', 'merge.autoStash=false', 'merge', '--ff-only', ('origin/' + $branch))
            $pull = Invoke-Step $pullArgs 'diverged' 'pull' -AllowFailure -TimeoutMs $script:NetworkTimeoutMs
            if ($pull.Code -ne 0) {
                Stop-WithFailure 'diverged' ('Fast-forward pull from origin/' + $branch + ' failed; the branch may have diverged. No merge, rebase, reset, stash or force-push was attempted. ' + (Get-CommandDetail $pull)) 'pull'
            }
            $headAfterRes = Invoke-Git -Arguments @('rev-parse', 'HEAD') -AllowFailure
            $headAfter = if ($headAfterRes.Code -eq 0) { $headAfterRes.Out.Trim() } else { $headBefore }
            $pulled = ($headBefore -ne '' -and $headAfter -ne '' -and $headAfter -ne $headBefore)
            if ($pulled) {
                Write-OperationLog ('Fast-forward pull from origin/' + $branch + ' updated HEAD.')
                if ($hasGitModules) {
                    Invoke-Step @('submodule', 'update', '--init', '--recursive') 'submodule_failed' 'submodules' -TimeoutMs $script:NetworkTimeoutMs | Out-Null
                    $submodules = $true
                    Write-OperationLog 'Submodules updated.'
                }
            } else {
                Write-OperationLog ('Already up to date with origin/' + $branch + '.')
            }
        } else {
            Write-OperationLog ('origin/' + $branch + ' does not exist yet; creating it with push -u origin ' + $branch + '.')
        }

        $pushArgs = @('-c', 'push.followTags=false', 'push', '--no-follow-tags', '-u', 'origin', $branch)
        $push = Invoke-Step $pushArgs 'push_failed' 'push' -AllowFailure -TimeoutMs $script:NetworkTimeoutMs
        if ($push.Code -ne 0) {
            Stop-WithFailure 'push_failed' ('git push -u origin ' + $branch + ' failed. Nothing was forced and no tags were pushed. ' + (Get-CommandDetail $push)) 'push'
        }
        $pushed = $true
        $newUpstream = $true
        $resultUpstream = 'origin/' + $branch
    }

    return @{
        ok = $true; code = 'synced'; mode = 'sync'; stage = 'complete'
        repo = $repoName; repoRoot = $root; branch = $branch
        upstream = $resultUpstream; path = $requestedPath
        pulled = $pulled; submodules = $submodules; pushed = $pushed; newUpstream = $newUpstream
        error = ''
    }
}

function Write-ProgressLine([string]$ProgressPath, [hashtable]$Entry) {
    if ([string]::IsNullOrEmpty($ProgressPath)) { return }
    try {
        $json = ConvertTo-Json -InputObject $Entry -Depth 10 -Compress
        [IO.File]::AppendAllText($ProgressPath, $json + "`n", [Text.UTF8Encoding]::new($false))
    } catch { }
}

function Invoke-SyncBatch($Job) {
    $items = @($Job.items)
    $progressPath = if ($Job.progressPath) { [string]$Job.progressPath } else { '' }
    $declined = [bool]$Job.declinedCredentials
    $results = New-Object 'System.Collections.Generic.List[hashtable]'

    for ($i = 0; $i -lt $items.Count; $i++) {
        $item = $items[$i]
        $itemPath = [string]$item.path
        $itemMode = if ($item.mode) { [string]$item.mode } elseif ($Job.mode) { [string]$Job.mode } else { 'sync' }
        $allowCred = [bool]$item.allowCredentialSetup
        $setUp = [bool]$item.setUpstream
        Write-ProgressLine $progressPath @{ event = 'start'; index = $i; path = $itemPath }
        Write-OperationLog ('--- Git Sync request: ' + $itemPath + ' [mode=' + $itemMode + '] ---')
        $itemResult = $null
        try {
            $itemMessage = if ($item.message) { [string]$item.message } elseif ($Job.message) { [string]$Job.message } else { '' }
            $itemAlready = if ($item.alreadyCommitted) { $true } elseif ($Job.alreadyCommitted) { $true } else { $false }
            $itemCommit = if ($item.commit) { [string]$item.commit } elseif ($Job.commit) { [string]$Job.commit } else { '' }
            $itemJob = @{
                path = $itemPath; mode = $itemMode; setUpstream = $setUp; allowCredentialSetup = $allowCred
                message = $itemMessage; alreadyCommitted = $itemAlready; commit = $itemCommit
            }
            $itemResult = Invoke-RepositorySync $itemJob
            if (-not $itemResult.ok -and $itemResult.code -eq 'missing_upstream') {
                Write-OperationLog ('Result: ok=False code=missing_upstream ' + [string]$itemResult.error)
            } else {
                Write-OperationLog ('Result: ok=' + $itemResult.ok + ' code=' + $itemResult.code + ' ' + [string]$itemResult.error)
            }
        } catch {
            $itemResult = @{
                ok = $false; code = $script:FailureCode; stage = $script:Stage
                error = $_.Exception.Message; skipped = $false
            }
            foreach ($key in @('path', 'repo', 'repoRoot', 'branch')) {
                if ($script:Context.ContainsKey($key) -and $script:Context[$key]) { $itemResult[$key] = $script:Context[$key] }
            }
            if ($script:Context.committed) {
                $itemResult['committed'] = $true
                if ($script:Context.commit) { $itemResult['commit'] = $script:Context.commit }
            }
            if ($itemResult.code -eq 'gh_helper_missing' -and -not $allowCred) {
                if ($declined) {
                    $itemResult = @{
                        ok = $false; code = 'credential_declined'; stage = 'credentials'; skipped = $false
                        error = 'GitHub CLI credential helper setup was declined.'
                        path = $itemPath; repo = $(if ($itemResult.repo) { $itemResult.repo } else { '' })
                        committed = [bool]$itemResult.committed; commit = [string]$itemResult.commit
                    }
                    Write-OperationLog ('Failure: code=credential_declined stage=credentials error=' + $itemResult.error)
                } else {
                    $remaining = @()
                    for ($j = $i; $j -lt $items.Count; $j++) {
                        $priorCommitted = if ($j -eq $i) { [bool]$itemResult.committed } else { [bool]$items[$j].alreadyCommitted }
                        $priorCommit = if ($j -eq $i -and $itemResult.commit) { [string]$itemResult.commit } elseif ($items[$j].commit) { [string]$items[$j].commit } else { '' }
                        $remaining += @{
                            path = [string]$items[$j].path
                            mode = $(if ($items[$j].mode) { [string]$items[$j].mode } else { '' })
                            setUpstream = [bool]$items[$j].setUpstream
                            allowCredentialSetup = [bool]$items[$j].allowCredentialSetup
                            message = $(if ($items[$j].message) { [string]$items[$j].message } elseif ($Job.message) { [string]$Job.message } else { '' })
                            alreadyCommitted = $priorCommitted
                            commit = $priorCommit
                        }
                    }
                    Write-OperationLog 'Pausing batch to request GitHub CLI credential helper consent.'
                    return @{
                        ok = $false; code = 'batch_needs_credential'; stage = 'credentials'
                        results = @($results.ToArray())
                        promptRepo = $(if ($itemResult.repo) { [string]$itemResult.repo } else { '' })
                        promptPath = $itemPath
                        remaining = @($remaining)
                        error = $itemResult.error
                    }
                }
            } else {
                Write-OperationLog ('Failure: code=' + $itemResult.code + ' stage=' + $itemResult.stage + ' error=' + $itemResult.error)
            }
        }
        $record = @{ path = $itemPath; result = $itemResult }
        $results.Add($record)
        Write-ProgressLine $progressPath @{ event = 'done'; index = $i; path = $itemPath; ok = [bool]$itemResult.ok; code = [string]$itemResult.code }
    }

    return @{
        ok = $true; code = 'batch_complete'; stage = 'complete'
        results = @($results.ToArray())
        error = ''
    }
}

try {
    if (-not [IO.File]::Exists($RequestPath)) { throw 'Git Sync request file is missing.' }
    $job = [IO.File]::ReadAllText($RequestPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
    if ($null -eq $job -or -not $job.command) { throw 'Invalid Git Sync request.' }

    if ($job.logPath -and ([string]$job.logPath).Trim()) {
        $logPath = [string]$job.logPath
        $logDir = Split-Path -Parent $logPath
        if ($logDir -and -not [IO.Directory]::Exists($logDir)) { [void][IO.Directory]::CreateDirectory($logDir) }
        $script:LogPath = $logPath
    }

    $command = [string]$job.command
    if ($command -eq 'status') {
        $script:Stage = 'status'
        $script:FailureCode = 'git_missing'
        $script:GitExe = Find-Executable 'git.exe' 'git_missing' 'Git is not installed or git.exe is not on PATH. Install Git and restart Unified Assist.'
        $pathList = @($job.paths | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
        $entries = if ($pathList.Count -gt 0) { @(Get-RepositoryStatuses $pathList) } else { @() }
        Write-Result @{ ok = $true; repos = @($entries) }
    } elseif ($command -eq 'branches') {
        $result = Invoke-RepositoryBranches ([string]$job.path)
        Write-OperationLog ('Branch list requested for ' + [string]$result.repo + ' (current: ' + [string]$result.current + ').')
        Write-Result $result
    } elseif ($command -eq 'switch') {
        Write-OperationLog ('--- Git Sync branch switch request: ' + [string]$job.path + ' -> ' + [string]$job.branch + ' ---')
        $result = Invoke-RepositorySwitchBranch $job
        Write-OperationLog ('Result: ok=' + $result.ok + ' code=' + $result.code + ' ' + [string]$result.error)
        Write-Result $result
    } elseif ($command -eq 'sync') {
        Write-OperationLog ('--- Git Sync request: ' + [string]$job.path + ' ---')
        $result = Invoke-RepositorySync $job
        Write-OperationLog ('Result: ok=' + $result.ok + ' code=' + $result.code + ' ' + [string]$result.error)
        Write-Result $result
    } elseif ($command -eq 'commit') {
        Write-OperationLog ('--- Git Sync commit request: ' + [string]$job.path + ' ---')
        $result = Invoke-RepositoryCommit $job
        Write-OperationLog ('Result: ok=' + $result.ok + ' code=' + $result.code + ' ' + [string]$result.error)
        Write-Result $result
    } elseif ($command -eq 'sync_batch') {
        $result = Invoke-SyncBatch $job
        Write-Result $result
    } else {
        Stop-WithFailure 'invalid_request' ('Unknown Git Sync command: ' + $command) 'request'
    }
} catch {
    $result = @{
        ok = $false; code = $script:FailureCode; stage = $script:Stage
        error = $_.Exception.Message; skipped = $false
    }
    foreach ($key in @('path', 'repo', 'repoRoot', 'branch')) {
        if ($script:Context.ContainsKey($key) -and $script:Context[$key]) { $result[$key] = $script:Context[$key] }
    }
    if ($script:Context.committed) {
        $result['committed'] = $true
        if ($script:Context.commit) { $result['commit'] = $script:Context.commit }
    }
    Write-OperationLog ('Failure: code=' + $result.code + ' stage=' + $result.stage + ' error=' + $result.error)
    try { Write-Result $result } catch { }
    exit 1
}
