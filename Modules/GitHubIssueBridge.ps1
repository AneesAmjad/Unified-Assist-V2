#Requires -Version 5.1
param(
    [Parameter(Mandatory=$true)][string]$RequestPath,
    [Parameter(Mandatory=$true)][string]$ResponsePath
)
$ErrorActionPreference = 'Stop'
$env:GH_PROMPT_DISABLED = '1'
$env:GH_PAGER = 'cat'
$env:GH_HOST = 'github.com'
$stage = 'not_created'
$issue = $null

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

function Write-Result([hashtable]$Result) {
    $temp = $ResponsePath + '.partial'
    [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $Result -Depth 20 -Compress), [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temp -Destination $ResponsePath -Force
}

function Start-GhProcess([string[]]$Arguments) {
    $pinfo = New-Object System.Diagnostics.ProcessStartInfo
    $pinfo.FileName = $script:cli
    $pinfo.Arguments = ($Arguments | ForEach-Object { Quote-Argument $_ }) -join ' '
    $pinfo.UseShellExecute = $false
    $pinfo.CreateNoWindow = $true
    $pinfo.RedirectStandardOutput = $true
    $pinfo.RedirectStandardError = $true
    $pinfo.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $pinfo.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $pinfo
    try {
        if (-not $process.Start()) { throw 'Could not start GitHub CLI.' }
        $outTask = $process.StandardOutput.ReadToEndAsync()
        $errTask = $process.StandardError.ReadToEndAsync()
        return @{ process=$process; out=$outTask; err=$errTask; started=[DateTime]::UtcNow }
    } catch {
        $process.Dispose()
        throw
    }
}

function Complete-GhProcess($Handle, [int]$TimeoutMs = 20000) {
    $process = $Handle.process
    try {
        if (-not $process.WaitForExit([Math]::Max($TimeoutMs, 1))) {
            try { $process.Kill() } catch {}
            throw 'GitHub CLI timed out.'
        }
        $out = $Handle.out.GetAwaiter().GetResult()
        $err = $Handle.err.GetAwaiter().GetResult()
        if ($process.ExitCode -ne 0) {
            throw ('GitHub CLI: ' + $err.Trim())
        }
        return $out
    } finally { $process.Dispose() }
}

function Invoke-Gh([string[]]$Arguments) {
    $handle = Start-GhProcess $Arguments
    return Complete-GhProcess $handle 20000
}

function Invoke-GhBatch($ArgumentLists, [int]$MaxConcurrency = 6, [int]$TimeoutMs = 30000) {
    # Launch independent gh reads together so process startup and TLS round trips
    # overlap instead of adding up one repository at a time.
    $count = @($ArgumentLists).Count
    $results = New-Object 'object[]' $count
    if ($count -eq 0) { return @() }
    $active = New-Object 'System.Collections.Generic.List[object]'
    $next = 0
    $finished = 0
    while ($finished -lt $count) {
        while ($next -lt $count -and $active.Count -lt $MaxConcurrency) {
            try {
                $handle = Start-GhProcess ([string[]]$ArgumentLists[$next])
                $handle['index'] = $next
                $active.Add($handle)
            } catch {
                $results[$next] = @{ ok=$false; output=''; error=$_.Exception.Message }
                $finished++
            }
            $next++
        }
        for ($i = $active.Count - 1; $i -ge 0; $i--) {
            $handle = $active[$i]
            $elapsed = ([DateTime]::UtcNow - $handle.started).TotalMilliseconds
            if ($handle.process.HasExited) {
                try {
                    $out = Complete-GhProcess $handle ([int]($TimeoutMs - $elapsed))
                    $results[$handle.index] = @{ ok=$true; output=$out; error='' }
                } catch {
                    $results[$handle.index] = @{ ok=$false; output=''; error=$_.Exception.Message }
                }
                $active.RemoveAt($i)
                $finished++
            } elseif ($elapsed -gt $TimeoutMs) {
                try { $handle.process.Kill() } catch {}
                $handle.process.Dispose()
                $results[$handle.index] = @{ ok=$false; output=''; error='GitHub CLI timed out.' }
                $active.RemoveAt($i)
                $finished++
            }
        }
        if ($finished -lt $count) { Start-Sleep -Milliseconds 25 }
    }
    return $results
}

function Assert-Repo([string]$Repo) {
    if ($Repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { throw 'Invalid repository.' }
}

function Get-RepoLeaf([string]$Repo) {
    $slash = $Repo.LastIndexOf('/')
    if ($slash -lt 0) { return $Repo }
    $Repo.Substring($slash + 1)
}

function Get-Lines([string]$Text) {
    @($Text -split '\r?\n' | Where-Object { $_ -ne '' })
}

function Get-DiscoveredProjectFields($Issues) {
    # When no Project is configured, read the Project items attached to each issue
    # directly, then use the Project that contains the most of these issues.
    $batchSize = 10
    $projects = @{}
    $byUrl = @{}
    $fragment = 'projectItems(first: 10) { nodes { project { id number title } fieldValues(first: 20) { nodes { ... on ProjectV2ItemFieldSingleSelectValue { name field { ... on ProjectV2SingleSelectField { name } } } ... on ProjectV2ItemFieldNumberValue { number field { ... on ProjectV2Field { name } } } } } } }'
    $items = [object[]]$Issues
    $queries = New-Object 'System.Collections.Generic.List[object]'
    for ($offset = 0; $offset -lt $items.Count; $offset += $batchSize) {
        $batch = @($items[$offset..([Math]::Min($offset + $batchSize, $items.Count) - 1)])
        $parts = New-Object 'System.Collections.Generic.List[string]'
        $urlByAlias = @{}
        for ($i = 0; $i -lt $batch.Count; $i++) {
            $repo = [string]$batch[$i]['repo']
            if ($repo -notmatch '^([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)$') { continue }
            $alias = 'q' + $i
            $urlByAlias[$alias] = [string]$batch[$i]['url']
            $parts.Add('  ' + $alias + ': repository(owner: "' + $Matches[1] + '", name: "' + $Matches[2] + '") { issue(number: ' + [int]$batch[$i]['number'] + ') { ' + $fragment + ' } }')
        }
        if (-not $parts.Count) { continue }
        $queries.Add(@{ query=('query { ' + ($parts -join ' ') + ' }'); urlByAlias=$urlByAlias })
    }
    if (-not $queries.Count) { return @{} }
    $argsList = New-Object 'System.Collections.Generic.List[object]'
    foreach ($entry in $queries) {
        $argsList.Add(@('api','graphql','-f',('query=' + $entry.query)))
    }
    $results = @(Invoke-GhBatch @($argsList.ToArray()) 4 30000)
    for ($qi = 0; $qi -lt $queries.Count; $qi++) {
        $result = $results[$qi]
        if (-not $result.ok) { throw $result.error }
        $parsed = ([string]$result.output) | ConvertFrom-Json
        if ($parsed.PSObject.Properties['errors'] -and $parsed.errors) {
            throw (($parsed.errors | ForEach-Object { [string]$_.message }) -join '; ')
        }
        $urlByAlias = $queries[$qi].urlByAlias
        foreach ($alias in $urlByAlias.Keys) {
            $issueNode = $parsed.data.$alias.issue
            if (-not $issueNode) { continue }
            $url = $urlByAlias[$alias]
            foreach ($item in @($issueNode.projectItems.nodes)) {
                if (-not $item -or -not $item.project) { continue }
                $projectKey = [string]$item.project.id
                if (-not $projects.ContainsKey($projectKey)) {
                    $projects[$projectKey] = @{ id=$projectKey; associations=0; valued=0; statuses=0; ranks=0 }
                }
                $info = $projects[$projectKey]
                $info.associations++
                if (-not $byUrl.ContainsKey($url)) { $byUrl[$url] = @{} }
                if ($byUrl[$url].ContainsKey($projectKey)) { continue }
                $statusValue = ''
                $rankValue = ''
                foreach ($fv in @($item.fieldValues.nodes)) {
                    if (-not $fv -or -not $fv.field) { continue }
                    $fieldName = [string]$fv.field.name
                    if ($fieldName -eq 'Status' -and $fv.name) {
                        $statusValue = [string]$fv.name
                    } elseif ($fieldName -eq 'Rank' -and $null -ne $fv.number -and [string]$fv.number -ne '') {
                        $rankValue = [Convert]::ToString([double]$fv.number, [Globalization.CultureInfo]::InvariantCulture)
                    }
                }
                if ($statusValue -ne '') { $info.statuses++ }
                if ($rankValue -ne '') { $info.ranks++ }
                if ($statusValue -ne '' -or $rankValue -ne '') { $info.valued++ }
                $byUrl[$url][$projectKey] = @{ status=$statusValue; rank=$rankValue }
            }
        }
    }
    if (-not $projects.Count) { return @{} }
    $best = $null
    $bestScore = -1
    foreach ($info in $projects.Values) {
        $score = ($info.associations * 1000000) + ($info.valued * 100)
        if ($info.statuses -gt 0 -and $info.ranks -gt 0) { $score += 50 }
        if ($score -gt $bestScore) {
            $best = $info
            $bestScore = $score
        }
    }
    $result = @{}
    foreach ($url in $byUrl.Keys) {
        if ($byUrl[$url].ContainsKey($best.id)) { $result[$url] = $byUrl[$url][$best.id] }
    }
    return @{ index=$result; projectId=[string]$best.id }
}

function Format-ProjectError([string]$Message) {
    if ($Message -match 'read:project|project scope|INSUFFICIENT_SCOPES|missing required scopes') {
        return 'Authorize Project scope in Settings to sync Status and Rank.'
    }
    return $Message
}

function Get-PlanningStatuses([string]$Repo) {
    $parsed = (Invoke-Gh @('api',('repos/' + $Repo + '/planning-statuses'))) | ConvertFrom-Json
    $list = New-Object 'System.Collections.Generic.List[object]'
    foreach ($status in @($parsed)) {
        if (-not $status -or -not $status.name) { continue }
        $list.Add(@{ id=[int]$status.id; name=[string]$status.name; category=[string]$status.category })
    }
    return @($list.ToArray())
}

function Get-ProjectInfo([string]$ProjectId) {
    $query = 'query($id:ID!) { node(id:$id) { ... on ProjectV2 { id number title fields(first:50) { nodes { __typename ... on ProjectV2Field { id name dataType } ... on ProjectV2SingleSelectField { id name options { id name } } } } } } }'
    $parsed = (Invoke-Gh @('api','graphql','-f',('query='+$query),'-f',('id='+$ProjectId))) | ConvertFrom-Json
    if ($parsed.PSObject.Properties['errors'] -and $parsed.errors) {
        throw (($parsed.errors | ForEach-Object { [string]$_.message }) -join '; ')
    }
    $node = $parsed.data.node
    if (-not $node) { throw 'Project was not found or is not accessible.' }
    $fields = @($node.fields.nodes)
    $status = @($fields | Where-Object { $_.__typename -eq 'ProjectV2SingleSelectField' -and $_.name -eq 'Status' } | Select-Object -First 1)
    $rank = @($fields | Where-Object { $_.__typename -eq 'ProjectV2Field' -and $_.name -eq 'Rank' -and $_.dataType -eq 'NUMBER' } | Select-Object -First 1)
    $options = New-Object 'System.Collections.Generic.List[object]'
    if ($status.Count) {
        foreach ($option in @($status[0].options)) {
            if ($option) { $options.Add(@{ id=[string]$option.id; name=[string]$option.name }) }
        }
    }
    return @{
        id=[string]$node.id; number=[int]$node.number; title=[string]$node.title
        statusFieldId=$(if ($status.Count) { [string]$status[0].id } else { '' })
        statuses=@($options.ToArray())
        rankFieldId=$(if ($rank.Count) { [string]$rank[0].id } else { '' })
    }
}

function Start-ProjectItems([string]$ProjectId) {
    $query = 'query($id:ID!,$endCursor:String) { node(id:$id) { ... on ProjectV2 { items(first:100,after:$endCursor) { pageInfo { hasNextPage endCursor } nodes { content { ... on Issue { url } } status:fieldValueByName(name:"Status") { ... on ProjectV2ItemFieldSingleSelectValue { name } } rank:fieldValueByName(name:"Rank") { ... on ProjectV2ItemFieldNumberValue { number } } } } } } }'
    $jq = '.data.node.items.nodes[] | select(.content.url != null) | {url:.content.url,status:(.status.name // ""),rank:(.rank.number // "")} | @json'
    return (Start-GhProcess @('api','graphql','--paginate','-f',('query='+$query),'-f',('id='+$ProjectId),'--jq',$jq))
}

function Complete-ProjectItems($Handle, [int]$TimeoutMs = 30000) {
    $index = @{}
    foreach ($line in (Get-Lines (Complete-GhProcess $Handle $TimeoutMs))) {
        $entry = $line | ConvertFrom-Json
        $entryRank = if ($null -ne $entry.rank -and [string]$entry.rank -ne '') {
            [Convert]::ToString([double]$entry.rank,[Globalization.CultureInfo]::InvariantCulture)
        } else { '' }
        $index[[string]$entry.url] = @{ status=[string]$entry.status; rank=$entryRank }
    }
    return $index
}

function Get-ProjectItems([string]$ProjectId) {
    return (Complete-ProjectItems (Start-ProjectItems $ProjectId))
}

# Project items are the heaviest repeated read of a browse (one paginated GraphQL query for
# the whole project). An incremental refresh reuses this index while it stays inside the
# same 15-minute window the module already uses for cache freshness, and the update command
# patches it so a Status/Rank change never needs a refetch.
$script:ProjectItemsMaxMinutes = 15

function Read-ProjectItemsCache([string]$Path, [string]$ProjectId, [int]$MaxMinutes) {
    # Returns $null when unusable; MaxMinutes of 0 ignores the age (used to patch an entry).
    if (-not $Path -or -not $ProjectId -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try {
        $raw = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8) | ConvertFrom-Json
        if (-not $raw -or [string]$raw.project -ne $ProjectId) { return $null }
        $fetched = [string]$raw.fetched
        if ($fetched -notmatch '^\d{14}$') { return $null }
        $stamp = [DateTime]::ParseExact($fetched, 'yyyyMMddHHmmss', [Globalization.CultureInfo]::InvariantCulture)
        $age = ([DateTime]::UtcNow - $stamp).TotalMinutes
        if ($age -lt 0 -or ($MaxMinutes -gt 0 -and $age -ge $MaxMinutes)) { return $null }
        $index = @{}
        if ($raw.items) {
            foreach ($prop in $raw.items.PSObject.Properties) {
                $entry = $prop.Value
                if ($entry) { $index[[string]$prop.Name] = @{ status=[string]$entry.status; rank=[string]$entry.rank } }
            }
        }
        return $index
    } catch { return $null }
}

function Save-ProjectItemsCache([string]$Path, [string]$ProjectId, $Index) {
    if (-not $Path -or -not $ProjectId) { return }
    try {
        $items = [ordered]@{}
        foreach ($key in $Index.Keys) {
            $entry = $Index[$key]
            if ($entry) { $items[[string]$key] = @{ status=[string]$entry.status; rank=[string]$entry.rank } }
        }
        $payload = ConvertTo-Json -InputObject @{
            project = $ProjectId
            fetched = [DateTime]::UtcNow.ToString('yyyyMMddHHmmss', [Globalization.CultureInfo]::InvariantCulture)
            items = $items
        } -Depth 10 -Compress
        $temp = $Path + '.tmp'
        [IO.File]::WriteAllText($temp, $payload, [Text.UTF8Encoding]::new($false))
        Move-Item -LiteralPath $temp -Destination $Path -Force
    } catch {}
}

function Test-ProjectCacheFresh([string]$Fetched) {
    if ($Fetched -notmatch '^\d{14}$') { return $false }
    try {
        $stamp = [DateTime]::ParseExact($Fetched, 'yyyyMMddHHmmss', [Globalization.CultureInfo]::InvariantCulture)
        $age = ([DateTime]::UtcNow - $stamp).TotalMinutes
        return ($age -ge -5 -and $age -lt 60)
    } catch { return $false }
}

function Read-ProjectSetupCache([string]$Path) {
    $entries = @{}
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $entries }
    try {
        $raw = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($raw -and $raw.entries) {
            foreach ($prop in $raw.entries.PSObject.Properties) {
                $entry = $prop.Value
                if ($entry -and $entry.project -and (Test-ProjectCacheFresh ([string]$entry.fetched))) {
                    $entries[[string]$prop.Name] = @{ fetched=[string]$entry.fetched; project=$entry.project }
                }
            }
        }
    } catch { $entries = @{} }
    return $entries
}

function Save-ProjectSetupCache([string]$Path, $Entries) {
    if (-not $Path) { return }
    try {
        $out = @{}
        foreach ($key in $Entries.Keys) {
            $entry = $Entries[$key]
            $out[[string]$key] = @{ fetched=[string]$entry.fetched; project=$entry.project }
        }
        $payload = ConvertTo-Json -InputObject @{ entries=$out } -Depth 20 -Compress
        $temp = $Path + '.tmp'
        [IO.File]::WriteAllText($temp, $payload, [Text.UTF8Encoding]::new($false))
        Move-Item -LiteralPath $temp -Destination $Path -Force
    } catch {}
}

function Get-Project($Job) {
    if (-not $Job.projectNumber) { return $null }
    $owner = [string]$Job.projectOwner
    $number = [string]$Job.projectNumber
    if ($owner -notmatch '^(?:@me|[A-Za-z0-9-]+)$' -or $number -notmatch '^[1-9][0-9]*$') {
        throw 'Invalid GitHub Project owner or number.'
    }
    $project = (Invoke-Gh @('project','view',$number,'--owner',$owner,'--format','json')) | ConvertFrom-Json
    $fields = ((Invoke-Gh @('project','field-list',$number,'--owner',$owner,'--format','json','--limit','100')) | ConvertFrom-Json).fields
    $status = @($fields | Where-Object { $_.name -eq 'Status' -and $_.type -eq 'ProjectV2SingleSelectField' } | Select-Object -First 1)
    $rank = @($fields | Where-Object { $_.name -eq 'Rank' -and $_.type -eq 'ProjectV2Field' } | Select-Object -First 1)
    # The field-list type alone cannot distinguish number from text/date.
    if ($rank.Count) {
        $dataType = (Invoke-Gh @('api','graphql','-f','query=query($id:ID!) { node(id:$id) { ... on ProjectV2Field { dataType } } }','-f',('id=' + $rank[0].id),'--jq','.data.node.dataType')).Trim()
        if ($dataType -ne 'NUMBER') { $rank = @() }
    }
    return @{
        id = $project.id; title = $project.title
        statusId = $(if ($status.Count) { $status[0].id } else { '' })
        statuses = @(if ($status.Count) { $status[0].options })
        rankId = $(if ($rank.Count) { $rank[0].id } else { '' })
    }
}

try {
    $job = [IO.File]::ReadAllText($RequestPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
    $command = Get-Command gh.exe -CommandType Application -ErrorAction SilentlyContinue
    if (-not $command) { throw 'GitHub CLI is not installed or not on PATH. Install gh and restart Unified Assist.' }
    $script:cli = $command.Source
    # A real API request also detects expired authentication; no tokens are read or stored.
    # Browsing needs the login and the repository list together, so fetch both at once.
    $prefetchedRepos = @()
    if ($job.command -eq 'repositories' -or $job.command -eq 'browse') {
        $pairArgs = New-Object 'System.Collections.Generic.List[object]'
        $pairArgs.Add(@('api','user','--jq','.login'))
        $pairArgs.Add(@('api','--paginate','user/repos?per_page=100&affiliation=owner,collaborator,organization_member','--jq','.[] | select(.has_issues and (.archived | not) and (.disabled | not)) | .full_name'))
        $pair = @(Invoke-GhBatch @($pairArgs.ToArray()) 2 30000)
        if (-not $pair[0].ok) { throw $pair[0].error }
        $login = ([string]$pair[0].output).Trim()
        if (-not $login) { throw 'GitHub authentication required. Run gh auth login.' }
        if (-not $pair[1].ok) { throw $pair[1].error }
        $prefetchedRepos = @(Get-Lines ([string]$pair[1].output) | Sort-Object -Unique)
    } else {
        $login = (Invoke-Gh @('api','user','--jq','.login')).Trim()
        if (-not $login) { throw 'GitHub authentication required. Run gh auth login.' }
    }

    switch ($job.command) {
        'repositories' {
            Write-Result @{ok=$true; login=$login; repos=@($prefetchedRepos)}
        }
        'browse' {
            $incremental = [string]$job.since -match '^\d{14}$'
            $sinceIso = ''
            if ($incremental) {
                try {
                    $sinceTime = [DateTime]::ParseExact([string]$job.since, 'yyyyMMddHHmmss', [Globalization.CultureInfo]::InvariantCulture)
                    $sinceIso = $sinceTime.AddMinutes(-2).ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
                } catch { $incremental = $false }
            }
            $knownRepos = @{}
            if ($incremental -and $job.PSObject.Properties.Name -contains 'knownRepos') {
                foreach ($known in @($job.knownRepos)) {
                    if ($known) { $knownRepos[[string]$known] = $true }
                }
            }
            $knownIssueRows = New-Object 'System.Collections.Generic.List[object]'
            if ($incremental -and ($job.PSObject.Properties.Name -contains 'knownIssues')) {
                foreach ($known in @($job.knownIssues)) {
                    if (-not $known) { continue }
                    $knownRepo = [string]$known.repo
                    if (-not $knownRepos.ContainsKey($knownRepo)) { continue }
                    $knownIssueRows.Add(@{ repo=$knownRepo; number=[int]$known.number; url=[string]$known.url })
                }
            }
            $repos = @($prefetchedRepos)
            $shortlist = @(([string]$job.shortlist -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            $warnings = New-Object 'System.Collections.Generic.List[string]'
            # A shortlist entry is the full owner/repo name or just the repository name.
            # $entry must be bound before the inner Where-Object, which rebinds $_ to repos.
            foreach ($entry in $shortlist) {
                $matched = @($repos | Where-Object { $_ -eq $entry -or (Get-RepoLeaf $_) -eq $entry })
                if (-not $matched.Count) {
                    $warnings.Add("Repository unavailable: $entry")
                }
            }
            $repos = @($repos | Where-Object {
                -not $shortlist.Count -or $_ -in $shortlist -or (Get-RepoLeaf $_) -in $shortlist
            })
            $projectIndex = @{}
            $projectValues = @{}
            $projectInfo = $null
            $projectError = ''
            $projectHandle = $null
            $projectCacheUsed = $false
            $projectItemsCached = $false
            $projectSetupKey = ''
            $projectCachePath = [string]$job.projectCachePath
            if ($job.projectNumber) {
                try {
                    $owner = [string]$job.projectOwner
                    $projectNo = [string]$job.projectNumber
                    if ($owner -notmatch '^(?:@me|[A-Za-z0-9-]+)$' -or $projectNo -notmatch '^[1-9][0-9]*$') { throw 'Invalid Project configuration.' }
                    $projectSetupKey = 'config:' + $owner.ToLowerInvariant() + '/' + $projectNo
                    $cache = Read-ProjectSetupCache $projectCachePath
                    if ($cache.ContainsKey($projectSetupKey)) {
                        $projectInfo = $cache[$projectSetupKey].project
                        $projectCacheUsed = $true
                    } else {
                        $project = (Invoke-Gh @('project','view',$projectNo,'--owner',$owner,'--format','json')) | ConvertFrom-Json
                        if (-not $project.id) { throw 'Project ID not returned.' }
                        $projectInfo = Get-ProjectInfo ([string]$project.id)
                        $cache[$projectSetupKey] = @{ fetched=[DateTime]::UtcNow.ToString('yyyyMMddHHmmss',[Globalization.CultureInfo]::InvariantCulture); project=$projectInfo }
                        Save-ProjectSetupCache $projectCachePath $cache
                    }
                    # Read Project items while the repository issue reads run, unless an
                    # incremental refresh can reuse the cached index.
                    $projectItemsPath = [string]$job.projectItemsPath
                    if ($incremental -and $projectItemsPath) {
                        $cachedItems = Read-ProjectItemsCache $projectItemsPath ([string]$projectInfo.id) $script:ProjectItemsMaxMinutes
                        if ($cachedItems) {
                            $projectIndex = $cachedItems
                            $projectItemsCached = $true
                        } else {
                            $projectHandle = Start-ProjectItems ([string]$projectInfo.id)
                        }
                    } else {
                        $projectHandle = Start-ProjectItems ([string]$projectInfo.id)
                    }
                } catch { $projectIndex = @{}; $projectValues = @{}; $projectError = Format-ProjectError $_.Exception.Message; $projectHandle = $null }
            }
            $issues = New-Object 'System.Collections.Generic.List[object]'
            $completed = New-Object 'System.Collections.Generic.List[string]'
            $jq = '.[] | select(has("pull_request") | not) | {number,title,body:(.body // ""),state,labels:[.labels[].name],author:(.user.login // ""),status:(.status.name // ""),statusCategory:(.status.category // ""),created:.created_at,updated:.updated_at,url:.html_url} | @json'
            # Fetch independent repositories concurrently, then merge in repository order.
            $batchRepos = New-Object 'System.Collections.Generic.List[string]'
            $batchArgs = New-Object 'System.Collections.Generic.List[object]'
            foreach ($repo in $repos) {
                try {
                    Assert-Repo $repo
                    $issueApi = 'repos/' + $repo + '/issues?state=all&per_page=100&sort=updated&direction=desc'
                    if ($incremental -and $knownRepos.ContainsKey($repo)) {
                        $issueApi += '&since=' + [uri]::EscapeDataString($sinceIso)
                    }
                    $batchRepos.Add($repo)
                    $batchArgs.Add(@('api','--paginate',$issueApi,'--jq',$jq))
                } catch { $warnings.Add($repo + ': ' + $_.Exception.Message) }
            }
            $batchResults = @(Invoke-GhBatch @($batchArgs.ToArray()) 8 60000)
            for ($bi = 0; $bi -lt $batchRepos.Count; $bi++) {
                $repo = $batchRepos[$bi]
                $batchResult = $batchResults[$bi]
                if (-not $batchResult.ok) {
                    $warnings.Add($repo + ': ' + $batchResult.error)
                    continue
                }
                $rows = New-Object 'System.Collections.Generic.List[object]'
                foreach ($line in (Get-Lines ([string]$batchResult.output))) {
                    try {
                        $entry = $line | ConvertFrom-Json
                        $projectItem = $projectIndex[[string]$entry.url]
                        $rows.Add(@{
                            repo=$repo; number=$entry.number; title=[string]$entry.title; body=[string]$entry.body
                            state=[string]$entry.state; labels=@($entry.labels); author=[string]$entry.author
                            issueStatus=[string]$entry.status; issueStatusCategory=[string]$entry.statusCategory
                            created=[string]$entry.created; updated=[string]$entry.updated; url=[string]$entry.url
                            status=$(if ($projectItem) { [string]$projectItem.status } else { '' })
                            rank=$(if ($projectItem) { [string]$projectItem.rank } else { '' })
                        })
                    } catch { $warnings.Add($repo + ': ' + $_.Exception.Message) }
                }
                foreach ($row in $rows) { $issues.Add($row) }
                $completed.Add($repo)
            }
            if ($projectHandle) {
                try {
                    $projectIndex = Complete-ProjectItems $projectHandle
                    Save-ProjectItemsCache ([string]$job.projectItemsPath) ([string]$projectInfo.id) $projectIndex
                    foreach ($entryUrl in $projectIndex.Keys) {
                        $projectValues[$entryUrl] = $projectIndex[$entryUrl]
                    }
                    foreach ($row in $issues) {
                        $item = $projectIndex[[string]$row['url']]
                        if ($item) {
                            $row['status'] = [string]$item.status
                            $row['rank'] = [string]$item.rank
                        }
                    }
                } catch {
                    # A cached Project may have been deleted or its fields changed; retry next time.
                    if ($projectCacheUsed -and $projectSetupKey) {
                        $cache = Read-ProjectSetupCache $projectCachePath
                        $cache.Remove($projectSetupKey)
                        Save-ProjectSetupCache $projectCachePath $cache
                    }
                    $projectIndex = @{}
                    $projectValues = @{}
                    $projectError = Format-ProjectError $_.Exception.Message
                }
            } elseif ($projectItemsCached) {
                # Cache hit: apply the stored Status/Rank without touching the API.
                foreach ($entryUrl in $projectIndex.Keys) {
                    $projectValues[$entryUrl] = $projectIndex[$entryUrl]
                }
                foreach ($row in $issues) {
                    $item = $projectIndex[[string]$row['url']]
                    if ($item) {
                        $row['status'] = [string]$item.status
                        $row['rank'] = [string]$item.rank
                    }
                }
            }
            if (-not $job.projectNumber -and ($issues.Count -or $knownIssueRows.Count)) {
                try {
                    $discoveryRows = New-Object 'System.Collections.Generic.List[object]'
                    $seenUrls = @{}
                    foreach ($row in $issues) {
                        $seenUrls[[string]$row['url']] = $true
                        $discoveryRows.Add($row)
                    }
                    foreach ($row in $knownIssueRows) {
                        $knownUrl = [string]$row['url']
                        if ($knownUrl -and -not $seenUrls.ContainsKey($knownUrl)) {
                            $seenUrls[$knownUrl] = $true
                            $discoveryRows.Add($row)
                        }
                    }
                    $discovered = Get-DiscoveredProjectFields $discoveryRows
                    $discoveredIndex = $discovered.index
                    if ($discoveredIndex) {
                        foreach ($row in $issues) {
                            $item = $discoveredIndex[[string]$row['url']]
                            if ($item) {
                                $row['status'] = [string]$item.status
                                $row['rank'] = [string]$item.rank
                            }
                        }
                        foreach ($entryUrl in $discoveredIndex.Keys) {
                            $value = $discoveredIndex[$entryUrl]
                            $projectValues[[string]$entryUrl] = @{ status=[string]$value.status; rank=[string]$value.rank }
                        }
                    }
                    if ($discovered.projectId) {
                        $discoveredId = [string]$discovered.projectId
                        $idKey = 'id:' + $discoveredId
                        $cache = Read-ProjectSetupCache $projectCachePath
                        if ($cache.ContainsKey($idKey)) {
                            $projectInfo = $cache[$idKey].project
                        } else {
                            $projectInfo = Get-ProjectInfo $discoveredId
                            $cache[$idKey] = @{ fetched=[DateTime]::UtcNow.ToString('yyyyMMddHHmmss',[Globalization.CultureInfo]::InvariantCulture); project=$projectInfo }
                            Save-ProjectSetupCache $projectCachePath $cache
                        }
                    }
                } catch { $projectValues = @{}; $projectError = Format-ProjectError $_.Exception.Message }
            }
            Write-Result @{
                ok=$true; login=$login; repos=@($repos); completed=@($completed.ToArray())
                incremental=[bool]$incremental; projectValues=$projectValues; projectItemsCached=[bool]$projectItemsCached
                issues=@($issues.ToArray() | Sort-Object -Property @{Expression={$_.updated};Descending=$true})
                errors=@($warnings.ToArray()); projectError=$projectError; project=$projectInfo
            }
        }
        'update' {
            Assert-Repo $job.repo
            if ($job.login -ne $login) { throw 'GitHub account changed. Refresh the browser before updating.' }
            $issueNumber = 0
            if (-not [int]::TryParse([string]$job.number, [ref]$issueNumber) -or $issueNumber -lt 1) { throw 'Invalid issue number.' }
            $hasLabels = $job.PSObject.Properties.Name -contains 'labels'
            $hasState = $job.PSObject.Properties.Name -contains 'state'
            $hasIssueStatus = $job.PSObject.Properties.Name -contains 'issueStatus'
            $hasTitle = $job.PSObject.Properties.Name -contains 'title'
            $hasBody = $job.PSObject.Properties.Name -contains 'body'
            $titleValue = ''
            if ($hasTitle) {
                $titleValue = ([string]$job.title).Trim()
                if ($titleValue -eq '') { throw 'Issue title cannot be empty.' }
            }
            $stateValue = ''
            if ($hasState) {
                $stateValue = ([string]$job.state).Trim().ToLowerInvariant()
                if ($stateValue -notin @('open','closed')) { throw 'Issue state must be open or closed.' }
            }
            $issueStatusValue = ''
            if ($hasIssueStatus) {
                $issueStatusValue = ([string]$job.issueStatus).Trim()
                if ($issueStatusValue -eq '') { throw 'Issue status cannot be empty.' }
                $planningStatuses = @()
                try { $planningStatuses = @(Get-PlanningStatuses ([string]$job.repo)) } catch { throw 'Issue statuses are not available for this repository.' }
                $statusMatch = @($planningStatuses | Where-Object { $_.name -eq $issueStatusValue } | Select-Object -First 1)
                if (-not $statusMatch.Count) {
                    throw ('Unknown Issue status "' + $issueStatusValue + '". Available: ' + (($planningStatuses | ForEach-Object { $_.name }) -join ', '))
                }
                $issueStatusValue = [string]$statusMatch[0].name
                $statusCategory = [string]$statusMatch[0].category
                if ($statusCategory -eq 'duplicate') { throw 'Marking an issue as duplicate requires choosing the duplicate issue in GitHub.' }
                if ($hasState) {
                    $statusState = if ($statusCategory -in @('completed','not_planned')) { 'closed' } else { 'open' }
                    if ($statusState -ne $stateValue) { throw 'Issue status and state do not match.' }
                }
            }
            $labelNames = New-Object 'System.Collections.Generic.List[string]'
            if ($hasLabels) {
                foreach ($label in @($job.labels)) {
                    $trimmedLabel = ([string]$label).Trim()
                    if ($trimmedLabel -eq '') { continue }
                    $duplicate = $false
                    foreach ($existing in $labelNames) {
                        if ($existing -eq $trimmedLabel) { $duplicate = $true; break }
                    }
                    if (-not $duplicate) { $labelNames.Add($trimmedLabel) }
                }
            }
            if ($labelNames.Count) {
                $availableLabels = @(Get-Lines (Invoke-Gh @('api','--paginate',('repos/' + $job.repo + '/labels?per_page=100'),'--jq','.[].name')))
                $resolvedLabels = New-Object 'System.Collections.Generic.List[string]'
                foreach ($label in $labelNames) {
                    $matchedLabel = @($availableLabels | Where-Object { $_ -eq $label } | Select-Object -First 1)
                    if (-not $matchedLabel.Count) { throw ('Unknown label: ' + $label) }
                    $resolvedLabels.Add([string]$matchedLabel[0])
                }
                $labelNames = $resolvedLabels
            }
            $hasStatus = $job.PSObject.Properties.Name -contains 'status'
            $hasRank = $job.PSObject.Properties.Name -contains 'rank'
            $projectInfo = $null
            $projectId = ''
            $itemId = ''
            $statusName = ''
            $statusOption = $null
            $clearStatus = $false
            $rankValue = 0.0
            $clearRank = $false
            if ($hasStatus -or $hasRank) {
                $projectId = [string]$job.projectId
                if (-not $projectId) { throw 'Project ID is missing. Refresh the browser before updating Status or Rank.' }
                $projectInfo = Get-ProjectInfo $projectId
                $repoParts = @($job.repo -split '/')
                $query = 'query($owner:String!,$name:String!,$number:Int!) { repository(owner:$owner,name:$name) { issue(number:$number) { projectItems(first:20) { nodes { id project { id } } } } } }'
                $parsed = (Invoke-Gh @('api','graphql','-f',('query='+$query),'-f',('owner='+$repoParts[0]),'-f',('name='+$repoParts[1]),'-F',('number='+$issueNumber))) | ConvertFrom-Json
                if ($parsed.PSObject.Properties['errors'] -and $parsed.errors) {
                    throw (($parsed.errors | ForEach-Object { [string]$_.message }) -join '; ')
                }
                foreach ($projectItem in @($parsed.data.repository.issue.projectItems.nodes)) {
                    if ($projectItem -and [string]$projectItem.project.id -eq $projectId) {
                        $itemId = [string]$projectItem.id
                        break
                    }
                }
                if (-not $itemId) { throw 'This issue is not in the selected Project.' }
                if ($hasStatus) {
                    $statusName = ([string]$job.status).Trim()
                    if (-not $projectInfo.statusFieldId) {
                        if ($statusName -ne '') { throw 'This Project has no Status field.' }
                    } elseif ($statusName -eq '') {
                        $clearStatus = $true
                    } else {
                        $statusOption = @($projectInfo.statuses | Where-Object { $_.name -eq $statusName } | Select-Object -First 1)
                        if (-not $statusOption.Count) {
                            throw ('Unknown Status "' + $statusName + '". Available: ' + (($projectInfo.statuses | ForEach-Object { $_.name }) -join ', '))
                        }
                    }
                }
                if ($hasRank) {
                    $rankText = ([string]$job.rank).Trim()
                    if (-not $projectInfo.rankFieldId) {
                        if ($rankText -ne '') { throw 'This Project has no numeric Rank field.' }
                    } elseif ($rankText -eq '') {
                        $clearRank = $true
                    } elseif (-not [double]::TryParse($rankText,[Globalization.NumberStyles]::AllowDecimalPoint,[Globalization.CultureInfo]::InvariantCulture,[ref]$rankValue) -or $rankValue -lt 1 -or $rankValue -gt 5) {
                        throw 'Rank must be between 1 and 5 and the Project must have a numeric Rank field.'
                    }
                }
            }
            $stage = 'updating'
            if ($hasLabels -or $hasState -or $hasIssueStatus -or $hasTitle -or $hasBody) {
                $payloadPath = $RequestPath + '.update.json'
                $payload = @{}
                if ($hasLabels) { $payload['labels'] = @($labelNames.ToArray()) }
                if ($hasState) { $payload['state'] = $stateValue }
                if ($hasIssueStatus) { $payload['status'] = $issueStatusValue }
                if ($hasTitle) { $payload['title'] = $titleValue }
                if ($hasBody) { $payload['body'] = [string]$job.body }
                try {
                    [IO.File]::WriteAllText($payloadPath,(ConvertTo-Json -InputObject $payload -Depth 6 -Compress),[Text.UTF8Encoding]::new($false))
                    [void](Invoke-Gh @('api','--method','PATCH',('repos/' + $job.repo + '/issues/' + $issueNumber),'--input',$payloadPath))
                } finally { Remove-Item -LiteralPath $payloadPath -Force -ErrorAction SilentlyContinue }
            }
            if ($hasStatus) {
                if ($clearStatus -and $projectInfo.statusFieldId) {
                    [void](Invoke-Gh @('project','item-edit','--id',$itemId,'--project-id',$projectId,'--field-id',[string]$projectInfo.statusFieldId,'--clear'))
                } elseif ($statusOption.Count) {
                    [void](Invoke-Gh @('project','item-edit','--id',$itemId,'--project-id',$projectId,'--field-id',[string]$projectInfo.statusFieldId,'--single-select-option-id',[string]$statusOption[0].id))
                }
            }
            if ($hasRank) {
                if ($clearRank -and $projectInfo.rankFieldId) {
                    [void](Invoke-Gh @('project','item-edit','--id',$itemId,'--project-id',$projectId,'--field-id',[string]$projectInfo.rankFieldId,'--clear'))
                } elseif (-not $clearRank -and $projectInfo.rankFieldId) {
                    [void](Invoke-Gh @('project','item-edit','--id',$itemId,'--project-id',$projectId,'--field-id',[string]$projectInfo.rankFieldId,'--number',$rankValue.ToString([Globalization.CultureInfo]::InvariantCulture)))
                }
            }
            # Keep the browser's cached Project index truthful without forcing a refetch.
            if ($job.PSObject.Properties.Name -contains 'projectItemsPath' -and $projectId) {
                $itemsPath = [string]$job.projectItemsPath
                $issueUrl = 'https://github.com/' + $job.repo + '/issues/' + $issueNumber
                $cachedItems = Read-ProjectItemsCache $itemsPath $projectId 0
                if ($null -ne $cachedItems) {
                    if (-not $cachedItems.ContainsKey($issueUrl)) { $cachedItems[$issueUrl] = @{ status=''; rank='' } }
                    $item = $cachedItems[$issueUrl]
                    if ($hasStatus) { $item.status = [string]$statusName }
                    if ($hasRank) { $item.rank = $(if ($clearRank) { '' } else { $rankValue.ToString([Globalization.CultureInfo]::InvariantCulture) }) }
                    Save-ProjectItemsCache $itemsPath $projectId $cachedItems
                }
            }
            Write-Result @{ok=$true; url=('https://github.com/' + $job.repo + '/issues/' + $issueNumber)}
        }
        'issue' {
            Assert-Repo $job.repo
            $issueNumber = 0
            if (-not [int]::TryParse([string]$job.number, [ref]$issueNumber) -or $issueNumber -lt 1) { throw 'Invalid issue number.' }
            $issueData = (Invoke-Gh @('api',('repos/' + $job.repo + '/issues/' + $issueNumber))) | ConvertFrom-Json
            if ($issueData.PSObject.Properties.Name -contains 'pull_request') { throw 'This item is a pull request, not an issue.' }
            $commentList = New-Object 'System.Collections.Generic.List[object]'
            $commentJq = '.[] | {author:(.user.login // ""),created:(.created_at // ""),body:(.body // ""),url:(.html_url // "")} | @json'
            foreach ($line in (Get-Lines (Invoke-Gh @('api','--paginate',('repos/' + $job.repo + '/issues/' + $issueNumber + '/comments?per_page=100'),'--jq',$commentJq)))) {
                $entry = $line | ConvertFrom-Json
                $commentList.Add(@{author=[string]$entry.author; created=[string]$entry.created; body=[string]$entry.body; url=[string]$entry.url})
            }
            $eventList = New-Object 'System.Collections.Generic.List[object]'
            $eventJq = '.[] | select(.event != null and .event != "commented") | {event:(.event // ""),actor:(.actor.login // ""),created:(.created_at // ""),label:(.label.name // ""),assignee:(.assignee.login // ""),from:(.rename.from // ""),to:(.rename.to // ""),milestone:(.milestone.title // ""),commitId:(.commit_id // ""),stateReason:(.state_reason // ""),sourceUrl:(.source.issue.html_url // ""),sourceTitle:(.source.issue.title // ""),url:(.html_url // "")} | @json'
            foreach ($line in (Get-Lines (Invoke-Gh @('api','--paginate',('repos/' + $job.repo + '/issues/' + $issueNumber + '/timeline?per_page=100'),'-H','Accept: application/vnd.github+json','--jq',$eventJq)))) {
                $entry = $line | ConvertFrom-Json
                $eventList.Add(@{
                    event=[string]$entry.event; actor=[string]$entry.actor; created=[string]$entry.created
                    label=[string]$entry.label; assignee=[string]$entry.assignee; from=[string]$entry.from; to=[string]$entry.to
                    milestone=[string]$entry.milestone; commitId=[string]$entry.commitId; stateReason=[string]$entry.stateReason
                    sourceUrl=[string]$entry.sourceUrl; sourceTitle=[string]$entry.sourceTitle; url=[string]$entry.url
                })
            }
            $assignees = New-Object 'System.Collections.Generic.List[string]'
            foreach ($assignee in @($issueData.assignees)) {
                if ($assignee -and $assignee.login) { $assignees.Add([string]$assignee.login) }
            }
            $labels = New-Object 'System.Collections.Generic.List[string]'
            foreach ($label in @($issueData.labels)) {
                if ($label -and $label.name) { $labels.Add([string]$label.name) }
            }
            $author = ''
            if ($issueData.user) { $author = [string]$issueData.user.login }
            $milestone = ''
            if ($issueData.milestone) { $milestone = [string]$issueData.milestone.title }
            Write-Result @{
                ok=$true; login=$login
                issue=@{
                    repo=$job.repo; number=$issueNumber; title=[string]$issueData.title; body=[string]$issueData.body
                    state=[string]$issueData.state; stateReason=[string]$issueData.state_reason
                    issueStatus=[string]$issueData.status.name; issueStatusCategory=[string]$issueData.status.category
                    author=$author
                    assignees=@($assignees.ToArray()); milestone=$milestone; labels=@($labels.ToArray())
                    created=[string]$issueData.created_at; updated=[string]$issueData.updated_at
                    closed=[string]$issueData.closed_at; url=[string]$issueData.html_url; comments=$commentList.Count
                }
                comments=@($commentList.ToArray()); events=@($eventList.ToArray())
            }
        }
        'metadata' {
            Assert-Repo $job.repo
            $labels = @(Get-Lines (Invoke-Gh @('api','--paginate',('repos/' + $job.repo + '/labels?per_page=100'),'--jq','.[].name')))
            $project = $null
            $projectError = ''
            try { $project = Get-Project $job } catch { $projectError = Format-ProjectError $_.Exception.Message }
            $planningStatuses = @()
            try { $planningStatuses = @(Get-PlanningStatuses ([string]$job.repo)) } catch { $planningStatuses = @() }
            Write-Result @{ok=$true; login=$login; repo=$job.repo; labels=@($labels | Sort-Object -Unique); project=$project; projectError=$projectError; planningStatuses=@($planningStatuses)}
        }
        'submit' {
            Assert-Repo $job.repo
            if ($job.login -ne $login) { throw 'GitHub account changed. Refresh repositories and recapture under the intended account.' }
            if ([string]::IsNullOrWhiteSpace($job.title)) { throw 'Issue title is required.' }
            $issueStatusName = ''
            if ($job.PSObject.Properties.Name -contains 'issueStatus') {
                $issueStatusName = ([string]$job.issueStatus).Trim()
                if ($issueStatusName -ne '') {
                    $planningStatuses = @()
                    try { $planningStatuses = @(Get-PlanningStatuses ([string]$job.repo)) } catch { throw 'Issue statuses are not available for this repository.' }
                    $statusMatch = @($planningStatuses | Where-Object { $_.name -eq $issueStatusName } | Select-Object -First 1)
                    if (-not $statusMatch.Count) {
                        throw ('Unknown Issue status "' + $issueStatusName + '". Available: ' + (($planningStatuses | ForEach-Object { $_.name }) -join ', '))
                    }
                    $issueStatusName = [string]$statusMatch[0].name
                    $statusCategory = [string]$statusMatch[0].category
                    if ($statusCategory -in @('completed','not_planned','duplicate')) {
                        throw 'New issues can only start as Draft, Backlog, Todo, In progress or In review.'
                    }
                }
            }
            # Validate project configuration before POST. A later project write can still fail.
            $project = Get-Project $job
            $statusOption = $null
            if ($project -and $job.status) {
                $statusOption = $project.statuses | Where-Object { $_.name -eq $job.status } | Select-Object -First 1
                if (-not $statusOption) { throw 'Selected Status is no longer available. Refresh metadata.' }
            }
            $rank = 0.0
            $hasRank = $project -and $job.rank -ne ''
            if ($hasRank) {
                if (-not $project.rankId -or -not [double]::TryParse([string]$job.rank,[Globalization.NumberStyles]::AllowDecimalPoint,[Globalization.CultureInfo]::InvariantCulture,[ref]$rank) -or $rank -lt 1 -or $rank -gt 5) {
                    throw 'Rank must be between 1 and 5 and the Project must have a numeric Rank field.'
                }
            }
            $payloadPath = $RequestPath + '.payload'
            $payload = @{ title=[string]$job.title; body=[string]$job.body; labels=@($job.labels) }
            if ($issueStatusName -ne '') { $payload['status'] = $issueStatusName }
            try {
                [IO.File]::WriteAllText($payloadPath,(ConvertTo-Json -InputObject $payload -Depth 6 -Compress),[Text.UTF8Encoding]::new($false))
                # Once POST starts, an interrupted response cannot prove that no issue exists.
                $stage = 'uncertain'
                $issue = (Invoke-Gh @('api','--method','POST',('repos/' + $job.repo + '/issues'),'--input',$payloadPath)) | ConvertFrom-Json
                if (-not $issue.html_url -or -not $issue.number) { throw 'Issue creation response did not contain a URL.' }
                $stage = 'created'
                # Persist the receipt before attempting any secondary Project writes.
                Write-Result @{ok=$false; stage=$stage; url=$issue.html_url; number=$issue.number; error='Issue created; Project assignment not yet confirmed.'; intermediate=$true}
                if ($project) {
                    $item = (Invoke-Gh @('project','item-add',[string]$job.projectNumber,'--owner',[string]$job.projectOwner,'--url',[string]$issue.html_url,'--format','json')) | ConvertFrom-Json
                    if (-not $item.id) { throw 'Project item ID was not returned.' }
                    if ($statusOption) {
                        [void](Invoke-Gh @('project','item-edit','--id',[string]$item.id,'--project-id',[string]$project.id,'--field-id',[string]$project.statusId,'--single-select-option-id',[string]$statusOption.id))
                    }
                    if ($hasRank) {
                        [void](Invoke-Gh @('project','item-edit','--id',[string]$item.id,'--project-id',[string]$project.id,'--field-id',[string]$project.rankId,'--number',$rank.ToString([Globalization.CultureInfo]::InvariantCulture)))
                    }
                }
                Write-Result @{ok=$true; stage='created'; url=$issue.html_url; number=$issue.number}
            } finally { Remove-Item -LiteralPath $payloadPath -Force -ErrorAction SilentlyContinue }
        }
        default { throw 'Unknown GitHub bridge command.' }
    }
} catch {
    $message = $_.Exception.Message
    if ($stage -eq 'updating') { $message = 'Changes may be partially applied; refresh to verify. ' + $message }
    $result = @{ok=$false; stage=$stage; error=$message}
    if ($issue -and $issue.html_url) { $result.url=$issue.html_url; $result.number=$issue.number }
    Write-Result $result
}
