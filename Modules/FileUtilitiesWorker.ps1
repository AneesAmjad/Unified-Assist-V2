param([Parameter(Mandatory=$true)][string]$WorkDir)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$report = New-Object 'System.Collections.Generic.List[string]'
$progressPath = Join-Path $WorkDir 'progress.txt'
function Progress-Text([string]$s) { [IO.File]::WriteAllText($progressPath,$s,$utf8) }
function Check-Cancel { if ([IO.File]::Exists((Join-Path $WorkDir 'cancel'))) { throw 'Cancelled. Completed changes and partial output are retained.' } }
function Plain([string]$p) {
    if ($p -notmatch '^[A-Za-z]:\\' -or $p.Substring(2) -match '[:*?<>|"\x00-\x1f]') { throw "Expected a local absolute path: $p" }
    $full = [IO.Path]::GetFullPath($p).TrimEnd('\')
    if ($full.Length -le 2) { throw 'Drive roots are not supported.' }
    $cur = $full
    while ($cur.Length -gt 2) {
        $a = [IO.File]::GetAttributes($cur)
        if ($a -band [IO.FileAttributes]::ReparsePoint) { throw "Reparse point refused: $cur" }
        $cur = [IO.Path]::GetDirectoryName($cur)
        if (-not $cur) { break }
    }
    return $full
}
function Folder([string]$p) {
    $full = Plain $p
    if (-not [IO.Directory]::Exists($full)) { throw "Expected folder: $full" }
    return $full
}
function Regular([string]$p) {
    $full = Plain $p
    if (-not [IO.File]::Exists($full)) { throw "Expected file: $full" }
    return $full
}
# Only read-only size scans may continue after inaccessible entries.
# Empty-folder discovery and other consumers retain their strict behavior.
function Walk([string[]]$roots, $skippedEntries = $null) {
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $stack = New-Object 'System.Collections.Generic.Stack[string]'
    foreach ($root in $roots) { $stack.Push((Plain $root)) }
    while ($stack.Count) {
        Check-Cancel
        $p = $stack.Pop()
        if (-not $seen.Add($p)) { continue }
        try {
            $a = [IO.File]::GetAttributes($p)
            if ($a -band [IO.FileAttributes]::ReparsePoint) {
                $report.Add("Skipped reparse point: $p")
                if ($null -ne $skippedEntries) {
                    $skippedEntries.Add(@{path=$p;reason='reparse'})
                }
                continue
            }
            [void](Plain $p)
            $item = Get-Item -LiteralPath $p -Force -ErrorAction Stop
            if ($a -band [IO.FileAttributes]::Directory) {
                # Enumeration is lazy: catch failures while iterating, not
                # merely while creating the enumerator.
                foreach ($child in [IO.Directory]::EnumerateFileSystemEntries($p)) { $stack.Push($child) }
            }
        } catch {
            if ($null -eq $skippedEntries) { throw }
            $report.Add("Skipped inaccessible or unreadable entry: $p -- $($_.Exception.Message)")
            $skippedEntries.Add(@{path=$p;reason='unreadable'})
            continue
        }
        $item
    }
}
function Hash-File([string]$p,[string]$algorithm='SHA256') {
    $p = Regular $p
    $h = [Security.Cryptography.HashAlgorithm]::Create($algorithm)
    if (-not $h) { throw 'Unsupported checksum algorithm.' }
    $stream = [IO.File]::Open($p,'Open','Read','Read')
    try {
        $buffer = New-Object byte[] (1024*1024)
        while (($n = $stream.Read($buffer,0,$buffer.Length)) -gt 0) {
            Check-Cancel
            [void]$h.TransformBlock($buffer,0,$n,$buffer,0)
        }
        [void]$h.TransformFinalBlock([byte[]]@(),0,0)
        return ([BitConverter]::ToString($h.Hash)).Replace('-','')
    } finally { $stream.Dispose(); $h.Dispose() }
}
function Init-Identity {
# Native file identity distinguishes multiple names of the same data.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
[StructLayout(LayoutKind.Sequential)]
public struct UAFileInfo {
 public uint Attributes, CreationLow, CreationHigh, AccessLow, AccessHigh, WriteLow, WriteHigh;
 public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
}
public static class UAFileNative {
 [DllImport("kernel32.dll", SetLastError=true)]
 [return:MarshalAs(UnmanagedType.Bool)]
 public static extern bool GetFileInformationByHandle(SafeFileHandle h, out UAFileInfo info);
}
'@

}
function Identity([string]$p) {
    $stream = [IO.File]::Open((Regular $p),'Open','Read','Read')
    try {
        $info = New-Object UAFileInfo
        if (-not [UAFileNative]::GetFileInformationByHandle($stream.SafeFileHandle,[ref]$info)) { throw "Cannot identify file: $p" }
        return [pscustomobject]@{ key=('{0:X8}:{1:X8}{2:X8}' -f $info.Volume,$info.IndexHigh,$info.IndexLow); links=$info.Links }
    } finally { $stream.Dispose() }
}
function Copy-Bytes($inputStream,$outputStream,[long]$length,$hash) {
    $buffer = New-Object byte[] (1024*1024)
    while ($length -gt 0) {
        Check-Cancel
        $n = $inputStream.Read($buffer,0,[int][Math]::Min($length,$buffer.Length))
        if ($n -le 0) { throw 'Unexpected end of file.' }
        $outputStream.Write($buffer,0,$n)
        if ($hash) { [void]$hash.TransformBlock($buffer,0,$n,$buffer,0) }
        $length -= $n
    }
}
function Finish-Hash($hash) {
    [void]$hash.TransformFinalBlock([byte[]]@(),0,0)
    return ([BitConverter]::ToString($hash.Hash)).Replace('-','')
}
function Write-Result($data) {
    [IO.File]::WriteAllText((Join-Path $WorkDir 'response.json'),(ConvertTo-Json -InputObject $data -Depth 12 -Compress),$utf8)
}
try {
    $r = Get-Content -LiteralPath (Join-Path $WorkDir 'request.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $paths = @($r.paths | ForEach-Object { Plain ([string]$_) } | Select-Object -Unique)
    if (-not $paths.Count) { throw 'No selection.' }
    $result = @{report=''; candidates=@()}
    switch ($r.op) {
        'hash' {
            if ($r.algorithm -notin @('MD5','SHA1','SHA256','SHA512')) { throw 'Invalid algorithm.' }
            $expected = ([string]$r.expected).Trim()
            if ($expected -and ($paths.Count -ne 1 -or $expected -notmatch '^[0-9a-fA-F]+$')) { throw 'Verification requires one file and a hexadecimal checksum.' }
            foreach ($p in $paths) {
                Progress-Text "Hashing $p"
                $digest = Hash-File $p $r.algorithm
                if ($expected -and $expected.Length -ne $digest.Length) { throw 'Expected checksum length does not match the selected algorithm.' }
                $report.Add("$($r.algorithm) $digest  $p")
                if ($expected) { $report.Add($(if ($digest -eq $expected) {'MATCH'} else {'MISMATCH'})) }
            }
        }
        'sizes' {
            $rootResults = New-Object 'System.Collections.Generic.List[object]'
            foreach ($root in $paths) {
                $root = Folder $root
                $buckets = @{}
                $direct = @{name='Files in this folder';path=$root;kind='files';bytes=[long]0;files=[long]0;skipped=0}
                [long]$count = 0; [long]$total = 0
                $skippedEntries = New-Object 'System.Collections.Generic.List[object]'
                $largest = New-Object 'System.Collections.Generic.List[object]'
                Walk @($root) $skippedEntries | ForEach-Object {
                    if ($_.FullName -ne $root) {
                        $relative = $_.FullName.Substring($root.Length+1)
                        $firstName = $relative.Split('\')[0]
                        $hasParent = $relative.Contains('\')
                        if ($hasParent -or $_.PSIsContainer) {
                            if (-not $buckets.ContainsKey($firstName)) {
                                $buckets[$firstName] = @{name=$firstName;path=(Join-Path $root $firstName);kind='folder';bytes=[long]0;files=[long]0;skipped=0}
                            }
                            $bucket = $buckets[$firstName]
                        } else { $bucket = $direct }
                        if (-not $_.PSIsContainer) {
                            $count++; $total += $_.Length
                            $bucket.bytes += $_.Length; $bucket.files++
                            $largest.Add([pscustomobject]@{name=$_.Name;path=$_.FullName;kind='file';bytes=$_.Length;files=1})
                            if ($largest.Count -gt 100) {
                                $top = @($largest | Sort-Object bytes -Descending | Select-Object -First 20)
                                $largest.Clear(); foreach ($entry in $top) { $largest.Add($entry) }
                            }
                            if ($count % 100 -eq 0) { Progress-Text "Scanned $count files: $root" }
                        }
                    }
                }
                $skipped = $skippedEntries.Count
                $unreadable = @($skippedEntries | Where-Object { $_.reason -eq 'unreadable' }).Count
                foreach ($skip in $skippedEntries) {
                    if ($skip.path -eq $root) { continue }
                    $relative = $skip.path.Substring($root.Length+1)
                    $firstName = $relative.Split('\')[0]
                    if ($buckets.ContainsKey($firstName)) { $buckets[$firstName].skipped++ }
                    elseif ($relative.Contains('\')) {
                        $buckets[$firstName] = @{name=$firstName;path=(Join-Path $root $firstName);kind='folder';bytes=[long]0;files=[long]0;skipped=1}
                    } else {
                        # A top-level entry that cannot be read has unknown size
                        # and type. Never represent it as an empty folder.
                        $buckets[$firstName] = @{name=$firstName;path=$skip.path;kind='skipped';bytes=[long]0;files=[long]0;skipped=1}
                    }
                }
                $rows = @($buckets.Values)
                if ($direct.files -gt 0) { $rows += $direct }
                $rows = @($rows | Sort-Object @{Expression={$_.bytes};Descending=$true}, @{Expression={$_.name};Descending=$false})
                $topFiles = @($largest | Sort-Object bytes -Descending | Select-Object -First 20)
                $rootResults.Add(@{root=$root;bytes=$total;files=$count;skipped=$skipped;unreadable=$unreadable;rows=$rows;largest=$topFiles})
                $report.Add("$root : $total scanned logical bytes; $count scanned files (hard-link names counted separately); skipped entries: $skipped, unreadable: $unreadable")
                if ($skipped -gt 0) { $report.Add("Partial totals: percentages are relative to scanned bytes only. Unknown sizes are excluded.") }
                foreach ($entry in $rows) {
                    if ($entry.kind -eq 'skipped') { $report.Add("  Unknown size: $($entry.name)") }
                    else { $report.Add(('  {0:N0} scanned bytes  {1,8} files  {2} (skipped: {3})' -f $entry.bytes,$entry.files,$entry.name,$entry.skipped)) }
                }
                $report.Add('Largest files:')
                foreach ($entry in $topFiles) { $report.Add(('  {0:N0} bytes  {1}' -f $entry.bytes,$entry.path)) }
            }
            $result.sizeRoots = @($rootResults.ToArray())
        }
        'empty' {
            $roots = @($paths | ForEach-Object { Folder $_ })
            $dirs = @(Walk $roots | Where-Object PSIsContainer | Sort-Object { $_.FullName.Length } -Descending)
            $empty = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
            foreach ($d in $dirs) {
                Check-Cancel
                $p = $d.FullName
                if ($roots -contains $p) { continue }
                $eligible = $true
                foreach ($child in [IO.Directory]::EnumerateFileSystemEntries((Folder $p))) {
                    if (-not $empty.Contains($child)) { $eligible = $false; break }
                }
                if ($eligible) { [void]$empty.Add($p); $result.candidates += $p; $report.Add($p) }
            }
            $report.Insert(0,"$($result.candidates.Count) empty / empty-after-child-removal folders. Selected roots are retained.")
        }
        'empty-remove' {
            $roots = @($paths | ForEach-Object { Folder $_ })
            foreach ($candidate in @($r.candidates | Sort-Object Length -Descending)) {
                Check-Cancel
                try {
                    $p = Folder $candidate
                    if ($roots -contains $p -or -not @($roots | Where-Object { $p.StartsWith($_+'\',[StringComparison]::OrdinalIgnoreCase) }).Count) { throw 'Outside selected roots or selected root itself.' }
                    [IO.Directory]::Delete($p,$false)
                    $report.Add("Removed: $p")
                } catch { $report.Add("Skipped: $candidate -- $($_.Exception.Message)") }
            }
        }
        'duplicates' {
            Init-Identity
            $files = @(Walk $paths | Where-Object { -not $_.PSIsContainer })
            [long]$recoverable = 0
            $duplicateGroups = New-Object 'System.Collections.Generic.List[object]'
            foreach ($sizeGroup in ($files | Group-Object Length | Where-Object Count -gt 1)) {
                $byHash = @{}
                foreach ($file in $sizeGroup.Group) {
                    Check-Cancel
                    Progress-Text "Checking $($file.FullName)"
                    $before = Identity $file.FullName
                    $file.Refresh()
                    if ($file.Length -ne [long]$sizeGroup.Name) { throw "File size changed: $($file.FullName)" }
                    $stamp = $file.LastWriteTimeUtc
                    $digest = Hash-File $file.FullName
                    $after = Identity $file.FullName
                    $file.Refresh()
                    if ($file.LastWriteTimeUtc -ne $stamp -or $file.Length -ne [long]$sizeGroup.Name) { throw "File changed during hashing: $($file.FullName)" }
                    if ($before.key -ne $after.key -or $before.links -ne $after.links) { throw "File identity changed: $($file.FullName)" }
                    if (-not $byHash.ContainsKey($digest)) { $byHash[$digest] = @() }
                    $byHash[$digest] += [pscustomobject]@{ path=$file.FullName; id=$after.key; links=$after.links; bytes=$file.Length;modified=$file.LastWriteTimeUtc.ToString('o') }
                }
                foreach ($digest in $byHash.Keys) {
                    $group = @($byHash[$digest])
                    if ($group.Count -lt 2) { continue }
                    $identities = @($group | Group-Object id)
                    if ($identities.Count -eq 1) {
                        $report.Add("Hard-link aliases only (no independent duplicate):")
                    } else {
                        $report.Add("SHA256 $digest -- $($identities.Count) independent file identities")
                        $single = @($identities | Where-Object { $_.Group[0].links -eq 1 }).Count
                        $removable = if ($single -eq $identities.Count) { $single-1 } else { $single }
                        $recoverable += [long]$group[0].bytes * $removable
                    }
                    $duplicateGroups.Add(@{hash=$digest;entries=@($group);identities=$identities.Count})
                    foreach ($entry in $group) { $report.Add("  $($entry.path) [hard-link names: $($entry.links)]") }
                }
            }
            $result.duplicateGroups = @($duplicateGroups.ToArray())
            $result.partialCompare = ($report | Where-Object { $_ -like 'Skipped reparse point:*' } | Measure-Object).Count -gt 0
            $result.recoverable = $recoverable
            $report.Insert(0,"Estimated recoverable logical bytes from single-link copies: $recoverable. Scan only; nothing deleted.")
        }
        'compare' {
            if ($paths.Count -ne 2) { throw 'Choose two distinct folders.' }
            $left = Folder $paths[0]; $right = Folder $paths[1]
            if ($left.StartsWith($right+'\',[StringComparison]::OrdinalIgnoreCase) -or $right.StartsWith($left+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Choose non-overlapping folders.' }
            $sides = @()
            foreach ($root in @($left,$right)) {
                $index = @{}
                Walk @($root) | ForEach-Object {
                    if (-not $_.PSIsContainer) {
                        $index[$_.FullName.Substring($root.Length+1)] = $_
                    }
                }
                $sides += ,$index
            }
            $keys = @(@($sides[0].Keys) + @($sides[1].Keys) | Sort-Object -Unique)
            $rows = New-Object 'System.Collections.Generic.List[object]'
            foreach ($rel in $keys) {
                Check-Cancel
                $l = $sides[0][$rel]; $rr = $sides[1][$rel]
                if ($rows.Count % 50 -eq 0) { Progress-Text "Comparing $rel" }
                if ($null -eq $l) { $state = 'Right only' }
                elseif ($null -eq $rr) { $state = 'Left only' }
                elseif ($l.Length -ne $rr.Length) { $state = 'Different size' }
                elseif ($r.hashCompare) {
                    $state = if ((Hash-File $l.FullName) -eq (Hash-File $rr.FullName)) {'Identical content'} else {'Different content'}
                } elseif ($l.LastWriteTimeUtc -eq $rr.LastWriteTimeUtc) { $state = 'Same size/time' }
                else { $state = 'Different timestamp' }
                $rows.Add(@{name=$rel;status=$state;left=$(if ($l) {$l.FullName} else {''});right=$(if ($rr) {$rr.FullName} else {''});leftBytes=$(if ($l) {$l.Length} else {-1});rightBytes=$(if ($rr) {$rr.Length} else {-1})})
                $report.Add("$state : $rel")
            }
            $result.compareRows = @($rows.ToArray())
            $result.partialCompare = ($report | Where-Object { $_ -like 'Skipped reparse point:*' } | Measure-Object).Count -gt 0
            $report.Insert(0,("Left: $left" + [Environment]::NewLine + "Right: $right" + [Environment]::NewLine + 'File comparison only. Linked entries are skipped; see report. No changes made.'))
        }
        'select' {
            $pattern = [string]$r.pattern
            if (-not $pattern) { $pattern = if ($r.regex) { '.*' } else { '*' } }
            $regexMode = [bool]$r.regex
            if ($regexMode) {
                $match = [regex]::new($pattern,[Text.RegularExpressions.RegexOptions]::IgnoreCase,[TimeSpan]::FromMilliseconds(250))
            } else {
                $match = [System.Management.Automation.WildcardPattern]::new($pattern, [System.Management.Automation.WildcardOptions]::IgnoreCase)
            }
            $attrFlag = [string]$r.attribute
            if ($attrFlag -notin @('','Hidden','ReadOnly','System','Archive')) { throw 'Invalid attribute filter.' }
            $attrMask = if ($attrFlag) { [IO.FileAttributes][Enum]::Parse([IO.FileAttributes],$attrFlag) } else { 0 }
            $min = [long]$r.minBytes
            $max = [long]$r.maxBytes
            $days = [int]$r.olderDays
            if ($min -lt 0 -or $max -lt 0 -or ($max -gt 0 -and $max -lt $min) -or $days -lt 0) { throw 'Invalid filters.' }
            $cutoff = if ($days -gt 0) { [DateTime]::UtcNow.AddDays(-$days) } else { [DateTime]::MaxValue }
            $rows = New-Object 'System.Collections.Generic.List[object]'
            Walk $paths | ForEach-Object {
                if (-not $_.PSIsContainer -and $match.IsMatch($_.Name) -and $_.Length -ge $min -and ($max -eq 0 -or $_.Length -le $max) -and $_.LastWriteTimeUtc -le $cutoff -and (-not $attrMask -or ($_.Attributes -band $attrMask))) {
                    $rows.Add(@{path=$_.FullName;bytes=$_.Length;modified=$_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss');attributes=[string]$_.Attributes})
                }
            }
            $result.selectionRows = @($rows.ToArray())
            $result.partialCompare = ($report | Where-Object { $_ -like 'Skipped reparse point:*' } | Measure-Object).Count -gt 0
            $report.Add("$($rows.Count) matches; read-only selection.")
            foreach ($entry in $rows) { $report.Add($entry.path) }
        }
        'duplicate-recycle' {
            Init-Identity
            Add-Type -AssemblyName Microsoft.VisualBasic
            $sets = @($r.groups)
            foreach ($set in $sets) {
                Check-Cancel
                $keeper = Regular $set.keep.path
                $keeperIdentity = Identity $keeper
                if ($keeperIdentity.key -ne $set.keep.id -or (Hash-File $keeper) -ne $set.hash) { throw "Keeper changed: $keeper" }
                foreach ($entry in @($set.remove)) {
                    Check-Cancel
                    $candidate = Regular $entry.path
                    if ($candidate -eq $keeper -or -not @($paths | Where-Object { $candidate -eq $_ -or $candidate.StartsWith($_+'\',[StringComparison]::OrdinalIgnoreCase) }).Count) { throw "Unsafe candidate: $candidate" }
                    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($candidate))
                    if ($drive.DriveType -ne [IO.DriveType]::Fixed) { throw "Recycle is restricted to fixed local drives: $candidate" }
                    $current = Identity $candidate
                    if ($current.key -ne $entry.id -or $current.key -eq $keeperIdentity.key -or $current.links -ne 1 -or (Hash-File $candidate) -ne $set.hash) { throw "Candidate changed or is hard-linked: $candidate" }
                    if ((Identity $keeper).key -ne $keeperIdentity.key -or (Hash-File $keeper) -ne $set.hash) { throw "Keeper changed: $keeper" }
                    if ((Identity $candidate).key -ne $current.key -or (Identity $candidate).links -ne 1) { throw "Candidate changed: $candidate" }
                    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($candidate,[Microsoft.VisualBasic.FileIO.UIOption]::AllDialogs,[Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin,[Microsoft.VisualBasic.FileIO.UICancelOption]::ThrowException)
                    $report.Add("Recycled: $candidate")
                }
            }
        }
        'structure' {
            if ($paths.Count -ne 1) { throw 'Choose one source folder.' }
            $root = Folder $paths[0]
            $dirs = New-Object 'System.Collections.Generic.List[string]'
            Walk @($root) | ForEach-Object {
                if ($_.PSIsContainer -and $_.FullName -ne $root) {
                    $dirs.Add($_.FullName.Substring($root.Length+1))
                    if ($dirs.Count -gt 20000) { throw 'Folder template limit is 20000 directories.' }
                }
            }
            if ($report.Count) { throw 'Linked entries were skipped. Cannot create a complete folder template from this tree.' }
            $result.structure = @($dirs.ToArray() | Sort-Object)
            $result.structureName = [IO.Path]::GetFileName($root)
            $report.Add("$($dirs.Count) subdirectories. Files are not included.")
            foreach ($dir in $result.structure) { $report.Add($dir) }
        }
        'structure-create' {
            if ($paths.Count -ne 1) { throw 'Choose one destination parent.' }
            $parent = Folder $paths[0]
            $name = [string]$r.name
            function Valid-Leaf([string]$leaf) {
                return ($leaf -and $leaf -notin @('.','..') -and $leaf -notmatch '[\\/:*?<>|"\x00-\x1f]' -and $leaf.TrimEnd(' ','.') -eq $leaf -and $leaf -notmatch '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)')
            }
            if (-not (Valid-Leaf $name)) { throw 'Invalid output folder name.' }
            $dirs = @($r.structure)
            if ($dirs.Count -gt 20000) { throw 'Folder template limit is 20000 directories.' }
            $output = Join-Path $parent $name
            if (Test-Path -LiteralPath $output) { throw "Destination already exists: $output" }
            $validated = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
            foreach ($dir in $dirs) {
                Check-Cancel
                if ($dir -isnot [string] -or -not $dir) { throw 'Invalid relative path.' }
                foreach ($leaf in $dir.Split('\')) {
                    if (-not (Valid-Leaf $leaf)) { throw "Invalid template path: $dir" }
                }
                [void]$validated.Add($dir)
            }
            $stage = Join-Path $parent ('.UA-folder-template-'+[Guid]::NewGuid().ToString('N'))
            [void][IO.Directory]::CreateDirectory($stage)
            $report.Add("Staging folder: $stage")
            foreach ($dir in $validated) {
                Check-Cancel
                [void](Folder $stage)
                $target = [IO.Path]::GetFullPath((Join-Path $stage $dir))
                if (-not $target.StartsWith($stage+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Template path escaped staging directory.' }
                [void][IO.Directory]::CreateDirectory($target)
            }
            Check-Cancel
            [void](Folder $stage)
            [void](Folder $parent)
            [IO.Directory]::Move($stage,$output)
            $report.Add("Created folder structure: $output ($($validated.Count) subdirectories). No files copied.")
        }
        'split' {
            if ($paths.Count -ne 1) { throw 'Choose one file to split.' }
            $source = Regular $paths[0]
            $parent = Folder $r.destination
            $partSize = [long]$r.partBytes
            $stream = [IO.File]::Open($source,'Open','Read','Read')
            $hash = [Security.Cryptography.SHA256]::Create()
            try {
                if ($r.partCount -gt 0) { $partSize = [long][Math]::Ceiling($stream.Length / [double]$r.partCount) }
                if ($partSize -le 0 -or $stream.Length -le 0 -or [Math]::Ceiling($stream.Length/[double]$partSize) -gt 10000) { throw 'Choose a nonempty file and a size yielding 1–10000 parts.' }
                $outDir = Join-Path $parent ('UA-split-'+[Guid]::NewGuid().ToString('N'))
                [void][IO.Directory]::CreateDirectory($outDir)
                $parts = @(); $index = 0
                while ($stream.Position -lt $stream.Length) {
                    Check-Cancel
                    $index++
                    [void](Folder $outDir)
                    $partName = 'part-{0:D5}.bin' -f $index
                    $len = [Math]::Min($partSize,$stream.Length-$stream.Position)
                    Progress-Text "Writing part $index"
                    $out = [IO.File]::Open((Join-Path $outDir $partName),'CreateNew','Write','None')
                    try { Copy-Bytes $stream $out $len $hash } finally { $out.Dispose() }
                    $parts += @{name=$partName;bytes=$len}
                }
                $manifest = @{version=1;original=[IO.Path]::GetFileName($source);bytes=$stream.Length;sha256=(Finish-Hash $hash);parts=$parts}
                Check-Cancel
                [void](Folder $outDir)
                $manifestPath = Join-Path $outDir 'manifest.json'
                $out = [IO.File]::Open($manifestPath,'CreateNew','Write','None')
                try { $data = $utf8.GetBytes((ConvertTo-Json -InputObject $manifest -Depth 5)); $out.Write($data,0,$data.Length) } finally { $out.Dispose() }
                $report.Add("Created $index parts and manifest: $manifestPath")
                $report.Add("SHA256: $($manifest.sha256)")
            } finally { $hash.Dispose(); $stream.Dispose() }
        }
        'join' {
            if ($paths.Count -ne 1) { throw 'Select one split manifest.' }
            $manifestPath = Regular $paths[0]
            if ((Get-Item -LiteralPath $manifestPath).Length -gt 4MB) { throw 'Manifest too large.' }
            $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $parent = Folder ([IO.Path]::GetDirectoryName($manifestPath))
            $dest = Folder $r.destination
            $name = [string]$manifest.original
            if ($manifest.version -ne 1 -or $name -in @('','.','..') -or $name -match '[\\/:*?<>|"\x00-\x1f]' -or $name.TrimEnd(' ','.') -ne $name -or $name -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)' -or $manifest.sha256 -notmatch '^[0-9a-fA-F]{64}$') { throw 'Invalid split manifest.' }
            $parts = @($manifest.parts)
            if ($parts.Count -lt 1 -or $parts.Count -gt 10000) { throw 'Invalid part count.' }
            $output = Join-Path $dest $name
            if (Test-Path -LiteralPath $output) { throw "Output already exists: $output" }
            $stage = Join-Path $dest ('.UA-join-'+[Guid]::NewGuid().ToString('N')+'.partial')
            $hash = [Security.Cryptography.SHA256]::Create()
            $out = [IO.File]::Open($stage,'CreateNew','Write','None')
            try {
                for ($i=0;$i -lt $parts.Count;$i++) {
                    Check-Cancel
                    $part = $parts[$i]
                    if ($part.name -cne ('part-{0:D5}.bin' -f ($i+1)) -or [long]$part.bytes -le 0) { throw 'Invalid part record.' }
                    $inputStream = [IO.File]::Open((Regular (Join-Path $parent $part.name)),'Open','Read','Read')
                    try {
                        if ($inputStream.Length -ne [long]$part.bytes) { throw 'Part length mismatch.' }
                        Progress-Text "Joining part $($i+1) of $($parts.Count)"
                        Copy-Bytes $inputStream $out $inputStream.Length $hash
                    } finally { $inputStream.Dispose() }
                }
                if ($out.Length -ne [long]$manifest.bytes -or (Finish-Hash $hash) -ne $manifest.sha256) { throw "Integrity check failed. Partial output retained: $stage" }
            } finally { $out.Dispose(); $hash.Dispose() }
            Check-Cancel
            [void](Folder $dest)
            [IO.File]::Move($stage,$output)
            $report.Add("Joined and SHA256 verified: $output")
        }
        default { throw 'Unsupported file utility operation.' }
    }
    $result.report = $report -join [Environment]::NewLine
    Write-Result $result
} catch {
    [IO.File]::WriteAllText((Join-Path $WorkDir 'error.txt'),($_.Exception.Message + [Environment]::NewLine + ($report -join [Environment]::NewLine)),$utf8)
    exit 1
}
