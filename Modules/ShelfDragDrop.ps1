param([Parameter(Mandatory = $true)][string]$ListFile)
Add-Type -AssemblyName System.Windows.Forms
try {
    $paths = @(Get-Content -LiteralPath $ListFile -Encoding UTF8 | Where-Object { Test-Path -LiteralPath $_ })
    if ($paths.Count -eq 0) { exit 0 }
    $files = [System.Collections.Specialized.StringCollection]::new()
    $files.AddRange([string[]]$paths)
    $data = [System.Windows.Forms.DataObject]::new()
    $data.SetFileDropList($files)
    $source = [System.Windows.Forms.Form]::new()
    $source.ShowInTaskbar = $false
    $source.Opacity = 0
    $source.Size = [System.Drawing.Size]::new(1, 1)
    $source.CreateControl()
    [void]$source.DoDragDrop($data, ([System.Windows.Forms.DragDropEffects]::Copy -bor [System.Windows.Forms.DragDropEffects]::Move -bor [System.Windows.Forms.DragDropEffects]::Link))
    $source.Dispose()
}
finally { Remove-Item -LiteralPath $ListFile -Force -ErrorAction SilentlyContinue }
