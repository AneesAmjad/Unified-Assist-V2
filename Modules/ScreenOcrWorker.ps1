# Local Windows-native OCR; no network or clipboard.
param([Parameter(Mandatory=$true)][string]$WorkDir)
$ErrorActionPreference = 'Stop'
$inputPath = Join-Path $WorkDir 'capture.png'
$outputPath = Join-Path $WorkDir 'ocr.json'
$scaledPath = Join-Path $WorkDir 'scaled.png'
$stage = 'Initialize Windows OCR'
$stream = $softwareBitmap = $sourceImage = $scaledImage = $graphics = $null
try {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    Add-Type -AssemblyName System.Drawing
    $null = [Windows.Storage.StorageFile, Windows.Storage, ContentType=WindowsRuntime]
    $null = [Windows.Storage.FileAccessMode, Windows.Storage, ContentType=WindowsRuntime]
    $null = [Windows.Storage.Streams.IRandomAccessStream, Windows.Storage.Streams, ContentType=WindowsRuntime]
    $null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics.Imaging, ContentType=WindowsRuntime]
    $null = [Windows.Graphics.Imaging.SoftwareBitmap, Windows.Graphics.Imaging, ContentType=WindowsRuntime]
    $null = [Windows.Graphics.Imaging.BitmapPixelFormat, Windows.Graphics.Imaging, ContentType=WindowsRuntime]
    $null = [Windows.Graphics.Imaging.BitmapAlphaMode, Windows.Graphics.Imaging, ContentType=WindowsRuntime]
    $null = [Windows.Globalization.Language, Windows.Globalization, ContentType=WindowsRuntime]
    $null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType=WindowsRuntime]
    $null = [Windows.Media.Ocr.OcrResult, Windows.Foundation, ContentType=WindowsRuntime]
    $script:asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() |
        Where-Object {
            $_.Name -eq 'AsTask' -and $_.IsGenericMethodDefinition -and
            $_.GetParameters().Count -eq 1 -and
            $_.GetParameters()[0].ParameterType.Name -eq ('IAsyncOperation' + [char]96 + '1')
        } | Select-Object -First 1
    if ($null -eq $script:asTask) { throw 'WinRT async bridge unavailable.' }
    function Wait-OcrOperation($Operation, [Type]$ResultType) {
        $method = $script:asTask.MakeGenericMethod($ResultType)
        $task = $method.Invoke($null, (, $Operation))
        $task.Wait()
        return $task.Result
    }
    $stage = 'English OCR unavailable. Install English language features in Windows Settings.'
    $engine = $null
    foreach ($languageTag in @('en-US', 'en-GB')) {
        $language = [Windows.Globalization.Language]::new($languageTag)
        if ([Windows.Media.Ocr.OcrEngine]::IsLanguageSupported($language)) {
            $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($language)
            if ($null -ne $engine) { break }
        }
    }
    if ($null -eq $engine) { throw 'English OCR is not installed.' }
    $stage = 'Prepare screenshot for OCR'
    $sourceImage = [System.Drawing.Image]::FromFile($inputPath)
    $width = [int]$sourceImage.Width
    $height = [int]$sourceImage.Height
    $maxDimension = [double][Windows.Media.Ocr.OcrEngine]::MaxImageDimension
    # Improve small print while respecting native dimensions and pixel limits.
    $scale = [Math]::Min(2.0, [Math]::Min($maxDimension / [Math]::Max($width, $height),
        [Math]::Sqrt(10000000.0 / ([double]$width * $height))))
    $readPath = $inputPath
    if ($scale -lt 1.0 -or $scale -gt 1.05) {
        $newWidth = [Math]::Max(1, [int][Math]::Floor($width * $scale))
        $newHeight = [Math]::Max(1, [int][Math]::Floor($height * $scale))
        $scaledImage = [System.Drawing.Bitmap]::new($newWidth, $newHeight)
        $graphics = [System.Drawing.Graphics]::FromImage($scaledImage)
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.DrawImage($sourceImage, 0, 0, $newWidth, $newHeight)
        $graphics.Dispose()
        $graphics = $null
        $scaledImage.Save($scaledPath, [System.Drawing.Imaging.ImageFormat]::Png)
        $readPath = $scaledPath
    } else { $scale = 1.0 }
    $sourceImage.Dispose()
    $sourceImage = $null
    $stage = 'Read screenshot with Windows OCR'
    $file = Wait-OcrOperation ([Windows.Storage.StorageFile]::GetFileFromPathAsync($readPath)) ([Windows.Storage.StorageFile])
    $stream = Wait-OcrOperation ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
    $decoder = Wait-OcrOperation ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
    $softwareBitmap = Wait-OcrOperation ($decoder.GetSoftwareBitmapAsync(
        [Windows.Graphics.Imaging.BitmapPixelFormat]::Bgra8, [Windows.Graphics.Imaging.BitmapAlphaMode]::Ignore)) ([Windows.Graphics.Imaging.SoftwareBitmap])
    $ocrResult = Wait-OcrOperation ($engine.RecognizeAsync($softwareBitmap)) ([Windows.Media.Ocr.OcrResult])
    $lines = @(
        foreach ($ocrLine in $ocrResult.Lines) {
            $words = @(
                foreach ($ocrWord in $ocrLine.Words) {
                    $rect = $ocrWord.BoundingRect
                    [ordered]@{ text = [string]$ocrWord.Text; x = [double]$rect.X; y = [double]$rect.Y
                        w = [double]$rect.Width; h = [double]$rect.Height }
                }
            )
            [ordered]@{ text = [string]$ocrLine.Text; words = $words }
        }
    )
    $response = [ordered]@{
        ok = $true; language = [string]$engine.RecognizerLanguage.LanguageTag
        scale = $scale; angle = $ocrResult.TextAngle; lines = $lines
    }
    [IO.File]::WriteAllText($outputPath, ($response | ConvertTo-Json -Depth 7 -Compress), [Text.UTF8Encoding]::new($false))
} catch {
    # No captured text or raw exception details in diagnostics.
    [IO.File]::WriteAllText($outputPath, ((@{ ok = $false; error = $stage }) | ConvertTo-Json -Compress), [Text.UTF8Encoding]::new($false))
    exit 1
} finally {
    if ($null -ne $graphics) { $graphics.Dispose() }
    if ($null -ne $sourceImage) { $sourceImage.Dispose() }
    if ($null -ne $scaledImage) { $scaledImage.Dispose() }
    if ($null -ne $softwareBitmap) { $softwareBitmap.Dispose() }
    if ($null -ne $stream) { $stream.Dispose() }
}
