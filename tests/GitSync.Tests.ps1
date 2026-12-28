#Requires -Version 5.1
param(
    [string]$AhkPath = ''
)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$sourcePath = Join-Path $repoRoot '1- Running'
$workerPath = Join-Path $sourcePath 'Modules\GitSyncWorker.ps1'
$modulePath = Join-Path $sourcePath 'Modules\gitSync.ahk'
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('UA-GS-Test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $testRoot
$utf8 = [System.Text.UTF8Encoding]::new($false)
$script:passed = 0
$script:repoCounter = 0
$script:logCounter = 0
$script:globalConfig = Join-Path $testRoot 'global.gitconfig'
$script:systemConfig = Join-Path $testRoot 'system.gitconfig'
$script:mockLog = Join-Path $testRoot 'gh-commands.log'
$mockBin = Join-Path $testRoot 'mockbin'
$null = New-Item -ItemType Directory -Path $mockBin
$emptyBin = Join-Path $testRoot 'emptybin'
$null = New-Item -ItemType Directory -Path $emptyBin
$winPs = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$requestPath = Join-Path $testRoot 'request.json'
$responsePath = Join-Path $testRoot 'response.json'

function Assert-True($Condition, [string]$Message) {
    if (-not $Condition) { throw "FAIL: $Message" }
    $script:passed++
    Write-Host "PASS: $Message"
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

function Invoke-External {
    param(
        [Parameter(Mandatory=$true)][string]$FilePath,
        [string[]]$Arguments = @(),
        [int]$TimeoutMs = 60000
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = ($Arguments | ForEach-Object { Quote-Argument ([string]$_) }) -join ' '
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $psi.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    try {
        if (-not $process.Start()) { throw "Could not start $FilePath." }
        try { $process.StandardInput.Close() } catch { }
        $outTask = $process.StandardOutput.ReadToEndAsync()
        $errTask = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutMs)) {
            try { $process.Kill() } catch { }
            throw "Command timed out: $FilePath $($psi.Arguments)"
        }
        return [pscustomobject]@{
            Code = $process.ExitCode
            Out = $outTask.GetAwaiter().GetResult()
            Err = $errTask.GetAwaiter().GetResult()
        }
    } finally {
        $process.Dispose()
    }
}

# Preserve and isolate the environment for every git/gh child process.
$envNames = @('PATH', 'GIT_CONFIG_GLOBAL', 'GIT_CONFIG_SYSTEM', 'GIT_CONFIG_NOSYSTEM', 'UA_GS_TEST_MODE', 'UA_GS_TEST_LOG', 'UA_GS_TEST_GITCONFIG')
$savedEnv = @{}
foreach ($name in $envNames) {
    $savedEnv[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}

try {
    $mockSource = @'
using System;
using System.IO;
public class MockGitSyncGh {
    public static int Main(string[] a) {
        string mode = Environment.GetEnvironmentVariable("UA_GS_TEST_MODE") ?? "";
        string log = Environment.GetEnvironmentVariable("UA_GS_TEST_LOG");
        if (!String.IsNullOrEmpty(log)) File.AppendAllText(log, String.Join(" ", a) + Environment.NewLine);
        if (a.Length >= 2 && a[0] == "auth" && a[1] == "status") {
            if (mode == "gh-auth-fail") { Console.Error.WriteLine("not logged in to any GitHub host"); return 1; }
            Console.WriteLine("Logged in to github.com account tester");
            return 0;
        }
        if (a.Length >= 2 && a[0] == "auth" && a[1] == "setup-git") {
            if (mode == "gh-setup-fail") { Console.Error.WriteLine("setup-git denied"); return 1; }
            string cfg = Environment.GetEnvironmentVariable("UA_GS_TEST_GITCONFIG");
            if (!String.IsNullOrEmpty(cfg)) {
                string text = File.Exists(cfg) ? File.ReadAllText(cfg) : "";
                if (!text.Contains("!gh auth git-credential")) {
                    File.AppendAllText(cfg, Environment.NewLine + "[credential \"https://github.com\"]" + Environment.NewLine + "\thelper = !gh auth git-credential" + Environment.NewLine);
                }
            }
            return 0;
        }
        Console.Error.WriteLine("unexpected gh command: " + String.Join(" ", a));
        return 3;
    }
}
'@
    $mockSourcePath = Join-Path $testRoot 'MockGitSyncGh.cs'
    [IO.File]::WriteAllText($mockSourcePath, $mockSource, $utf8)
    $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (-not (Test-Path -LiteralPath $csc)) { $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
    if (-not (Test-Path -LiteralPath $csc)) { throw 'The .NET Framework C# compiler is unavailable.' }
    $mockExe = Join-Path $mockBin 'gh.exe'
    $compileResult = Invoke-External -FilePath $csc -Arguments @('/nologo', '/target:exe', ('/out:' + $mockExe), $mockSourcePath)
    if ($compileResult.Code -ne 0 -or -not (Test-Path -LiteralPath $mockExe)) {
        throw "Could not compile mock gh.exe: $($compileResult.Err) $($compileResult.Out)"
    }
    $script:gitExe = (Get-Command git.exe -CommandType Application | Select-Object -First 1).Source
    if (-not $script:gitExe) { throw 'git.exe was not found on PATH.' }
    if (-not (Test-Path -LiteralPath $winPs)) { throw "Windows PowerShell was not found: $winPs" }

    $env:PATH = "$mockBin;$($savedEnv['PATH'])"
    $env:UA_GS_TEST_LOG = $script:mockLog
    $env:UA_GS_TEST_GITCONFIG = $script:globalConfig
    $env:GIT_CONFIG_GLOBAL = $script:globalConfig
    $env:GIT_CONFIG_SYSTEM = $script:systemConfig
    $env:GIT_CONFIG_NOSYSTEM = '1'
    $env:UA_GS_TEST_MODE = ''
    [IO.File]::WriteAllText($script:systemConfig, '', $utf8)

    function Reset-GlobalGitConfig {
        [IO.File]::WriteAllText($script:globalConfig, "[protocol `"file`"]`n`tallow = always`n[init]`n`tdefaultBranch = main`n", $utf8)
    }
    function Clear-MockLog {
        [IO.File]::WriteAllText($script:mockLog, '', $utf8)
    }
    function Read-MockLog {
        if (Test-Path -LiteralPath $script:mockLog) { return [IO.File]::ReadAllText($script:mockLog) }
        return ''
    }
    function Read-Log([string]$Path) {
        if ($Path -and (Test-Path -LiteralPath $Path)) { return [IO.File]::ReadAllText($Path) }
        return ''
    }

    function Invoke-Git {
        param(
            [Parameter(Mandatory=$true)][string]$Repo,
            [string[]]$Arguments = @(),
            [switch]$AllowFailure
        )
        $result = Invoke-External -FilePath $script:gitExe -Arguments (@('-C', $Repo) + @($Arguments))
        if (-not $AllowFailure -and $result.Code -ne 0) {
            throw ("git {0} failed in {1} (exit {2}): {3} {4}" -f ($Arguments -join ' '), $Repo, $result.Code, $result.Err.Trim(), $result.Out.Trim())
        }
        return $result
    }
    function Invoke-GitOk {
        param([Parameter(Mandatory=$true)][string]$Repo, [string[]]$Arguments = @())
        $null = Invoke-Git -Repo $Repo -Arguments $Arguments
    }
    function Get-GitText {
        param([Parameter(Mandatory=$true)][string]$Repo, [string[]]$Arguments = @(), [switch]$AllowFailure)
        $result = Invoke-Git -Repo $Repo -Arguments $Arguments -AllowFailure:$AllowFailure
        if ($result.Code -ne 0) { return '' }
        return ([string]$result.Out).Trim()
    }
    function Write-RepoFile {
        param([string]$Repo, [string]$RelativePath, [string]$Content)
        $full = Join-Path $Repo $RelativePath
        $directory = Split-Path -Parent $full
        if ($directory -and -not [IO.Directory]::Exists($directory)) { [void][IO.Directory]::CreateDirectory($directory) }
        [IO.File]::WriteAllText($full, $Content, $utf8)
    }
    function Commit-RepoFile {
        param([string]$Repo, [string]$RelativePath, [string]$Content, [string]$Message)
        Write-RepoFile -Repo $Repo -RelativePath $RelativePath -Content $Content
        Invoke-GitOk -Repo $Repo -Arguments @('add', '--', $RelativePath)
        Invoke-GitOk -Repo $Repo -Arguments @('commit', '-q', '-m', $Message)
    }
    function New-TestRepo {
        param([string]$Label = 'repo')
        $script:repoCounter++
        $base = Join-Path $testRoot ("r{0}-{1}" -f $script:repoCounter, $Label)
        $bare = Join-Path $base 'remote.git'
        $seed = Join-Path $base 'seed'
        $work = Join-Path $base 'work'
        [void][IO.Directory]::CreateDirectory($base)
        Invoke-GitOk -Repo $testRoot -Arguments @('init', '-q', '--bare', $bare)
        Invoke-GitOk -Repo $testRoot -Arguments @('init', '-q', $seed)
        Invoke-GitOk -Repo $seed -Arguments @('symbolic-ref', 'HEAD', 'refs/heads/main')
        Invoke-GitOk -Repo $seed -Arguments @('config', 'user.email', 'test@example.com')
        Invoke-GitOk -Repo $seed -Arguments @('config', 'user.name', 'Test User')
        Write-RepoFile -Repo $seed -RelativePath 'readme.txt' -Content "initial`n"
        Invoke-GitOk -Repo $seed -Arguments @('add', '.')
        Invoke-GitOk -Repo $seed -Arguments @('commit', '-q', '-m', 'initial')
        Invoke-GitOk -Repo $seed -Arguments @('remote', 'add', 'origin', $bare)
        Invoke-GitOk -Repo $seed -Arguments @('push', '-q', '-u', 'origin', 'main')
        Invoke-GitOk -Repo $bare -Arguments @('symbolic-ref', 'HEAD', 'refs/heads/main')
        Invoke-GitOk -Repo $testRoot -Arguments @('clone', '-q', $bare, $work)
        Invoke-GitOk -Repo $work -Arguments @('config', 'user.email', 'test@example.com')
        Invoke-GitOk -Repo $work -Arguments @('config', 'user.name', 'Test User')
        return [pscustomobject]@{ Base = $base; Bare = $bare; Seed = $seed; Work = $work }
    }
    function New-LocalRepo {
        param([string]$Label = 'local')
        $script:repoCounter++
        $repo = Join-Path $testRoot ("local-{0}-{1}" -f $script:repoCounter, $Label)
        [void][IO.Directory]::CreateDirectory($repo)
        Invoke-GitOk -Repo $testRoot -Arguments @('init', '-q', $repo)
        Invoke-GitOk -Repo $repo -Arguments @('symbolic-ref', 'HEAD', 'refs/heads/main')
        Invoke-GitOk -Repo $repo -Arguments @('config', 'user.email', 'test@example.com')
        Invoke-GitOk -Repo $repo -Arguments @('config', 'user.name', 'Test User')
        Commit-RepoFile -Repo $repo -RelativePath 'readme.txt' -Content "local`n" -Message 'initial'
        return $repo
    }
    function New-Clone {
        param([Parameter(Mandatory=$true)]$Repo, [Parameter(Mandatory=$true)][string]$Suffix)
        $dest = Join-Path $Repo.Base ("clone-" + $Suffix)
        Invoke-GitOk -Repo $testRoot -Arguments @('clone', '-q', $Repo.Bare, $dest)
        Invoke-GitOk -Repo $dest -Arguments @('config', 'user.email', 'test@example.com')
        Invoke-GitOk -Repo $dest -Arguments @('config', 'user.name', 'Test User')
        return $dest
    }

    function Invoke-Worker {
        param([Parameter(Mandatory=$true)]$Payload)
        [IO.File]::WriteAllText($requestPath, (ConvertTo-Json -InputObject $Payload -Depth 10 -Compress), $utf8)
        foreach ($path in @($responsePath, ($responsePath + '.partial'))) {
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
        }
        $processResult = Invoke-External -FilePath $winPs -Arguments @(
            '-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
            '-File', $workerPath, '-RequestPath', $requestPath, '-ResponsePath', $responsePath
        ) -TimeoutMs 120000
        if (-not (Test-Path -LiteralPath $responsePath)) {
            throw ("Worker produced no response (exit {0}): {1} {2}" -f $processResult.Code, $processResult.Err, $processResult.Out)
        }
        $response = [IO.File]::ReadAllText($responsePath, [Text.Encoding]::UTF8) | ConvertFrom-Json
        $response | Add-Member -NotePropertyName '__exit' -NotePropertyValue $processResult.Code -Force
        return $response
    }
    function Invoke-Status {
        param([string[]]$Paths)
        $payload = [ordered]@{ command = 'status'; paths = @($Paths) }
        return Invoke-Worker -Payload $payload
    }
    function Invoke-Sync {
        param(
            [Parameter(Mandatory=$true)][string]$RepoPath,
            [switch]$SetUpstream,
            [switch]$AllowCredentialSetup,
            [string]$LogPath = ''
        )
        if (-not $LogPath) {
            $script:logCounter++
            $LogPath = Join-Path $testRoot ("logs\sync-{0}.log" -f $script:logCounter)
        }
        $payload = [ordered]@{
            command = 'sync'
            path = $RepoPath
            setUpstream = [bool]$SetUpstream
            allowCredentialSetup = [bool]$AllowCredentialSetup
            logPath = $LogPath
        }
        $result = Invoke-Worker -Payload $payload
        return [pscustomobject]@{ Result = $result; LogPath = $LogPath; Log = (Read-Log -Path $LogPath) }
    }
    function Invoke-Branches {
        param([Parameter(Mandatory=$true)][string]$RepoPath)
        $payload = [ordered]@{ command = 'branches'; path = $RepoPath }
        return Invoke-Worker -Payload $payload
    }
    function Invoke-SwitchBranch {
        param(
            [Parameter(Mandatory=$true)][string]$RepoPath,
            [Parameter(Mandatory=$true)][string]$Branch
        )
        $script:logCounter++
        $LogPath = Join-Path $testRoot ("logs\switch-{0}.log" -f $script:logCounter)
        $payload = [ordered]@{
            command = 'switch'
            path = $RepoPath
            branch = $Branch
            logPath = $LogPath
        }
        $result = Invoke-Worker -Payload $payload
        return [pscustomobject]@{ Result = $result; LogPath = $LogPath; Log = (Read-Log -Path $LogPath) }
    }
    function Invoke-Commit {
        param(
            [Parameter(Mandatory=$true)][string]$RepoPath,
            [Parameter(Mandatory=$true)][string]$Message
        )
        $script:logCounter++
        $LogPath = Join-Path $testRoot ("logs\commit-{0}.log" -f $script:logCounter)
        $payload = [ordered]@{
            command = 'commit'
            path = $RepoPath
            message = $Message
            logPath = $LogPath
        }
        $result = Invoke-Worker -Payload $payload
        return [pscustomobject]@{ Result = $result; LogPath = $LogPath; Log = (Read-Log -Path $LogPath) }
    }
    function Invoke-CommitPush {
        param(
            [Parameter(Mandatory=$true)][string]$RepoPath,
            [Parameter(Mandatory=$true)][string]$Message,
            [switch]$SetUpstream,
            [switch]$AllowCredentialSetup
        )
        $script:logCounter++
        $LogPath = Join-Path $testRoot ("logs\commit-push-{0}.log" -f $script:logCounter)
        $payload = [ordered]@{
            command = 'sync'
            path = $RepoPath
            mode = 'commit_push'
            message = $Message
            setUpstream = [bool]$SetUpstream
            allowCredentialSetup = [bool]$AllowCredentialSetup
            logPath = $LogPath
        }
        $result = Invoke-Worker -Payload $payload
        return [pscustomobject]@{ Result = $result; LogPath = $LogPath; Log = (Read-Log -Path $LogPath) }
    }

    Reset-GlobalGitConfig
    Assert-True ((Get-GitText -Repo $testRoot -Arguments @('config', '--file', $script:globalConfig, 'protocol.file.allow')) -eq 'always') 'Isolated global git configuration enables local submodule transport'

    # ------------------------------------------------------------------
    # Status: clean, dirty/untracked, detached, ahead, behind, diverged,
    # subfolder, not-a-repository and missing folder.
    # ------------------------------------------------------------------
    Write-Host '--- Status tests ---'
    $statusBase = New-TestRepo -Label 'status'
    $dirtyClone = New-Clone -Repo $statusBase -Suffix 'dirty'
    $detachedClone = New-Clone -Repo $statusBase -Suffix 'detached'
    $aheadClone = New-Clone -Repo $statusBase -Suffix 'ahead'
    $behindClone = New-Clone -Repo $statusBase -Suffix 'behind'
    $divergedClone = New-Clone -Repo $statusBase -Suffix 'diverged'
    $subfolderClone = New-Clone -Repo $statusBase -Suffix 'subfolder'
    $cleanClone = $statusBase.Work
    Write-RepoFile -Repo $subfolderClone -RelativePath 'nested\sub\placeholder.txt' -Content "x`n"

    Write-RepoFile -Repo $dirtyClone -RelativePath 'readme.txt' -Content "modified`n"
    Write-RepoFile -Repo $dirtyClone -RelativePath 'untracked-dir\one.txt' -Content "1`n"
    Write-RepoFile -Repo $dirtyClone -RelativePath 'untracked-dir\two.txt' -Content "2`n"
    Invoke-GitOk -Repo $detachedClone -Arguments @('checkout', '-q', '--detach', 'HEAD')
    Commit-RepoFile -Repo $aheadClone -RelativePath 'ahead.txt' -Content "ahead`n" -Message 'local ahead'

    Commit-RepoFile -Repo $statusBase.Seed -RelativePath 'remote.txt' -Content "remote`n" -Message 'remote commit'
    Invoke-GitOk -Repo $statusBase.Seed -Arguments @('push', '-q', 'origin', 'main')
    Invoke-GitOk -Repo $behindClone -Arguments @('fetch', '-q', 'origin')
    Invoke-GitOk -Repo $divergedClone -Arguments @('fetch', '-q', 'origin')
    Commit-RepoFile -Repo $divergedClone -RelativePath 'local.txt' -Content "local`n" -Message 'local commit'

    $nonRepo = Join-Path $testRoot 'not-a-repo'
    [void][IO.Directory]::CreateDirectory($nonRepo)
    $missingFolder = Join-Path $testRoot 'missing-folder'
    $subFolder = Join-Path $subfolderClone 'nested\sub'

    Clear-MockLog
    $statusPaths = @($cleanClone, $dirtyClone, $detachedClone, $aheadClone, $behindClone, $divergedClone, $subFolder, $nonRepo, $missingFolder)
    $statusResult = Invoke-Status -Paths $statusPaths
    $repos = @($statusResult.repos)
    Assert-True ($statusResult.ok -eq $true -and $statusResult.__exit -eq 0 -and $repos.Count -eq 9) 'Status returns a successful result for every requested path'
    Assert-True ((Read-MockLog).Trim() -eq '') 'Local status does not invoke GitHub CLI'

    $cleanEntry = $repos[0]
    Assert-True ($cleanEntry.valid -and $cleanEntry.branch -eq 'main' -and -not $cleanEntry.detached -and -not $cleanEntry.dirty -and $cleanEntry.dirtyCount -eq 0 -and $cleanEntry.upstream -eq 'origin/main' -and $cleanEntry.ahead -eq 0 -and $cleanEntry.behind -eq 0 -and $cleanEntry.error -eq '') 'Clean repository reports branch, upstream and zero divergence'

    $dirtyEntry = $repos[1]
    Assert-True ($dirtyEntry.valid -and $dirtyEntry.dirty -and $dirtyEntry.dirtyCount -eq 2 -and $dirtyEntry.upstream -eq 'origin/main') 'Dirty status counts modified tracked file and untracked directory'

    $detachedEntry = $repos[2]
    Assert-True ($detachedEntry.valid -and $detachedEntry.detached -and $detachedEntry.branch -eq '' -and $detachedEntry.upstream -eq '') 'Detached HEAD is reported without a branch or upstream'

    $aheadEntry = $repos[3]
    Assert-True ($aheadEntry.valid -and -not $aheadEntry.dirty -and $aheadEntry.ahead -eq 1 -and $aheadEntry.behind -eq 0) 'Ahead count reflects a local commit'

    $behindEntry = $repos[4]
    Assert-True ($behindEntry.valid -and $behindEntry.ahead -eq 0 -and $behindEntry.behind -eq 1) 'Behind count reflects a fetched remote commit'

    $divergedEntry = $repos[5]
    Assert-True ($divergedEntry.valid -and $divergedEntry.ahead -eq 1 -and $divergedEntry.behind -eq 1) 'Diverged status reports both ahead and behind counts'

    $subEntry = $repos[6]
    Assert-True ($subEntry.valid -and ([IO.Path]::GetFullPath($subEntry.root)) -eq ([IO.Path]::GetFullPath($subfolderClone)) -and $subEntry.name -eq 'clone-subfolder') 'Status resolves a repository subfolder to its repository root'

    $nonRepoEntry = $repos[7]
    Assert-True (-not $nonRepoEntry.valid -and $nonRepoEntry.error -match 'Not a Git repository') 'Non-repository folder is reported invalid with a clear error'

    $missingEntry = $repos[8]
    Assert-True (-not $missingEntry.valid -and $missingEntry.error -match 'Folder not found') 'Missing folder is reported invalid with a clear error'

    # ------------------------------------------------------------------
    # Local branch listing and switching.
    # ------------------------------------------------------------------
    Write-Host '--- Branch listing and switching tests ---'
    Reset-GlobalGitConfig
    $branchRepo = New-TestRepo -Label 'branch-switch'
    Invoke-GitOk -Repo $branchRepo.Work -Arguments @('checkout', '-q', '-b', 'feature')
    Commit-RepoFile -Repo $branchRepo.Work -RelativePath 'feature.txt' -Content "feature`n" -Message 'feature commit'
    Invoke-GitOk -Repo $branchRepo.Work -Arguments @('checkout', '-q', 'main')

    Clear-MockLog
    $branchList = Invoke-Branches -RepoPath $branchRepo.Work
    $branchNames = @($branchList.branches)
    Assert-True ($branchList.ok -eq $true -and $branchList.code -eq 'branches' -and $branchList.current -eq 'main' -and -not $branchList.detached -and $branchNames -contains 'main' -and $branchNames -contains 'feature' -and $branchList.__exit -eq 0) 'Branch listing reports local branches and current branch'
    Assert-True ((Read-MockLog).Trim() -eq '') 'Local branch listing does not invoke GitHub CLI'

    $switch = Invoke-SwitchBranch -RepoPath $branchRepo.Work -Branch 'feature'
    Assert-True ($switch.Result.ok -eq $true -and $switch.Result.code -eq 'branch_changed' -and $switch.Result.branch -eq 'feature' -and $switch.Result.previous -eq 'main' -and $switch.Result.changed -eq $true -and $switch.Result.__exit -eq 0) 'Switch branch changes the checked-out branch and reports it'
    Assert-True ((Get-GitText -Repo $branchRepo.Work -Arguments @('symbolic-ref', '--quiet', '--short', 'HEAD')) -eq 'feature' -and (Test-Path -LiteralPath (Join-Path $branchRepo.Work 'feature.txt'))) 'Working tree is checked out on the selected branch'
    Assert-True ($switch.Log.Contains('--- Git Sync branch switch request:') -and $switch.Log.Contains('Switching local branch from main to feature.')) 'Branch switch records request and switch details in its log'
    Assert-True ((Read-MockLog).Trim() -eq '') 'Local branch switch does not invoke GitHub CLI'

    $same = Invoke-SwitchBranch -RepoPath $branchRepo.Work -Branch 'feature'
    Assert-True ($same.Result.ok -eq $true -and $same.Result.code -eq 'branch_unchanged' -and $same.Result.branch -eq 'feature' -and $same.Result.changed -eq $false) 'Switching to the current branch is a no-op'
    Assert-True (-not [regex]::IsMatch($same.Log, '> git\.exe .*"switch"')) 'Current-branch no-op runs no branch switch command'

    $missingBranch = Invoke-SwitchBranch -RepoPath $branchRepo.Work -Branch 'does-not-exist'
    Assert-True (-not $missingBranch.Result.ok -and $missingBranch.Result.code -eq 'branch_missing' -and $missingBranch.Result.stage -eq 'switch' -and (Get-GitText -Repo $branchRepo.Work -Arguments @('symbolic-ref', '--quiet', '--short', 'HEAD')) -eq 'feature') 'Switching to a missing local branch fails without changing HEAD'
    Assert-True (-not [regex]::IsMatch($missingBranch.Log, '> git\.exe .*"switch"')) 'Missing-branch failure runs no branch switch command'

    $invalidBranch = Invoke-SwitchBranch -RepoPath $branchRepo.Work -Branch '--force'
    Assert-True (-not $invalidBranch.Result.ok -and $invalidBranch.Result.code -eq 'invalid_branch' -and $invalidBranch.Result.stage -eq 'switch') 'Branch names starting with a dash are rejected'

    Write-RepoFile -Repo $branchRepo.Work -RelativePath 'feature.txt' -Content "local edit`n"
    $dirtySwitch = Invoke-SwitchBranch -RepoPath $branchRepo.Work -Branch 'main'
    Assert-True (-not $dirtySwitch.Result.ok -and $dirtySwitch.Result.code -eq 'dirty' -and $dirtySwitch.Result.stage -eq 'switch' -and $dirtySwitch.Result.error -match 'uncommitted or untracked') 'Dirty working tree blocks branch switching'
    Assert-True ((Get-GitText -Repo $branchRepo.Work -Arguments @('symbolic-ref', '--quiet', '--short', 'HEAD')) -eq 'feature' -and [IO.File]::ReadAllText((Join-Path $branchRepo.Work 'feature.txt')) -eq "local edit`n" -and (Get-GitText -Repo $branchRepo.Work -Arguments @('stash', 'list')) -eq '') 'Dirty switch block keeps current branch, local edits and no stash'
    Assert-True (-not [regex]::IsMatch($dirtySwitch.Log, '> git\.exe .*"switch"')) 'Dirty switch block runs no branch switch command'
    Write-RepoFile -Repo $branchRepo.Work -RelativePath 'feature.txt' -Content "feature`n"

    Write-RepoFile -Repo $branchRepo.Work -RelativePath 'untracked.txt' -Content "untracked`n"
    $untrackedSwitch = Invoke-SwitchBranch -RepoPath $branchRepo.Work -Branch 'main'
    Assert-True (-not $untrackedSwitch.Result.ok -and $untrackedSwitch.Result.code -eq 'dirty' -and (Test-Path -LiteralPath (Join-Path $branchRepo.Work 'untracked.txt'))) 'Untracked files also block branch switching without being removed'
    Remove-Item -LiteralPath (Join-Path $branchRepo.Work 'untracked.txt') -Force

    Invoke-GitOk -Repo $branchRepo.Work -Arguments @('checkout', '-q', '--detach', 'HEAD')
    $detachedList = Invoke-Branches -RepoPath $branchRepo.Work
    Assert-True ($detachedList.ok -eq $true -and $detachedList.detached -eq $true -and $detachedList.current -eq '' -and @($detachedList.branches) -contains 'main') 'Branch listing identifies detached HEAD and still lists local branches'
    $detachedSwitch = Invoke-SwitchBranch -RepoPath $branchRepo.Work -Branch 'main'
    Assert-True ($detachedSwitch.Result.ok -eq $true -and $detachedSwitch.Result.code -eq 'branch_changed' -and $detachedSwitch.Result.previous -eq '' -and $detachedSwitch.Result.branch -eq 'main' -and (Get-GitText -Repo $branchRepo.Work -Arguments @('symbolic-ref', '--quiet', '--short', 'HEAD')) -eq 'main') 'Switching to a local branch works from a clean detached HEAD'

    $notRepoBranches = Invoke-Branches -RepoPath $nonRepo
    Assert-True (-not $notRepoBranches.ok -and $notRepoBranches.code -eq 'not_repo' -and $notRepoBranches.error -match 'Not a Git repository') 'Branch listing rejects non-repository folders'

    # ------------------------------------------------------------------
    # Manual commit: stage all, commit locally, never push; safety blocks.
    # ------------------------------------------------------------------
    Write-Host '--- Manual commit tests ---'
    Reset-GlobalGitConfig
    $commitRepo = New-TestRepo -Label 'commit'
    $commitHeadBefore = Get-GitText -Repo $commitRepo.Work -Arguments @('rev-parse', 'HEAD')
    $commitRemoteBefore = Get-GitText -Repo $commitRepo.Bare -Arguments @('rev-parse', 'refs/heads/main')
    Write-RepoFile -Repo $commitRepo.Work -RelativePath 'readme.txt' -Content "updated`n"
    Write-RepoFile -Repo $commitRepo.Work -RelativePath 'notes\new.txt' -Content "new`n"
    Clear-MockLog
    $r = Invoke-Commit -RepoPath $commitRepo.Work -Message 'Commit all changes'
    Assert-True ($r.Result.ok -eq $true -and $r.Result.code -eq 'committed' -and $r.Result.mode -eq 'commit' -and $r.Result.stage -eq 'complete' -and $r.Result.repo -eq 'work' -and $r.Result.branch -eq 'main' -and $r.Result.commit -and $r.Result.message -eq 'Commit all changes' -and $r.Result.__exit -eq 0) 'Manual commit stages all changes and reports branch and commit hash'
    Assert-True ((Get-GitText -Repo $commitRepo.Work -Arguments @('rev-parse', 'HEAD')) -ne $commitHeadBefore -and (Get-GitText -Repo $commitRepo.Work -Arguments @('status', '--porcelain')) -eq '') 'Manual commit creates a new clean HEAD'
    Assert-True ([IO.File]::ReadAllText((Join-Path $commitRepo.Work 'readme.txt')) -eq "updated`n" -and (Get-GitText -Repo $commitRepo.Work -Arguments @('ls-files', '--', 'notes/new.txt')) -eq 'notes/new.txt') 'Manual commit includes modified tracked and untracked files'
    Assert-True ((Get-GitText -Repo $commitRepo.Work -Arguments @('log', '-1', '--format=%s')) -eq 'Commit all changes') 'Manual commit records the commit message'
    Assert-True ((Get-GitText -Repo $commitRepo.Bare -Arguments @('rev-parse', 'refs/heads/main')) -eq $commitRemoteBefore) 'Manual commit never pushes to the remote'
    Assert-True ([regex]::IsMatch($r.Log, '> git\.exe .*"add" "-A"') -and [regex]::IsMatch($r.Log, '> git\.exe .*"commit" "-m" "Commit all changes"') -and $r.Log.Contains('Committed ')) 'Commit log records staging, commit command and result'
    Assert-True ((Read-MockLog).Trim() -eq '') 'Local commit does not invoke GitHub CLI'

    $commitHeadAfter = Get-GitText -Repo $commitRepo.Work -Arguments @('rev-parse', 'HEAD')
    $r = Invoke-Commit -RepoPath $commitRepo.Work -Message 'Nothing changed'
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'nothing_to_commit' -and $r.Result.skipped -eq $true -and $r.Result.stage -eq 'verify' -and $r.Result.__exit -eq 0) 'Clean repository reports nothing to commit as skipped'
    Assert-True ((Get-GitText -Repo $commitRepo.Work -Arguments @('rev-parse', 'HEAD')) -eq $commitHeadAfter -and -not [regex]::IsMatch($r.Log, '> git\.exe .*"commit" "-m"') -and -not [regex]::IsMatch($r.Log, '> git\.exe .*"add" "-A"')) 'Nothing-to-commit skip stages and commits nothing'

    $emptyMsg = Invoke-Commit -RepoPath $commitRepo.Work -Message '   '
    Assert-True (-not $emptyMsg.Result.ok -and $emptyMsg.Result.code -eq 'invalid_message' -and $emptyMsg.Result.stage -eq 'commit' -and -not [regex]::IsMatch($emptyMsg.Log, '> git\.exe .*"commit"')) 'Empty commit message is rejected before staging or committing'

    $notRepoCommit = Invoke-Commit -RepoPath $nonRepo -Message 'Nope'
    Assert-True (-not $notRepoCommit.Result.ok -and $notRepoCommit.Result.code -eq 'not_repo' -and $notRepoCommit.Result.stage -eq 'verify') 'Manual commit rejects non-repository folders'

    $detachedCommitRepo = New-TestRepo -Label 'commit-detached'
    Invoke-GitOk -Repo $detachedCommitRepo.Work -Arguments @('checkout', '-q', '--detach', 'HEAD')
    $detachedCommitHead = Get-GitText -Repo $detachedCommitRepo.Work -Arguments @('rev-parse', 'HEAD')
    Write-RepoFile -Repo $detachedCommitRepo.Work -RelativePath 'readme.txt' -Content "changed`n"
    $r = Invoke-Commit -RepoPath $detachedCommitRepo.Work -Message 'Detached attempt'
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'detached' -and $r.Result.stage -eq 'verify' -and (Get-GitText -Repo $detachedCommitRepo.Work -Arguments @('rev-parse', 'HEAD')) -eq $detachedCommitHead -and (Get-GitText -Repo $detachedCommitRepo.Work -Arguments @('status', '--porcelain')) -ne '') 'Detached HEAD blocks manual commit without touching changes'

    $mergeCommitRepo = New-TestRepo -Label 'commit-merge'
    $mergeGitDir = Join-Path $mergeCommitRepo.Work '.git'
    [IO.File]::WriteAllText((Join-Path $mergeGitDir 'MERGE_HEAD'), ($commitHeadBefore + "`n"), $utf8)
    Write-RepoFile -Repo $mergeCommitRepo.Work -RelativePath 'readme.txt' -Content "merge edit`n"
    $mergeHead = Get-GitText -Repo $mergeCommitRepo.Work -Arguments @('rev-parse', 'HEAD')
    $r = Invoke-Commit -RepoPath $mergeCommitRepo.Work -Message 'Merge attempt'
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'operation_in_progress' -and $r.Result.stage -eq 'verify' -and $r.Result.error -match 'merge is in progress') 'In-progress merge blocks manual commit'
    Assert-True ((Get-GitText -Repo $mergeCommitRepo.Work -Arguments @('rev-parse', 'HEAD')) -eq $mergeHead -and (Get-GitText -Repo $mergeCommitRepo.Work -Arguments @('diff', '--cached', '--name-only')) -eq '' -and -not [regex]::IsMatch($r.Log, '> git\.exe .*"add" "-A"')) 'Blocked merge commit stages and commits nothing'
    Remove-Item -LiteralPath (Join-Path $mergeGitDir 'MERGE_HEAD') -Force

    # ------------------------------------------------------------------
    # Commit & Push action: commit locally then push in one step.
    # ------------------------------------------------------------------
    Write-Host '--- Commit & Push tests ---'
    $cpRepo = New-TestRepo -Label 'commit-push'
    $cpRemoteHeadBefore = Get-GitText -Repo $cpRepo.Bare -Arguments @('rev-parse', 'refs/heads/main')
    Write-RepoFile -Repo $cpRepo.Work -RelativePath 'readme.txt' -Content "commit-push edit`n"
    Write-RepoFile -Repo $cpRepo.Work -RelativePath 'notes\new.txt' -Content "new`n"
    $r = Invoke-CommitPush -RepoPath $cpRepo.Work -Message 'Commit and push'
    Assert-True ($r.Result.ok -eq $true -and $r.Result.code -eq 'committed_pushed' -and $r.Result.committed -eq $true -and $r.Result.pushed -eq $true -and $r.Result.commit -and $r.Result.branch -eq 'main' -and $r.Result.__exit -eq 0) 'Commit & Push commits and pushes the current branch in one action'
    Assert-True ((Get-GitText -Repo $cpRepo.Work -Arguments @('log', '-1', '--format=%s')) -eq 'Commit and push' -and (Get-GitText -Repo $cpRepo.Bare -Arguments @('rev-parse', 'refs/heads/main')) -ne $cpRemoteHeadBefore -and (Get-GitText -Repo $cpRepo.Work -Arguments @('status', '--porcelain')) -eq '') 'Commit & Push maps to the committed HEAD, remote branch and clean tree'
    Assert-True ([regex]::IsMatch($r.Log, '> git\.exe .*"add" "-A"') -and [regex]::IsMatch($r.Log, '> git\.exe .*"commit" "-m" "Commit and push"') -and [regex]::IsMatch($r.Log, '> git\.exe .*"push" "--no-follow-tags"')) 'Commit & Push logs staging, commit and push commands'

    $cpHeadBefore = Get-GitText -Repo $cpRepo.Work -Arguments @('rev-parse', 'HEAD')
    $r = Invoke-CommitPush -RepoPath $cpRepo.Work -Message 'Nothing changed'
    Assert-True ($r.Result.ok -eq $true -and $r.Result.code -eq 'pushed' -and $r.Result.committed -eq $false -and $r.Result.pushed -eq $false -and (Get-GitText -Repo $cpRepo.Work -Arguments @('rev-parse', 'HEAD')) -eq $cpHeadBefore) 'Commit & Push with nothing to commit still checks the push and leaves HEAD unchanged'

    $cpEmpty = Invoke-CommitPush -RepoPath $cpRepo.Work -Message '   '
    Assert-True (-not $cpEmpty.Result.ok -and $cpEmpty.Result.code -eq 'invalid_message' -and $cpEmpty.Result.stage -eq 'commit') 'Commit & Push rejects an empty commit message before committing or pushing'

    $cpNoUpstream = New-TestRepo -Label 'commit-push-upstream'
    Invoke-GitOk -Repo $cpNoUpstream.Work -Arguments @('checkout', '-q', '-b', 'feature')
    Write-RepoFile -Repo $cpNoUpstream.Work -RelativePath 'feature.txt' -Content "feature`n"
    $r = Invoke-CommitPush -RepoPath $cpNoUpstream.Work -Message 'Feature work'
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'missing_upstream' -and $r.Result.skipped -eq $true -and $r.Result.committed -eq $true -and $r.Result.commit) 'Commit & Push without upstream keeps the local commit and reports missing_upstream'
    Assert-True ((Get-GitText -Repo $cpNoUpstream.Work -Arguments @('log', '-1', '--format=%s')) -eq 'Feature work' -and (Get-GitText -Repo $cpNoUpstream.Bare -Arguments @('for-each-ref', '--format=%(refname)', 'refs/heads/feature')) -eq '') 'Missing upstream leaves the commit local and creates no remote branch'

    $cpNoUpstreamHead = Get-GitText -Repo $cpNoUpstream.Work -Arguments @('log', '-1', '--format=%H')
    $cpRetryLog = Join-Path $testRoot 'logs\commit-push-retry.log'
    $cpRetry = Invoke-Worker -Payload ([ordered]@{
        command = 'sync'; mode = 'commit_push'; path = $cpNoUpstream.Work; message = 'Feature work'
        setUpstream = $true; alreadyCommitted = $true; commit = $cpNoUpstreamHead; logPath = $cpRetryLog
    })
    Assert-True ($cpRetry.ok -eq $true -and $cpRetry.code -eq 'committed_pushed' -and $cpRetry.committed -eq $true -and $cpRetry.pushed -eq $true -and $cpRetry.newUpstream -eq $true -and $cpRetry.branch -eq 'feature' -and $cpRetry.commit -eq $cpNoUpstreamHead) 'Approved Commit & Push retry reuses the prior local commit instead of committing again'
    $cpRetryText = Read-Log -Path $cpRetryLog
    Assert-True ($cpRetryText.Contains('Commit already completed') -and -not [regex]::IsMatch($cpRetryText, '> git\.exe .*"(add|commit)"') -and [regex]::IsMatch($cpRetryText, '> git\.exe .*"push" ".*-u"')) 'Commit & Push retry skips staging and commit and only pushes -u'
    Assert-True ((Get-GitText -Repo $cpNoUpstream.Work -Arguments @('rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{u}')) -eq 'origin/feature') 'Commit & Push with setUpstream creates origin tracking branch'

    $cpBatchA = New-TestRepo -Label 'commit-push-batch-a'
    $cpBatchB = New-TestRepo -Label 'commit-push-batch-b'
    Write-RepoFile -Repo $cpBatchA.Work -RelativePath 'a.txt' -Content "a`n"
    Write-RepoFile -Repo $cpBatchB.Work -RelativePath 'b.txt' -Content "b`n"
    $cpBatchRemoteA = Get-GitText -Repo $cpBatchA.Bare -Arguments @('rev-parse', 'refs/heads/main')
    $cpBatchRemoteB = Get-GitText -Repo $cpBatchB.Bare -Arguments @('rev-parse', 'refs/heads/main')
    $script:logCounter++
    $cpBatchLog = Join-Path $testRoot ("logs\commit-push-batch-{0}.log" -f $script:logCounter)
    $cpBatch = Invoke-Worker -Payload ([ordered]@{
        command = 'sync_batch'
        items = @(
            [ordered]@{ path = $cpBatchA.Work; mode = 'commit_push'; message = 'Batch commit push' },
            [ordered]@{ path = $cpBatchB.Work; mode = 'commit_push'; message = 'Batch commit push' }
        )
        logPath = $cpBatchLog
        progressPath = (Join-Path $testRoot 'commit-push-progress.jsonl')
    })
    $cpBatchResults = @($cpBatch.results)
    Assert-True ($cpBatch.ok -eq $true -and $cpBatch.code -eq 'batch_complete' -and $cpBatchResults.Count -eq 2 -and $cpBatchResults[0].result.code -eq 'committed_pushed' -and $cpBatchResults[1].result.code -eq 'committed_pushed') 'Batch Commit & Push commits and pushes each selected repository with its message'
    Assert-True ((Get-GitText -Repo $cpBatchA.Bare -Arguments @('rev-parse', 'refs/heads/main')) -ne $cpBatchRemoteA -and (Get-GitText -Repo $cpBatchB.Bare -Arguments @('rev-parse', 'refs/heads/main')) -ne $cpBatchRemoteB -and (Get-GitText -Repo $cpBatchA.Work -Arguments @('log', '-1', '--format=%s')) -eq 'Batch commit push' -and (Get-GitText -Repo $cpBatchB.Work -Arguments @('log', '-1', '--format=%s')) -eq 'Batch commit push') 'Batch Commit & Push propagates the commit message and updates both remotes'

    $cpReject = New-TestRepo -Label 'commit-push-reject'
    $cpAdmin = New-Clone -Repo $cpReject -Suffix 'admin'
    Commit-RepoFile -Repo $cpAdmin -RelativePath 'remote.txt' -Content "remote`n" -Message 'remote advance'
    Invoke-GitOk -Repo $cpAdmin -Arguments @('push', '-q', 'origin', 'main')
    $cpRemoteRejectHead = Get-GitText -Repo $cpReject.Bare -Arguments @('rev-parse', 'refs/heads/main')
    Write-RepoFile -Repo $cpReject.Work -RelativePath 'local.txt' -Content "local`n"
    $r = Invoke-CommitPush -RepoPath $cpReject.Work -Message 'Local commit that cannot push'
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'push_failed' -and $r.Result.stage -eq 'push' -and $r.Result.committed -eq $true -and $r.Result.commit) 'Commit & Push reports push failure after a successful local commit'
    Assert-True ((Get-GitText -Repo $cpReject.Work -Arguments @('log', '-1', '--format=%s')) -eq 'Local commit that cannot push' -and (Get-GitText -Repo $cpReject.Bare -Arguments @('rev-parse', 'refs/heads/main')) -eq $cpRemoteRejectHead) 'Rejected push keeps the local commit and leaves remote untouched'

    # ------------------------------------------------------------------
    # Preflight failures and single-sync skip behavior.
    # ------------------------------------------------------------------
    Write-Host '--- Preflight and interactive skip tests ---'
    $noUpstreamRepo = New-TestRepo -Label 'no-upstream'
    Invoke-GitOk -Repo $noUpstreamRepo.Work -Arguments @('checkout', '-q', '-b', 'feature')
    $r = Invoke-Sync -RepoPath $noUpstreamRepo.Work
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'missing_upstream' -and $r.Result.skipped -eq $true -and $r.Result.stage -eq 'verify' -and $r.Result.branch -eq 'feature' -and $r.Result.repo -eq 'work' -and $r.Result.error -match 'no upstream') 'Missing upstream is skipped before fetching when the user has not approved push -u'
    Assert-True (-not $r.Log.Contains('Fetching') -and -not [regex]::IsMatch($r.Log, '> git\.exe.*"fetch"')) 'Missing-upstream skip stops before any fetch'
    Assert-True ((Get-GitText -Repo $noUpstreamRepo.Work -Arguments @('for-each-ref', '--format=%(refname)', 'refs/remotes/origin/feature')) -eq '') 'Missing-upstream skip does not create a remote-tracking branch'

    $noOriginRepo = New-LocalRepo -Label 'no-origin'
    $r = Invoke-Sync -RepoPath $noOriginRepo -SetUpstream
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'missing_origin' -and $r.Result.stage -eq 'verify' -and $r.Result.error -match 'origin') 'New-upstream sync without an origin remote fails clearly'
    Assert-True (-not $r.Log.Contains('Fetching')) 'Missing-origin failure stops before fetching'

    $dirtyRepo = New-TestRepo -Label 'dirty'
    Write-RepoFile -Repo $dirtyRepo.Work -RelativePath 'readme.txt' -Content "dirty local edit`n"
    Write-RepoFile -Repo $dirtyRepo.Work -RelativePath 'untracked.txt' -Content "untracked`n"
    $dirtyLocalHead = Get-GitText -Repo $dirtyRepo.Work -Arguments @('rev-parse', 'HEAD')
    $dirtyRemoteHead = Get-GitText -Repo $dirtyRepo.Bare -Arguments @('rev-parse', 'refs/heads/main')
    $r = Invoke-Sync -RepoPath $dirtyRepo.Work
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'dirty' -and $r.Result.stage -eq 'verify' -and $r.Result.error -match '2 uncommitted or untracked') 'Dirty working tree (including untracked files) blocks sync'
    Assert-True (-not $r.Log.Contains('Fetching') -and -not [regex]::IsMatch($r.Log, '> git\.exe.*"fetch"')) 'Dirty tree blocks before any fetch'
    Assert-True ((Get-GitText -Repo $dirtyRepo.Work -Arguments @('rev-parse', 'HEAD')) -eq $dirtyLocalHead -and (Get-GitText -Repo $dirtyRepo.Bare -Arguments @('rev-parse', 'refs/heads/main')) -eq $dirtyRemoteHead) 'Dirty block does not commit, reset or push anything'
    Assert-True ((Get-GitText -Repo $dirtyRepo.Work -Arguments @('stash', 'list')) -eq '' -and [IO.File]::ReadAllText((Join-Path $dirtyRepo.Work 'untracked.txt')) -eq "untracked`n") 'Dirty block does not auto-stash or remove local changes'

    $detachedRepo = New-TestRepo -Label 'detached-sync'
    Invoke-GitOk -Repo $detachedRepo.Work -Arguments @('checkout', '-q', '--detach', 'HEAD')
    $detachedHead = Get-GitText -Repo $detachedRepo.Work -Arguments @('rev-parse', 'HEAD')
    $r = Invoke-Sync -RepoPath $detachedRepo.Work
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'detached' -and $r.Result.stage -eq 'verify') 'Detached HEAD blocks sync'
    Assert-True ((Get-GitText -Repo $detachedRepo.Work -Arguments @('rev-parse', 'HEAD')) -eq $detachedHead -and -not $r.Log.Contains('Fetching')) 'Detached HEAD block does not modify the repository or fetch'

    $preflightRepo = New-TestRepo -Label 'preflight'
    Invoke-GitOk -Repo $preflightRepo.Work -Arguments @('remote', 'set-url', '--push', 'origin', 'https://github.com/example/preflight.git')
    $env:UA_GS_TEST_MODE = 'gh-auth-fail'
    try {
        Clear-MockLog
        $r = Invoke-Sync -RepoPath $preflightRepo.Work
    } finally {
        $env:UA_GS_TEST_MODE = ''
    }
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'gh_auth' -and $r.Result.stage -eq 'gh_auth' -and $r.Result.error -match 'gh auth login') 'Failed gh auth status on GitHub HTTPS remote stops sync and reports gh_auth'
    Assert-True ((Read-MockLog).Contains('auth status') -and -not (Read-MockLog).Contains('setup-git') -and -not $r.Log.Contains('Fetching')) 'gh auth failure stops before credential setup or fetch'

    $currentPath = $env:PATH
    try {
        $env:PATH = "$emptyBin;$env:SystemRoot\System32"
        $r = Invoke-Sync -RepoPath $preflightRepo.Work
    } finally {
        $env:PATH = $currentPath
    }
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'git_missing' -and $r.Result.error -match 'Git is not installed') 'Missing git.exe is reported as git_missing'

    $gitDir = Split-Path -Parent $script:gitExe
    try {
        $env:PATH = "$gitDir;$env:SystemRoot\System32;$env:SystemRoot"
        $r = Invoke-Sync -RepoPath $preflightRepo.Work
    } finally {
        $env:PATH = $currentPath
    }
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'gh_missing' -and $r.Result.error -match 'GitHub CLI is not installed') 'Missing gh.exe on GitHub HTTPS remote is reported as gh_missing'

    # Non-GitHub/local repo syncs cleanly without gh.exe or unrelated remote interference.
    $noGhRepo = New-TestRepo -Label 'no-gh-needed'
    Invoke-GitOk -Repo $noGhRepo.Work -Arguments @('remote', 'add', 'unrelated', 'https://github.com/example/unrelated.git')
    try {
        $env:PATH = "$gitDir;$env:SystemRoot\System32;$env:SystemRoot"
        $r = Invoke-Sync -RepoPath $noGhRepo.Work
    } finally {
        $env:PATH = $currentPath
    }
    Assert-True ($r.Result.ok -eq $true -and $r.Result.code -eq 'synced' -and $r.Result.pulled -eq $false -and $r.Result.submodules -eq $false -and $r.Result.pushed -eq $false) 'Non-GitHub repo with unrelated GitHub HTTPS remote syncs without gh.exe'
    Assert-True (-not [regex]::IsMatch($r.Log, '> git\.exe .*"submodule"')) 'Up-to-date repo without .gitmodules skips submodule update'

    # ------------------------------------------------------------------
    # GitHub HTTPS credential helper consent flow.
    # ------------------------------------------------------------------
    Write-Host '--- GitHub credential helper tests ---'
    Reset-GlobalGitConfig
    $helperRepo = New-TestRepo -Label 'helper'
    Invoke-GitOk -Repo $helperRepo.Work -Arguments @('remote', 'set-url', '--push', 'origin', 'https://github.com/example/repo.git')
    Assert-True ((Get-GitText -Repo $helperRepo.Work -Arguments @('remote', 'get-url', '--push', 'origin')) -eq 'https://github.com/example/repo.git') 'Test repository has a GitHub HTTPS push URL'

    Clear-MockLog
    $r = Invoke-Sync -RepoPath $helperRepo.Work
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'gh_helper_missing' -and $r.Result.stage -eq 'credentials' -and $r.Result.error -match 'gh auth setup-git') 'GitHub HTTPS remote without gh credential helper requires consent'
    $ghLog = Read-MockLog
    Assert-True ($ghLog.Contains('auth status') -and -not $ghLog.Contains('setup-git')) 'Missing credential helper does not run gh auth setup-git without consent'
    Assert-True (-not $r.Log.Contains('Fetching') -and -not [regex]::IsMatch($r.Log, '> git\.exe.*"fetch"')) 'Missing credential helper stops before fetch'
    Assert-True (-not ([IO.File]::ReadAllText($script:globalConfig)).Contains('git-credential')) 'Declined credential setup leaves git configuration unchanged'

    Clear-MockLog
    $r = Invoke-Sync -RepoPath $helperRepo.Work -AllowCredentialSetup
    Assert-True ($r.Result.ok -eq $true -and $r.Result.code -eq 'synced' -and $r.Result.pulled -eq $false -and $r.Result.submodules -eq $false -and $r.Result.pushed -eq $false) 'Approved gh auth setup-git configures credentials and up-to-date sync reports pulled=false'
    $ghLog = Read-MockLog
    Assert-True ($ghLog.Contains('auth status') -and $ghLog.Contains('auth setup-git')) 'Approved setup calls gh auth setup-git'
    Assert-True ((Get-GitText -Repo $helperRepo.Work -Arguments @('config', '--get-urlmatch', 'credential.helper', 'https://github.com')) -match 'gh.*auth\s+git-credential') 'GH CLI is now the credential helper for github.com'
    Assert-True ($r.Log.Contains('Running gh auth setup-git with user consent') -and $r.Log.Contains('GitHub CLI credential helper configured for https://github.com')) 'Credential setup is recorded in the sync log'

    Reset-GlobalGitConfig
    $env:UA_GS_TEST_MODE = 'gh-setup-fail'
    try {
        Clear-MockLog
        $r = Invoke-Sync -RepoPath $helperRepo.Work -AllowCredentialSetup
    } finally {
        $env:UA_GS_TEST_MODE = ''
    }
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'gh_setup_failed' -and $r.Result.stage -eq 'credentials' -and $r.Result.error -match 'setup-git denied') 'Failed gh auth setup-git is reported as gh_setup_failed'
    Assert-True ((Read-MockLog).Contains('auth setup-git') -and -not $r.Log.Contains('Fetching')) 'Failed credential setup stops before fetch'

    # ------------------------------------------------------------------
    # Fast-forward pull, tag fetch/prune, and recursive submodule update.
    # ------------------------------------------------------------------
    Write-Host '--- Fast-forward pull, tags, prune and submodule tests ---'
    Reset-GlobalGitConfig
    $subRepo = New-TestRepo -Label 'subremote'
    $pullRepo = New-TestRepo -Label 'ffpull'
    Invoke-GitOk -Repo $pullRepo.Seed -Arguments @('-c', 'protocol.file.allow=always', 'submodule', 'add', '-q', $subRepo.Bare, 'deps/sub')
    Invoke-GitOk -Repo $pullRepo.Seed -Arguments @('commit', '-q', '-m', 'add submodule')
    Invoke-GitOk -Repo $pullRepo.Seed -Arguments @('push', '-q', 'origin', 'main')
    Remove-Item -LiteralPath $pullRepo.Work -Recurse -Force
    Invoke-GitOk -Repo $testRoot -Arguments @('-c', 'protocol.file.allow=always', 'clone', '-q', '--recurse-submodules', $pullRepo.Bare, $pullRepo.Work)
    Invoke-GitOk -Repo $pullRepo.Work -Arguments @('config', 'user.email', 'test@example.com')
    Invoke-GitOk -Repo $pullRepo.Work -Arguments @('config', 'user.name', 'Test User')
    Assert-True (Test-Path -LiteralPath (Join-Path $pullRepo.Work 'deps\sub\readme.txt')) 'Test clone initializes nested submodule'

    $admin = New-Clone -Repo $pullRepo -Suffix 'admin'
    Invoke-GitOk -Repo $admin -Arguments @('checkout', '-q', '-b', 'stale')
    Invoke-GitOk -Repo $admin -Arguments @('push', '-q', '-u', 'origin', 'stale')
    Invoke-GitOk -Repo $pullRepo.Work -Arguments @('fetch', '-q', 'origin')
    $staleBefore = Invoke-Git -Repo $pullRepo.Work -Arguments @('rev-parse', '--verify', '--quiet', 'refs/remotes/origin/stale') -AllowFailure
    Assert-True ($staleBefore.Code -eq 0) 'Remote-tracking branch exists before remote branch deletion'
    Invoke-GitOk -Repo $admin -Arguments @('push', '-q', 'origin', '--delete', 'stale')
    Invoke-GitOk -Repo $admin -Arguments @('checkout', '-q', 'main')
    Invoke-GitOk -Repo $admin -Arguments @('tag', 'fetch-me')
    Invoke-GitOk -Repo $admin -Arguments @('push', '-q', 'origin', 'fetch-me')
    Assert-True ((Get-GitText -Repo $pullRepo.Work -Arguments @('tag', '--list', 'fetch-me')) -eq '') 'Fetched tag does not exist locally before sync'
    Invoke-GitOk -Repo $pullRepo.Work -Arguments @('tag', 'local-only')

    Commit-RepoFile -Repo $subRepo.Seed -RelativePath 'sub.txt' -Content "updated`n" -Message 'submodule update'
    Invoke-GitOk -Repo $subRepo.Seed -Arguments @('push', '-q', 'origin', 'main')
    $newSubSha = Get-GitText -Repo $subRepo.Seed -Arguments @('rev-parse', 'HEAD')
    $seedSub = Join-Path $pullRepo.Seed 'deps\sub'
    Invoke-GitOk -Repo $seedSub -Arguments @('fetch', '-q', 'origin')
    Invoke-GitOk -Repo $seedSub -Arguments @('checkout', '-q', $newSubSha)
    Invoke-GitOk -Repo $pullRepo.Seed -Arguments @('add', 'deps/sub')
    Invoke-GitOk -Repo $pullRepo.Seed -Arguments @('commit', '-q', '-m', 'bump submodule')
    Commit-RepoFile -Repo $pullRepo.Seed -RelativePath 'remote-change.txt' -Content "from remote`n" -Message 'remote change'
    Invoke-GitOk -Repo $pullRepo.Seed -Arguments @('push', '-q', 'origin', 'main')
    $expectedHead = Get-GitText -Repo $pullRepo.Seed -Arguments @('rev-parse', 'HEAD')

    $r = Invoke-Sync -RepoPath $pullRepo.Work
    Assert-True ($r.Result.ok -eq $true -and $r.Result.code -eq 'synced' -and $r.Result.stage -eq 'complete' -and $r.Result.pulled -eq $true -and $r.Result.submodules -eq $true -and $r.Result.pushed -eq $false -and $r.Result.newUpstream -eq $false -and $r.Result.upstream -eq 'origin/main') 'Sync fast-forwards, updates submodules and skips push when not ahead'
    Assert-True ((Get-GitText -Repo $pullRepo.Work -Arguments @('rev-parse', 'HEAD')) -eq $expectedHead -and (Test-Path -LiteralPath (Join-Path $pullRepo.Work 'remote-change.txt'))) 'Fast-forward pull updates working tree to remote head'
    Assert-True ((Get-GitText -Repo $pullRepo.Work -Arguments @('tag', '--list', 'fetch-me')) -eq 'fetch-me') 'Fetch includes remote tags'
    Assert-True (-not (Get-GitText -Repo $pullRepo.Bare -Arguments @('tag', '--list')).Contains('local-only')) 'Sync never pushes local-only tags'
    $staleAfter = Invoke-Git -Repo $pullRepo.Work -Arguments @('rev-parse', '--verify', '--quiet', 'refs/remotes/origin/stale') -AllowFailure
    Assert-True ($staleAfter.Code -ne 0) 'Fetch prunes deleted remote-tracking branches'
    Assert-True ((Get-GitText -Repo (Join-Path $pullRepo.Work 'deps\sub') -Arguments @('rev-parse', 'HEAD')) -eq $newSubSha -and (Test-Path -LiteralPath (Join-Path $pullRepo.Work 'deps\sub\sub.txt'))) 'Recursive submodule update checks out the new submodule commit'
    $log = $r.Log
    Assert-True ([regex]::IsMatch($log, '> git\.exe .*"fetch" "--prune" "--tags" "origin"')) 'Log records targeted fetch --prune --tags origin'
    Assert-True ([regex]::IsMatch($log, '> git\.exe .*"pull" "--no-rebase" "--ff-only" "--no-autostash"')) 'Log records non-rebasing fast-forward pull with autostash disabled'
    Assert-True ([regex]::IsMatch($log, '> git\.exe .*"submodule" "update" "--init" "--recursive"')) 'Log records recursive submodule update after pull'
    Assert-True (-not [regex]::IsMatch($log, '> git\.exe .*"push"')) 'No push command runs when the branch is not ahead'

    # ------------------------------------------------------------------
    # Ahead push: explicit refspec, no tags, no force.
    # ------------------------------------------------------------------
    Write-Host '--- Ahead push tests ---'
    Reset-GlobalGitConfig
    $aheadRepo = New-TestRepo -Label 'ahead-push'
    Invoke-GitOk -Repo $aheadRepo.Work -Arguments @('config', 'push.followTags', 'true')
    Commit-RepoFile -Repo $aheadRepo.Work -RelativePath 'local.txt' -Content "local`n" -Message 'local commit'
    Invoke-GitOk -Repo $aheadRepo.Work -Arguments @('tag', 'local-only')
    $aheadHead = Get-GitText -Repo $aheadRepo.Work -Arguments @('rev-parse', 'HEAD')
    $r = Invoke-Sync -RepoPath $aheadRepo.Work
    Assert-True ($r.Result.ok -eq $true -and $r.Result.pushed -eq $true -and $r.Result.newUpstream -eq $false -and $r.Result.upstream -eq 'origin/main') 'Sync pushes local commits to the existing upstream'
    Assert-True ((Get-GitText -Repo $aheadRepo.Bare -Arguments @('rev-parse', 'refs/heads/main')) -eq $aheadHead) 'Push advances the remote branch'
    Assert-True (-not (Get-GitText -Repo $aheadRepo.Bare -Arguments @('tag', '--list')).Contains('local-only')) 'Push does not follow local tags even when push.followTags is enabled'
    Assert-True ([regex]::IsMatch($r.Log, '> git\.exe .*"push" "--no-follow-tags" .*"HEAD:refs/heads/main"')) 'Push uses an explicit branch refspec and disables tag following'
    Assert-True ($r.Log -notmatch '--force' -and $r.Log -notmatch '"-f"') 'Push never uses force flags'

    # ------------------------------------------------------------------
    # New upstream flows.
    # ------------------------------------------------------------------
    Write-Host '--- New upstream tests ---'
    Reset-GlobalGitConfig
    $newUpRepo = New-TestRepo -Label 'new-upstream'
    Invoke-GitOk -Repo $newUpRepo.Work -Arguments @('checkout', '-q', '-b', 'feature')
    Commit-RepoFile -Repo $newUpRepo.Work -RelativePath 'feature.txt' -Content "feature`n" -Message 'feature commit'
    Invoke-GitOk -Repo $newUpRepo.Work -Arguments @('tag', 'local-feature-tag')
    $featureHead = Get-GitText -Repo $newUpRepo.Work -Arguments @('rev-parse', 'HEAD')
    $r = Invoke-Sync -RepoPath $newUpRepo.Work -SetUpstream
    Assert-True ($r.Result.ok -eq $true -and $r.Result.newUpstream -eq $true -and $r.Result.pushed -eq $true -and $r.Result.pulled -eq $false -and $r.Result.upstream -eq 'origin/feature') 'Approved new-branch sync pushes with -u and reports origin/feature'
    Assert-True ((Get-GitText -Repo $newUpRepo.Bare -Arguments @('rev-parse', 'refs/heads/feature')) -eq $featureHead) 'New branch exists on origin after push -u'
    Assert-True ((Get-GitText -Repo $newUpRepo.Work -Arguments @('rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{u}')) -eq 'origin/feature') 'New branch tracks origin/feature after push -u'
    Assert-True ((Get-GitText -Repo $newUpRepo.Work -Arguments @('config', '--get', 'branch.feature.remote')) -eq 'origin' -and (Get-GitText -Repo $newUpRepo.Work -Arguments @('config', '--get', 'branch.feature.merge')) -eq 'refs/heads/feature') 'Branch upstream configuration is set by git push -u'
    Assert-True (-not (Get-GitText -Repo $newUpRepo.Bare -Arguments @('tag', '--list')).Contains('local-feature-tag')) 'New-upstream push does not push local tags'
    Assert-True ([regex]::IsMatch($r.Log, '> git\.exe .*"push" "--no-follow-tags" "-u" "origin" "feature"')) 'New-upstream push runs git push -u origin <branch> without following tags'

    $existingUpRepo = New-TestRepo -Label 'existing-remote-new-upstream'
    Invoke-GitOk -Repo $existingUpRepo.Work -Arguments @('checkout', '-q', '-b', 'feature')
    Invoke-GitOk -Repo $existingUpRepo.Seed -Arguments @('checkout', '-q', '-b', 'feature')
    Commit-RepoFile -Repo $existingUpRepo.Seed -RelativePath 'remote-feature.txt' -Content "from seed`n" -Message 'remote feature'
    Invoke-GitOk -Repo $existingUpRepo.Seed -Arguments @('push', '-q', '-u', 'origin', 'feature')
    $remoteFeatureHead = Get-GitText -Repo $existingUpRepo.Seed -Arguments @('rev-parse', 'HEAD')
    $r = Invoke-Sync -RepoPath $existingUpRepo.Work -SetUpstream
    Assert-True ($r.Result.ok -eq $true -and $r.Result.newUpstream -eq $true -and $r.Result.pushed -eq $true -and $r.Result.pulled -eq $true -and $r.Result.submodules -eq $false -and $r.Result.upstream -eq 'origin/feature') 'New-upstream sync fast-forwards from existing origin branch before setting tracking and skips submodules without .gitmodules'
    Assert-True ((Get-GitText -Repo $existingUpRepo.Work -Arguments @('rev-parse', 'HEAD')) -eq $remoteFeatureHead -and (Test-Path -LiteralPath (Join-Path $existingUpRepo.Work 'remote-feature.txt'))) 'Existing remote branch is merged only by fast-forward'
    Assert-True ((Get-GitText -Repo $existingUpRepo.Work -Arguments @('rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{u}')) -eq 'origin/feature') 'Existing remote branch becomes the tracking upstream'

    $divergedNewRepo = New-TestRepo -Label 'diverged-new-upstream'
    Invoke-GitOk -Repo $divergedNewRepo.Work -Arguments @('checkout', '-q', '-b', 'feature')
    Commit-RepoFile -Repo $divergedNewRepo.Work -RelativePath 'local-feature.txt' -Content "local feature`n" -Message 'local feature'
    $divergedLocalHead = Get-GitText -Repo $divergedNewRepo.Work -Arguments @('rev-parse', 'HEAD')
    Invoke-GitOk -Repo $divergedNewRepo.Seed -Arguments @('checkout', '-q', '-b', 'feature')
    Commit-RepoFile -Repo $divergedNewRepo.Seed -RelativePath 'remote-feature.txt' -Content "remote feature`n" -Message 'remote feature'
    Invoke-GitOk -Repo $divergedNewRepo.Seed -Arguments @('push', '-q', '-u', 'origin', 'feature')
    $divergedRemoteHead = Get-GitText -Repo $divergedNewRepo.Seed -Arguments @('rev-parse', 'HEAD')
    $r = Invoke-Sync -RepoPath $divergedNewRepo.Work -SetUpstream
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'diverged' -and $r.Result.stage -eq 'pull') 'Diverged new-upstream branch stops when origin branch cannot fast-forward'
    Assert-True ((Get-GitText -Repo $divergedNewRepo.Work -Arguments @('rev-parse', 'HEAD')) -eq $divergedLocalHead -and (Get-GitText -Repo $divergedNewRepo.Bare -Arguments @('rev-parse', 'refs/heads/feature')) -eq $divergedRemoteHead) 'Diverged new-upstream stop leaves both local and remote commits untouched'
    Assert-True ((Get-GitText -Repo $divergedNewRepo.Work -Arguments @('config', '--get', 'branch.feature.merge') -AllowFailure) -eq '' -and -not (Test-Path -LiteralPath (Join-Path $divergedNewRepo.Work '.git\MERGE_HEAD'))) 'Diverged new-upstream stop sets no upstream and starts no merge'
    Assert-True (-not [regex]::IsMatch($r.Log, '> git\.exe .*"push"')) 'Diverged new-upstream stop runs no push'

    # ------------------------------------------------------------------
    # Existing diverged branch and config overrides.
    # ------------------------------------------------------------------
    Write-Host '--- Diverged existing-upstream tests ---'
    Reset-GlobalGitConfig
    $divRepo = New-TestRepo -Label 'diverged'
    Invoke-GitOk -Repo $divRepo.Work -Arguments @('config', 'pull.rebase', 'true')
    Invoke-GitOk -Repo $divRepo.Work -Arguments @('config', 'rebase.autoStash', 'true')
    Invoke-GitOk -Repo $divRepo.Work -Arguments @('config', 'merge.autoStash', 'true')
    Commit-RepoFile -Repo $divRepo.Seed -RelativePath 'remote.txt' -Content "remote`n" -Message 'remote commit'
    Invoke-GitOk -Repo $divRepo.Seed -Arguments @('push', '-q', 'origin', 'main')
    $divRemoteHead = Get-GitText -Repo $divRepo.Seed -Arguments @('rev-parse', 'HEAD')
    Commit-RepoFile -Repo $divRepo.Work -RelativePath 'local.txt' -Content "local`n" -Message 'local commit'
    $divLocalHead = Get-GitText -Repo $divRepo.Work -Arguments @('rev-parse', 'HEAD')
    $r = Invoke-Sync -RepoPath $divRepo.Work
    Assert-True (-not $r.Result.ok -and $r.Result.code -eq 'diverged' -and $r.Result.stage -eq 'pull' -and $r.Result.error -match 'Fast-forward pull failed' -and $r.Result.error -match 'No merge, rebase, reset, stash or force-push was attempted') 'Diverged existing upstream stops with an explicit non-destructive error'
    Assert-True ((Get-GitText -Repo $divRepo.Work -Arguments @('rev-parse', 'HEAD')) -eq $divLocalHead -and (Get-GitText -Repo $divRepo.Bare -Arguments @('rev-parse', 'refs/heads/main')) -eq $divRemoteHead) 'Diverged stop leaves local and remote heads unchanged'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $divRepo.Work '.git\MERGE_HEAD')) -and (Get-GitText -Repo $divRepo.Work -Arguments @('stash', 'list')) -eq '' -and (Get-GitText -Repo $divRepo.Work -Arguments @('status', '--porcelain')) -eq '') 'Diverged stop starts no merge, creates no stash and keeps the tree clean'
    Assert-True ($r.Log -notmatch '> git\.exe .*"push"') 'Diverged stop runs no push'
    Assert-True ($r.Log -match 'pull\.rebase=false' -and $r.Log -match 'rebase\.autoStash=false' -and $r.Log -match 'merge\.autoStash=false' -and $r.Log -match '"pull" "--no-rebase" "--ff-only" "--no-autostash"') 'Pull overrides rebase, autostash and fast-forward-only settings'
    Assert-True ($r.Result.repo -eq 'work' -and $r.Result.branch -eq 'main' -and $r.Result.repoRoot -and $r.Result.path -eq $divRepo.Work) 'Sync failure response includes repository, branch and path context'

    # ------------------------------------------------------------------
    # Single-process batch sync (sync_batch), progress stream, gh cache.
    # ------------------------------------------------------------------
    Write-Host '--- Batch worker tests ---'
    Reset-GlobalGitConfig
    $batchGood1 = New-TestRepo -Label 'batch-good1'
    $batchGood2 = New-TestRepo -Label 'batch-good2'
    $batchSkip = New-TestRepo -Label 'batch-skip'
    Invoke-GitOk -Repo $batchSkip.Work -Arguments @('checkout', '-q', '-b', 'no-up')
    $batchGh1 = New-TestRepo -Label 'batch-gh1'
    Invoke-GitOk -Repo $batchGh1.Work -Arguments @('remote', 'set-url', '--push', 'origin', 'https://github.com/example/b1.git')
    $batchGh2 = New-TestRepo -Label 'batch-gh2'
    Invoke-GitOk -Repo $batchGh2.Work -Arguments @('remote', 'set-url', '--push', 'origin', 'https://github.com/example/b2.git')

    $script:logCounter++
    $batchLog = Join-Path $testRoot ("logs\batch-{0}.log" -f $script:logCounter)
    $progressPath = Join-Path $testRoot ("logs\progress-{0}.jsonl" -f $script:logCounter)
    Clear-MockLog
    $pauseRes = Invoke-Worker -Payload ([ordered]@{
        command = 'sync_batch'
        items = @(
            [ordered]@{ path = $batchGood1.Work },
            [ordered]@{ path = $batchSkip.Work },
            [ordered]@{ path = $batchGh1.Work },
            [ordered]@{ path = $batchGh2.Work }
        )
        declinedCredentials = $false
        logPath = $batchLog
        progressPath = $progressPath
    })
    $pauseResults = @($pauseRes.results)
    $pauseRemaining = @($pauseRes.remaining)
    Assert-True ($pauseRes.ok -eq $false -and $pauseRes.code -eq 'batch_needs_credential' -and $pauseResults.Count -eq 2 -and $pauseRemaining.Count -eq 2 -and $pauseRes.promptPath -eq $batchGh1.Work) 'sync_batch processes clean/skipped repos and pauses once when credential consent is needed'
    Assert-True ($pauseResults[0].result.ok -eq $true -and $pauseResults[1].result.code -eq 'missing_upstream') 'sync_batch records success and missing-upstream skip before pausing'
    $progLines = @(if (Test-Path -LiteralPath $progressPath) { [IO.File]::ReadAllLines($progressPath) | Where-Object { $_.Trim() -ne '' } })
    Assert-True ($progLines.Count -ge 4) 'sync_batch writes incremental JSONL progress events'

    Clear-MockLog
    $resumeRes = Invoke-Worker -Payload ([ordered]@{
        command = 'sync_batch'
        items = @(
            [ordered]@{ path = $batchGh1.Work; allowCredentialSetup = $true },
            [ordered]@{ path = $batchGh2.Work }
        )
        declinedCredentials = $false
        logPath = $batchLog
        progressPath = $progressPath
    })
    $resumeResults = @($resumeRes.results)
    Assert-True ($resumeRes.ok -eq $true -and $resumeRes.code -eq 'batch_complete' -and $resumeResults.Count -eq 2 -and $resumeResults[0].result.ok -eq $true -and $resumeResults[1].result.ok -eq $true) 'sync_batch resumes after approval and syncs both GitHub HTTPS repos in one process'
    $ghAuthCalls = @((Read-MockLog -split '\r?\n') | Where-Object { $_ -match '^auth status' })
    Assert-True ($ghAuthCalls.Count -eq 1) 'sync_batch caches gh auth status across multiple GitHub HTTPS repos'

    Reset-GlobalGitConfig
    Clear-MockLog
    $declinedRes = Invoke-Worker -Payload ([ordered]@{
        command = 'sync_batch'
        items = @(
            [ordered]@{ path = $batchGh1.Work },
            [ordered]@{ path = $batchGh2.Work },
            [ordered]@{ path = $batchGood2.Work }
        )
        declinedCredentials = $true
        logPath = $batchLog
        progressPath = $progressPath
    })
    $declinedResults = @($declinedRes.results)
    Assert-True ($declinedRes.ok -eq $true -and $declinedRes.code -eq 'batch_complete' -and $declinedResults[0].result.code -eq 'credential_declined' -and $declinedResults[1].result.code -eq 'credential_declined' -and $declinedResults[2].result.ok -eq $true) 'sync_batch with declinedCredentials fails GitHub HTTPS repos cleanly and still syncs non-GitHub repos'

    # ------------------------------------------------------------------
    # Row action modes: fetch (dirty-safe), pull (no push), push (no pull).
    # ------------------------------------------------------------------
    Write-Host '--- Fetch / Pull / Push mode tests ---'
    Reset-GlobalGitConfig
    $modeRepo = New-TestRepo -Label 'modes'
    Write-RepoFile -Repo $modeRepo.Work -RelativePath 'readme.txt' -Content "dirty local edit`n"
    Commit-RepoFile -Repo $modeRepo.Seed -RelativePath 'upstream-new.txt' -Content "remote`n" -Message 'remote update'
    Invoke-GitOk -Repo $modeRepo.Seed -Arguments @('push', '-q', 'origin', 'main')
    $modeRemoteHead = Get-GitText -Repo $modeRepo.Seed -Arguments @('rev-parse', 'HEAD')
    $modeLocalHeadBefore = Get-GitText -Repo $modeRepo.Work -Arguments @('rev-parse', 'HEAD')
    $script:logCounter++
    $fetchLog = Join-Path $testRoot ("logs\fetch-{0}.log" -f $script:logCounter)
    $fetchRes = Invoke-Worker -Payload ([ordered]@{ command = 'sync'; mode = 'fetch'; path = $modeRepo.Work; logPath = $fetchLog })
    Assert-True ($fetchRes.ok -eq $true -and $fetchRes.code -eq 'fetched' -and $fetchRes.fetched -eq $true -and $fetchRes.pulled -eq $false -and $fetchRes.pushed -eq $false) 'Fetch mode succeeds even on a dirty working tree'
    Assert-True ((Get-GitText -Repo $modeRepo.Work -Arguments @('rev-parse', 'HEAD')) -eq $modeLocalHeadBefore -and (Get-GitText -Repo $modeRepo.Work -Arguments @('rev-parse', 'refs/remotes/origin/main')) -eq $modeRemoteHead) 'Fetch updates remote-tracking ref without changing HEAD or working tree'

    $modeClean = New-TestRepo -Label 'modes-pull-push'
    Commit-RepoFile -Repo $modeClean.Seed -RelativePath 'from-remote.txt' -Content "r`n" -Message 'remote commit'
    Invoke-GitOk -Repo $modeClean.Seed -Arguments @('push', '-q', 'origin', 'main')
    $pullRes = Invoke-Worker -Payload ([ordered]@{ command = 'sync'; mode = 'pull'; path = $modeClean.Work; logPath = $fetchLog })
    Assert-True ($pullRes.ok -eq $true -and $pullRes.code -eq 'pulled' -and $pullRes.pulled -eq $true -and $pullRes.pushed -eq $false -and (Test-Path -LiteralPath (Join-Path $modeClean.Work 'from-remote.txt'))) 'Pull mode fast-forwards HEAD without pushing'

    Commit-RepoFile -Repo $modeClean.Work -RelativePath 'local-push.txt' -Content "l`n" -Message 'local commit'
    $localPushHead = Get-GitText -Repo $modeClean.Work -Arguments @('rev-parse', 'HEAD')
    $pushRes = Invoke-Worker -Payload ([ordered]@{ command = 'sync'; mode = 'push'; path = $modeClean.Work; logPath = $fetchLog })
    Assert-True ($pushRes.ok -eq $true -and $pushRes.code -eq 'pushed' -and $pushRes.pushed -eq $true -and $pushRes.pulled -eq $false -and (Get-GitText -Repo $modeClean.Bare -Arguments @('rev-parse', 'refs/heads/main')) -eq $localPushHead) 'Push mode pushes ahead commit without pulling'

    $pushNoopRes = Invoke-Worker -Payload ([ordered]@{ command = 'sync'; mode = 'push'; path = $modeClean.Work; logPath = $fetchLog })
    Assert-True ($pushNoopRes.ok -eq $true -and $pushNoopRes.code -eq 'pushed' -and $pushNoopRes.pushed -eq $false) 'Push mode on up-to-date branch is a clean no-op'

    # ------------------------------------------------------------------
    # Static safety and integration wiring checks.
    # ------------------------------------------------------------------
    Write-Host '--- Wiring and safety source checks ---'
    $workerSource = [IO.File]::ReadAllText($workerPath)
    Assert-True ($workerSource -notmatch "'--force'|'--force-with-lease'|'--hard'|`"--force`"|`"--hard`"") 'Worker source contains no force or hard-reset flags'
    Assert-True ($workerSource -notmatch "'reset'|'stash'|'--amend'" -and ([regex]::Matches($workerSource, "Invoke-Step @\('commit'")).Count -eq 1 -and $workerSource.Contains("command -eq 'commit'")) 'Worker source contains no reset, stash or amend commands and only the manual commit path commits'
    Assert-True ($workerSource.Contains("Invoke-Step @('fetch', '--prune', '--tags', `$targetRemote)")) 'Worker fetch command uses targeted --prune --tags <remote>'
    Assert-True ($workerSource.Contains("'pull', '--no-rebase', '--ff-only', '--no-autostash'")) 'Worker pull command is fast-forward only and non-rebasing'
    Assert-True ($workerSource.Contains("Invoke-Step @('submodule', 'update', '--init', '--recursive')")) 'Worker updates submodules recursively after pull'
    Assert-True ($workerSource.Contains("'status', '--porcelain=v2', '--branch', '--untracked-files=normal'")) 'Worker uses single-call porcelain=v2 status with branch info'
    Assert-True ($workerSource.Contains('Get-RepositoryStatuses') -and $workerSource.Contains('sync_batch')) 'Worker implements parallel status and single-process sync_batch'
    Assert-True ($workerSource.Contains('''push'', ''--no-follow-tags'', $upstream.Remote, (''HEAD:'' + $upstream.Merge)') -and $workerSource.Contains('''push'', ''--no-follow-tags'', ''-u'', ''origin'', $branch')) 'Worker pushes only explicit branch refspecs without following tags'
    Assert-True ($workerSource.Contains("'for-each-ref', '--format=%(refname:short)', 'refs/heads'") -and $workerSource.Contains("'switch', '--no-guess', `$targetBranch") -and $workerSource.Contains("'show-ref', '--verify', '--quiet', ('refs/heads/' + `$targetBranch)")) 'Worker lists local branches and switches branches with explicit validation'

    $masterSource = [IO.File]::ReadAllText((Join-Path $sourcePath 'Unified-Assist-v2.ahk'))
    Assert-True ($masterSource -match '#Include Modules\\gitSync\.ahk' -and $masterSource.Contains('GitSyncTray := Menu()') -and $masterSource.Contains('GitSyncTray.Add("Status...", UA_GS_Show)') -and $masterSource.Contains('GitSyncTray.Add("Sync All Repositories", UA_GS_SyncAllFavorites)') -and $masterSource.Contains('GitSyncTray.Add("Sync Repository...", UA_GS_SyncRepository)') -and $masterSource.Contains('Tray.Add("Git Sync", GitSyncTray)')) 'Master script includes Git Sync and groups its tray entries under one submenu'
    Assert-True ($masterSource.Contains('UA_MM_MapActions("Git Sync", "git_sync", "git_sync_current", "git_sync_all", "git_sync_repo")')) 'Git Sync module owns both no-dialog actions'
    Assert-True ($masterSource.Contains('UA_MM_Register("Git Sync", false, 0, UA_GS_Disable)')) 'Git Sync module is registered disabled by default'
    $actionSource = [IO.File]::ReadAllText((Join-Path $sourcePath 'Modules\actionEngine.ahk'))
    Assert-True ($actionSource.Contains('key:"git_sync"') -and $actionSource.Contains('key:"git_sync_current"') -and $actionSource.Contains('key:"git_sync_all"') -and $actionSource.Contains('key:"git_sync_repo"') -and $actionSource.Contains('UA_key = "git_sync"') -and $actionSource.Contains('UA_key = "git_sync_current"') -and $actionSource.Contains('UA_key = "git_sync_all"') -and $actionSource.Contains('UA_key = "git_sync_repo"')) 'Action Palette exposes and dispatches all Git Sync actions'
    $settingsSource = [IO.File]::ReadAllText((Join-Path $sourcePath 'Modules\settings.ahk'))
    Assert-True ([regex]::IsMatch($settingsSource, 'UA_Settings_Add\("git_sync", "Git Sync", "Open status", "", "Global"') -and [regex]::IsMatch($settingsSource, 'UA_Settings_Add\("git_sync_current", "Git Sync", "Sync current repository", "", "Global"') -and [regex]::IsMatch($settingsSource, 'UA_Settings_Add\("git_sync_all", "Git Sync", "Sync all saved repositories", "", "Global"') -and [regex]::IsMatch($settingsSource, 'UA_Settings_Add\("git_sync_repo", "Git Sync", "Sync repository\.\.\.", "", "Global"')) 'Settings expose all Git Sync shortcuts with empty defaults'
    $moduleSource = [IO.File]::ReadAllText($modulePath)
    Assert-True ($moduleSource.Contains('FileSelect("D", start, "Select a Git repository folder")') -and $moduleSource.Contains('UA_GS_StartBatch(0, [picked], "Selected repository", true)') -and $moduleSource.Contains('UA_GS_StartBatch(0, paths, "All repositories", true)')) 'No-dialog actions start headless batches from a picked repository or saved repositories without opening status'
    Assert-True ($moduleSource.Contains('if job.HasOwnProp("headless") && job.headless {') -and $moduleSource.Contains('UA_GS_TrayTip(UA_GS_NotificationText(job))') -and $moduleSource.Contains('if job.failures') -and $moduleSource.Contains('MsgBox(lines, "Git Sync - " job.originLabel, 48)')) 'Headless batches notify through the tray and prompt only when a repository fails'
    Assert-True ($moduleSource.Contains('["Repository", "Branch", "Status", "Path", " " Chr(0x21BB), Chr(0x2713), Chr(0x2193), Chr(0x2191)]') -and $moduleSource.Contains('if hit.col = 2') -and $moduleSource.Contains('else if hit.col = 5') -and $moduleSource.Contains('else if hit.col = 6') -and $moduleSource.Contains('UA_GS_CommitSelected(ui, path)') -and $moduleSource.Contains('else if hit.col = 7') -and $moduleSource.Contains('else if hit.col = 8') -and $moduleSource.Contains('ui.lv.Add("", name, branchText, status, displayPath, iconFetch, iconCommit, iconPull, iconPush)') -and $moduleSource.Contains('UA_GS_RequestBranchPicker(ui, path)') -and $moduleSource.Contains('UA_GS_ShowBranchPicker(ui, path, branches, cached.current') -and $moduleSource.Contains('UA_GS_ResolvePendingBranchPicker(ui, key)') -and -not $moduleSource.Contains('ui.branchDdl') -and $moduleSource.Contains('UA_GS_RowClick(ui, ctrl, info)') -and $moduleSource.Contains('UA_GS_RowContextMenu(ui, ctrl, item, isRight, x, y)') -and $moduleSource.Contains('UA_GS_Resize(ui, minMax, w, h)') -and $moduleSource.Contains('UA_GS_StartSingle(path, ui, "fetch")') -and $moduleSource.Contains('UA_GS_StartSingle(path, ui, "pull")') -and $moduleSource.Contains('UA_GS_StartSingle(path, ui, "push")')) 'Status dialog exposes repository-first columns with row fetch/commit/pull/push icons at the end, branch-column picker dialog, context menu, and resize handler'
    Assert-True ($moduleSource.Contains('ui.commitPush := g.Add("Button"') -and $moduleSource.Contains('UA_GS_CommitPushSelected(ui)') -and $moduleSource.Contains('UA_GS_StartCommitPush(ui, paths, message)') -and $moduleSource.Contains('mode = "commit_push"') -and $moduleSource.Contains('UA_GS_SyncAction(ui)') -and -not $moduleSource.Contains('ui.syncSelected := g.Add("Button"') -and -not $moduleSource.Contains('ui.commitSelected := g.Add("Button"') -and -not $moduleSource.Contains('ui.close := g.Add("Button"') -and $workerSource.Contains("mode -eq 'commit_push'") -and $workerSource.Contains('Invoke-RepositoryCommitPush')) 'Status dialog streamlines buttons to a dual sync button and Commit & Push action'
    Assert-True ($moduleSource.Contains('ui.syncAll.Text := hasSelection ? "Sync selected" : "Sync all"') -and $moduleSource.Contains('ui.commitPush.Enabled := !busy && hasSelection') -and -not $moduleSource.Contains('ui.commitSelected.Enabled')) 'Sync button has dual selection behavior and Commit & Push requires selection'
    Assert-True ($moduleSource.Contains('ui.intro := g.Add("Text", "xm w920 h22"') -and $moduleSource.Contains('Row icons:') -and $moduleSource.Contains('introH := 22') -and $moduleSource.Contains('ui.intro.Move(mX, topY, contentW, introH)')) 'Status dialog header is concise and reserved in the resize layout'
    Assert-True (-not $moduleSource.Contains('ui.currentLine') -and -not $moduleSource.Contains('UA_GS_UpdateCurrentLine') -and -not $moduleSource.Contains('Current Explorer repository') -and -not $moduleSource.Contains('Checking repository status...')) 'Status dialog omits the current Explorer repository line and idle checking message'
    Assert-True ($moduleSource.Contains('ui.addFolder := g.Add("Button", "xm y+10 w110"') -and $moduleSource.Contains('ui.remove := g.Add("Button", "x+7 yp w130"') -and $moduleSource.Contains('ui.refresh := g.Add("Button", "x+7 yp w85"') -and $moduleSource.Contains('ui.logs := g.Add("Button", "x+7 yp w95"') -and $moduleSource.Contains('ui.syncAll := g.Add("Button", "x+7 yp w125"') -and $moduleSource.Contains('ui.commitPush := g.Add("Button", "x+7 yp w140"') -and $moduleSource.Contains('btnY := lvY + lvH + 10') -and $moduleSource.Contains('ui.addFolder.Move(mX, btnY)') -and $moduleSource.Contains('ui.commitPush.Move(mX + 580, btnY)')) 'Status dialog places all footer buttons in one row'
    $explorerSource = [IO.File]::ReadAllText((Join-Path $sourcePath 'Modules\explorerContextMenu.ahk'))
    Assert-True ($explorerSource.Contains('["11_GitSync", "Git Sync...", "git-sync"]') -and $explorerSource.Contains('["03_GitSync", "Git Sync...", "git-sync"]') -and $explorerSource.Contains('} else if action = "git-sync" {') -and $explorerSource.Contains('UA_GS_SyncFolders(paths)')) 'Explorer context menu exposes Git Sync for selected folders and folder background'
    $bridgeSource = [IO.File]::ReadAllText((Join-Path $sourcePath 'ExplorerShellBridge.ahk'))
    Assert-True ($bridgeSource.Contains('(action = "git-sync")')) 'Explorer bridge permits the Git Sync action identifier'

    # ------------------------------------------------------------------
    # AutoHotkey helper and batch bookkeeping tests.
    # ------------------------------------------------------------------
    Write-Host '--- AutoHotkey helper tests ---'
    if (-not $AhkPath) {
        $candidates = @(
            'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe',
            (Join-Path $env:LOCALAPPDATA 'Programs\AutoHotkey\v2\AutoHotkey64.exe')
        )
        foreach ($candidate in $candidates) {
            if (Test-Path -LiteralPath $candidate) { $AhkPath = $candidate; break }
        }
    }
    if (-not $AhkPath -or -not (Test-Path -LiteralPath $AhkPath)) {
        throw "AutoHotkey v2 was not found. Pass -AhkPath to run the AHK helper tests."
    }

    $ahkRoot = Join-Path $testRoot 'ahk'
    $null = New-Item -ItemType Directory -Path $ahkRoot
    Copy-Item -LiteralPath (Join-Path $sourcePath 'Modules'), (Join-Path $sourcePath 'Lib') -Destination $ahkRoot -Recurse
    $sharedPath = Join-Path $ahkRoot 'Modules\sharedUtils.ahk'
    $shared = [IO.File]::ReadAllText($sharedPath).Replace('A_MyDocuments "\UnifiedAssist"', 'A_ScriptDir "\TestData"')
    [IO.File]::WriteAllText($sharedPath, $shared, $utf8)
    $copiedModulePath = Join-Path $ahkRoot 'Modules\gitSync.ahk'
    $copiedModule = [IO.File]::ReadAllText($copiedModulePath)
    $copiedModule = $copiedModule.Replace('A_MyDocuments "\UnifiedAssist\GitSync.ini"', 'A_ScriptDir "\TestData\GitSync.ini"')
    $copiedModule = $copiedModule.Replace('A_MyDocuments "\UnifiedAssist\GitSync"', 'A_ScriptDir "\TestData\GitSync"')
    [IO.File]::WriteAllText($copiedModulePath, $copiedModule, $utf8)
    $main = [IO.File]::ReadAllText((Join-Path $sourcePath 'Unified-Assist-v2.ahk')).Replace('#SingleInstance Force', '#SingleInstance Off')
    $main = $main.Replace('Tray := A_TrayMenu', "UA_GS_TestRun()`r`nExitApp()`r`nTray := A_TrayMenu")
    $checks = @'

#Warn All, StdOut
UA_GS_Assert(condition, message) {
    if !condition
        throw Error(message)
    FileAppend("PASS " message "`n", "*")
}

UA_GS_TestRun() {
    global UA_GS_Config, UA_GS_Dir, UA_GS_Gui, UA_MM_Modules
    global UA_QAP_Config, UA_Settings_Bindings
    try {
        ; Path and key helpers.
        UA_GS_Assert(UA_GS_CleanPath("  C:\Work\Repo\\  ") = "C:\Work\Repo", "CleanPath trims spaces and trailing separators")
        UA_GS_Assert(UA_GS_CleanPath("C:\") = "C:\", "CleanPath preserves a drive root")
        UA_GS_Assert(UA_GS_CleanPath("C:/Work/Repo//") = "C:/Work/Repo", "CleanPath trims repeated forward separators")
        UA_GS_Assert(UA_GS_PathKey("C:\Work\Repo\") = UA_GS_PathKey("c:\work\repo"), "PathKey ignores case and trailing separators")
        UA_GS_Assert(UA_GS_FolderName("C:\Work\MyRepo\") = "MyRepo", "FolderName returns the final folder name")
        scratchMap := Map("present", 1)
        UA_GS_MapDelete(scratchMap, "missing")
        UA_GS_MapDelete(scratchMap, "present")
        UA_GS_Assert(scratchMap.Count = 0, "MapDelete safely removes present keys and ignores missing keys")

        ; Favorites INI persistence and deduplication.
        UA_GS_Config := A_ScriptDir "\TestData\GitSync.ini"
        UA_GS_Dir := A_ScriptDir "\TestData\GitSync"
        if FileExist(UA_GS_Config)
            FileDelete(UA_GS_Config)
        UA_GS_SaveFavorites(["C:\Repos\Alpha", "C:\Repos\Beta\"])
        files := UA_GS_LoadFavorites()
        UA_GS_Assert(files.Length = 2 && files[1] = "C:\Repos\Alpha" && files[2] = "C:\Repos\Beta", "Favorites round-trip through GitSync.ini in order")
        IniWrite("C:\Repos\Alpha", UA_GS_Config, "Favorites", "1")
        IniWrite("c:\repos\alpha\", UA_GS_Config, "Favorites", "2")
        IniWrite("C:\Repos\Gamma", UA_GS_Config, "Favorites", "3")
        IniWrite("C:\Repos\Gamma\", UA_GS_Config, "Favorites", "4")
        files := UA_GS_LoadFavorites()
        UA_GS_Assert(files.Length = 2 && files[1] = "C:\Repos\Alpha" && files[2] = "C:\Repos\Gamma", "LoadFavorites drops case-insensitive duplicate paths")
        UA_GS_SaveFavorites(["C:\Repos\Delta"])
        files := UA_GS_LoadFavorites()
        UA_GS_Assert(files.Length = 1 && files[1] = "C:\Repos\Delta" && IniRead(UA_GS_Config, "Favorites", "2", "") = "" && IniRead(UA_GS_Config, "Favorites", "4", "") = "", "Saving fewer favorites clears all previous INI entries")
        IniWrite("C:\Repos\First", UA_GS_Config, "Favorites", "1")
        IniWrite("C:\Repos\Ten", UA_GS_Config, "Favorites", "10")
        IniWrite("C:\Repos\Three", UA_GS_Config, "Favorites", "3")
        files := UA_GS_LoadFavorites()
        UA_GS_Assert(files.Length = 3 && files[1] = "C:\Repos\First" && files[2] = "C:\Repos\Three" && files[3] = "C:\Repos\Ten", "LoadFavorites handles gaps and sorts numeric keys properly")

        ; Log retention pruning keeps only the newest maxFiles sync logs.
        pruneDir := UA_GS_LogDir()
        loop 5
            FileAppend("x`n", pruneDir "\sync-2026120" A_Index "-120000-100" A_Index ".log", "UTF-8-RAW")
        loop 5
            FileSetTime("2026120" A_Index "120000", pruneDir "\sync-2026120" A_Index "-120000-100" A_Index ".log", "M")
        UA_GS_PruneLogs(2, 3650)
        remainingLogs := 0
        Loop Files, pruneDir "\sync-*.log", "F"
            remainingLogs += 1
        UA_GS_Assert(remainingLogs = 2, "PruneLogs trims older sync logs down to maxFiles")

        ; Status text formatting.
        UA_GS_Assert(UA_GS_StatusText(0) = "Not a Git repository", "Missing status object is shown as not a repository")
        UA_GS_Assert(UA_GS_StatusText(Map("valid", false)) = "Not a Git repository", "Invalid repository status is shown clearly")
        UA_GS_Assert(UA_GS_StatusText(Map("valid", true, "detached", true)) = "Detached HEAD - sync blocked", "Detached status reports sync is blocked")
        UA_GS_Assert(UA_GS_StatusText(Map("valid", true, "upstream", "")) = "No upstream", "Repository without upstream reports No upstream")
        UA_GS_Assert(UA_GS_StatusText(Map("valid", true, "upstream", "origin/main")) = "Up to date", "Clean tracked branch reports Up to date")
        UA_GS_Assert(UA_GS_StatusText(Map("valid", true, "upstream", "origin/main", "ahead", 2)) = "Needs push (ahead 2)", "Ahead status shows commit count and push hint")
        UA_GS_Assert(UA_GS_StatusText(Map("valid", true, "upstream", "origin/main", "behind", 3)) = "Needs pull (behind 3)", "Behind status shows commit count and pull hint")
        UA_GS_Assert(UA_GS_StatusText(Map("valid", true, "upstream", "origin/main", "ahead", 1, "behind", 3)) = "Diverged (ahead 1, behind 3)", "Diverged status shows both counts")
        UA_GS_Assert(UA_GS_StatusText(Map("valid", true, "upstream", "", "dirty", true, "dirtyCount", 1)) = "Dirty (1 change) - sync blocked; No upstream", "Dirty singular status is combined with missing upstream")
        UA_GS_Assert(UA_GS_StatusText(Map("valid", true, "upstream", "origin/main", "dirty", true, "dirtyCount", 2, "behind", 4)) = "Dirty (2 changes) - sync blocked; Needs pull (behind 4)", "Dirty plural status is combined with divergence")

        ; Result line formatting.
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", true, "repo", "repo")) = "repo: Synced (up to date)", "Successful sync with no actions shows up to date")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", true, "code", "fetched", "repo", "repo", "remote", "origin")) = "repo: Fetched (origin)", "Fetch result line names the fetched remote")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", true, "code", "pulled", "repo", "repo", "pulled", true)) = "repo: Pulled (fast-forward)", "Pull result line reports fast-forward")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", true, "code", "pulled", "repo", "repo", "pulled", false)) = "repo: Pulled (up to date)", "Pull no-op reports up to date")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", true, "code", "pushed", "repo", "repo", "pushed", true)) = "repo: Pushed", "Push result line reports push")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", true, "code", "pushed", "repo", "repo", "pushed", false)) = "repo: Pushed (up to date)", "Push no-op reports up to date")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", true, "repo", "repo", "pulled", true, "submodules", true, "pushed", true)) = "repo: Synced (pulled, submodules updated, pushed)", "Successful sync lists all completed steps")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", true, "repo", "repo", "pushed", true, "newUpstream", true, "branch", "feature")) = "repo: Synced (pushed -u origin/feature)", "New upstream success names the pushed branch")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", true, "repo", "repo", "code", "committed_pushed", "commit", "abc1234", "branch", "main", "pushed", true)) = "repo: Committed & pushed (abc1234)", "Commit & Push result line reports the commit hash and push")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", true, "repo", "repo", "code", "committed_pushed", "commit", "abc1234", "branch", "main", "pushed", false)) = "repo: Committed (abc1234) - nothing to push", "Commit & Push with up-to-date remote reports nothing to push")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", false, "repo", "repo", "code", "push_failed", "committed", true, "commit", "abc1234", "error", "rejected")) = "repo: Committed abc1234 locally; push failed - rejected", "Commit & Push push failure notes the local commit")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", false, "code", "cancelled_upstream", "committed", true, "commit", "abc1234")) = "repo: Skipped (no upstream; push declined) - committed abc1234 locally", "Commit & Push skipped upstream notes the local commit")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", false, "code", "missing_upstream")) = "repo: Skipped (no upstream)", "Missing upstream result is reported as skipped")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", false, "code", "cancelled_upstream")) = "repo: Skipped (no upstream; push declined)", "Declined new-branch push is reported as skipped")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", false, "code", "diverged", "error", "Line one`nLine two")) = "repo: Failed - Line one Line two", "Failure messages collapse newlines")
        UA_GS_Assert(UA_GS_ResultLine("C:\x\repo", Map("ok", false, "code", "push_failed")) = "repo: Failed - push_failed", "Failure without message falls back to result code")
        UA_GS_Assert(UA_GS_ResultLine("C:\Projects\Sample", Map("ok", true)) = "Sample: Synced (up to date)", "Result line falls back to folder name when repo is absent")
        longLine := UA_GS_ResultLine("C:\x\repo", Map("ok", false, "error", "012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890"))
        UA_GS_Assert(StrLen(longLine) = StrLen("repo: Failed - ") + 220 && SubStr(longLine, -3) = "...", "Long failure messages are truncated for the summary")

        ; Commit result formatting.
        UA_GS_Assert(UA_GS_CommitResultLine("C:\x\repo", Map("ok", true, "repo", "repo", "commit", "abc1234", "branch", "main")) = "repo: Committed (abc1234 on main)", "Commit result line reports hash and branch")
        UA_GS_Assert(UA_GS_CommitResultLine("C:\x\repo", Map("ok", true, "repo", "repo")) = "repo: Committed (committed)", "Commit result line falls back when hash is absent")
        UA_GS_Assert(UA_GS_CommitResultLine("C:\x\repo", Map("ok", false, "code", "nothing_to_commit", "repo", "repo")) = "repo: Skipped (nothing to commit)", "Nothing-to-commit result is reported as skipped")
        UA_GS_Assert(UA_GS_CommitResultLine("C:\x\repo", Map("ok", false, "code", "commit_failed", "error", "Line one`nLine two")) = "repo: Failed - Line one Line two", "Commit failure message collapses newlines")
        UA_GS_Assert(UA_GS_CommitResultLine("C:\x\repo", Map("ok", false, "code", "commit_failed")) = "repo: Failed - commit_failed", "Commit failure without message falls back to code")
        UA_GS_Assert(UA_GS_CommitSummaryText({successes:1, skipped:1, failures:2}) = "Git Sync Commit: 1 committed, 1 skipped, 2 failed.", "Commit summary reports committed, skipped and failed counts")

        ; Headless batch summary and notification formatting.
        quietJob := {originLabel:"All repositories", successes:2, skipped:1, failures:0, logPath:"C:\Logs\sync.log"}
        UA_GS_Assert(UA_GS_SummaryText(quietJob) = "Git Sync All repositories: 2 synced, 1 skipped, 0 failed.", "Batch summary reports synced, skipped and failed counts")
        cpJob := {originLabel:"Commit & Push", successes:2, skipped:0, failures:1, logPath:"C:\Logs\sync.log"}
        UA_GS_Assert(UA_GS_SummaryText(cpJob) = "Git Sync Commit & Push: 2 succeeded, 0 skipped, 1 failed.", "Commit & Push summary uses succeeded wording")
        UA_GS_Assert(UA_GS_NotificationText(quietJob) = "Git Sync All repositories: 2 synced, 1 skipped, 0 failed. Log: C:\Logs\sync.log", "Tray notification includes concise counts and log path")
        detailJob := {originLabel:"All repositories", successes:1, skipped:0, failures:1, logPath:"C:\Logs\sync.log", results:[{path:"C:\Repos\Good", result:Map("ok", true, "repo", "Good")}, {path:"C:\Repos\Bad", result:Map("ok", false, "repo", "Bad", "code", "diverged", "error", "diverged")}]}
        detailText := UA_GS_DetailsText(detailJob)
        UA_GS_Assert(InStr(detailText, "Good: Synced (up to date)") && InStr(detailText, "Bad: Failed - diverged") && InStr(detailText, "Log: C:\Logs\sync.log"), "Batch details list each object result and the log path")
        manyResults := []
        loop 30
            manyResults.Push({path:"C:\Repos\R" A_Index, result:Map("ok", true)})
        manyJob := {originLabel:"All repositories", successes:30, skipped:0, failures:0, logPath:"C:\Logs\sync.log", results:manyResults}
        UA_GS_Assert(InStr(UA_GS_DetailsText(manyJob), "... 5 more (see log)"), "Batch details truncate after 25 repositories")

        ; Batch bookkeeping continues after failures and skipped repositories.
        job := {batch: true, ui: 0, queue: [Map("path", "C:\Repos\One"), Map("path", "C:\Repos\Two"), Map("path", "C:\Repos\Three")], results: [], successes: 0, skipped: 0, failures: 0}
        more := UA_GS_RecordResult(job, job.queue[1], Map("ok", false, "code", "diverged", "error", "diverged"))
        UA_GS_Assert(more = true && job.failures = 1 && job.successes = 0 && job.skipped = 0 && job.results.Length = 1 && job.queue.Length = 2 && job.results[1].path = "C:\Repos\One", "Batch records a failure and continues to the next repository")
        more := UA_GS_RecordResult(job, job.queue[1], Map("ok", false, "code", "missing_upstream", "skipped", true))
        UA_GS_Assert(more = true && job.failures = 1 && job.skipped = 1 && job.results.Length = 2 && job.queue.Length = 1, "Batch records a skipped repository and continues")
        more := UA_GS_RecordResult(job, job.queue[1], Map("ok", true))
        UA_GS_Assert(more = false && job.failures = 1 && job.skipped = 1 && job.successes = 1 && job.results.Length = 3 && job.queue.Length = 0, "Batch finishes after the last repository with full summary counts")
        UA_GS_Assert(UA_GS_JobProgress({total: 3, queue: [Map("path", "a")]}) = "3/3", "Batch progress counts the current repository")

        ; Shortcut and action registrations plus worker command mapping.
        UA_QAP_Config := UA_QAP_DefaultConfig()
        UA_Settings_Define()
        foundBindings := Map()
        for binding in UA_Settings_Bindings
            if binding["Id"] = "git_sync" || binding["Id"] = "git_sync_current" || binding["Id"] = "git_sync_all" || binding["Id"] = "git_sync_repo"
                foundBindings[binding["Id"]] := binding
        for id in ["git_sync", "git_sync_current", "git_sync_all", "git_sync_repo"] {
            UA_GS_Assert(foundBindings.Has(id) && foundBindings[id]["Default"] = "" && !foundBindings[id]["Fixed"]
                && foundBindings[id]["Module"] = "Git Sync" && foundBindings[id]["Scope"] = "Global"
                && IsObject(foundBindings[id]["Callback"]),
                "Shortcut settings expose optional empty-default binding: " id)
        }
        actions := Map()
        for action in UA_GetActions()
            actions[action.key] := action
        UA_GS_Assert(actions.Has("git_sync") && actions["git_sync"].shortcut = "" && actions.Has("git_sync_current") && actions["git_sync_current"].shortcut = "" && actions.Has("git_sync_all") && actions["git_sync_all"].shortcut = "" && actions.Has("git_sync_repo") && actions["git_sync_repo"].shortcut = "", "Action Palette exposes all Git Sync actions without default shortcuts")
        cmd := UA_PS_WorkerCommand("gitsync", "req.json", "res.json")
        UA_GS_Assert(InStr(cmd, "GitSyncWorker.ps1") && InStr(cmd, " -File ") && InStr(cmd, '-RequestPath "req.json" -ResponsePath "res.json"'), "PowerShell worker mapping passes -RequestPath and -ResponsePath to GitSyncWorker.ps1")

        ; Single-repo finish path handles headless=false (and missing headless) safely.
        UA_MM_Register("Git Sync", false, 0, UA_GS_Disable)
        singleJob := {batch:false, headless:false, ui:0, logPath:"", queue:[], results:[{path:"C:\Repos\One", result:Map("ok", true, "code", "fetched", "remote", "origin", "repo", "One")}], total:1, successes:1, skipped:0, failures:0, declinedCredentials:false, cancelled:false, originLabel:"Current repository"}
        UA_GS_FinishSync(singleJob)
        UA_GS_Assert(!IsObject(UA_GS_SyncJob), "FinishSync completes a single-repo job without property errors")

        ; Disabled module cannot open the dialog.
        UA_MM_Register("Git Sync", false, 0, UA_GS_Disable)
        UA_GS_Show()
        UA_GS_Assert(!IsObject(UA_GS_Gui), "Disabled Git Sync module does not open the status dialog")
        FileAppend("ALL GIT SYNC AHK CHECKS PASSED`n", "*")
    } catch as err {
        FileAppend("FAIL " err.Message " at " err.File ":" err.Line "`n" err.Stack "`n", "*")
        ExitApp(1)
    }
}
'@
    $harnessPath = Join-Path $ahkRoot 'GitSync.Check.ahk'
    [IO.File]::WriteAllText($harnessPath, $main + $checks, $utf8)
    $outputPath = Join-Path $testRoot 'ahk-out.log'
    $errorPath = Join-Path $testRoot 'ahk-err.log'
    $ahkProcess = Start-Process -FilePath $AhkPath -ArgumentList '/ErrorStdOut', ('"' + $harnessPath + '"') -WindowStyle Hidden -RedirectStandardOutput $outputPath -RedirectStandardError $errorPath -PassThru
    $null = $ahkProcess.Handle
    if (-not $ahkProcess.WaitForExit(20000)) {
        Stop-Process -Id $ahkProcess.Id -Force
        throw "AutoHotkey helper checks timed out. Artifacts: $testRoot"
    }
    $ahkOut = if (Test-Path -LiteralPath $outputPath) { [IO.File]::ReadAllText($outputPath) } else { '' }
    $ahkErr = if (Test-Path -LiteralPath $errorPath) { [IO.File]::ReadAllText($errorPath) } else { '' }
    if ($ahkOut) { Write-Host $ahkOut.TrimEnd() }
    if ($ahkErr) { Write-Host $ahkErr.TrimEnd() }
    if ($ahkProcess.ExitCode -ne 0 -or $ahkOut -notmatch 'ALL GIT SYNC AHK CHECKS PASSED') {
        throw "AutoHotkey helper checks failed with exit code $($ahkProcess.ExitCode). Artifacts: $testRoot"
    }

    Write-Host "All Git Sync checks passed. Worker/helper assertions: $($script:passed)"
} finally {
    foreach ($name in $envNames) {
        if ($null -eq $savedEnv[$name]) {
            Remove-Item -Path ("Env:" + $name) -ErrorAction SilentlyContinue
        } else {
            [Environment]::SetEnvironmentVariable($name, $savedEnv[$name], 'Process')
        }
    }
    if ($env:UA_GS_KEEP_TEST_DATA -ne '1') {
        Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
