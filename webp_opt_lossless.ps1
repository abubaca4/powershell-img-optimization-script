<#
.SYNOPSIS
    Повторно сжимает статические WebP без потерь.
.DESCRIPTION
    Пропускает анимацию и изображения с потерями. cwebp удаляет EXIF, ICC и XMP.
.PARAMETER Exact
    Сохраняет RGB-значения полностью прозрачных пикселей.
.EXAMPLE
    .\webp_opt_lossless.ps1 -InputPath "D:\Images" -OutputPath "D:\Optimized" -Exact
#>
param(
    [Parameter(Mandatory=$true, Position=0)][string]$InputPath,
    [Parameter(Position=1)][string]$OutputPath,
    [int]$j,
    [switch]$AsciiTempMode,
    [switch]$VerboseOutput,
    [switch]$InPlace,
    [switch]$PreserveTimestamps,
    [switch]$Exact
)

$CoreScript = Join-Path $PSScriptRoot 'Core-Optimizer.ps1'
$Tool = Join-Path $PSScriptRoot 'webp\cwebp.exe'
$ArgsTemplate = '-lossless -q 100 -m 6'
if ($Exact) { $ArgsTemplate += ' -exact' }
$ArgsTemplate += ' -quiet -o {dest} {src}'

$ResolvedInput = (Resolve-Path -LiteralPath $InputPath -ErrorAction Stop).ProviderPath
& $CoreScript -InputPath $ResolvedInput -OutputPath $OutputPath `
              -ToolPath $Tool `
              -ArgumentSets @($ArgsTemplate) `
              -Extensions @('*.webp') `
              -PreProcessorPath (Join-Path $PSScriptRoot 'Test-WebPLossless.ps1') `
              -ThrottleLimit $j `
              -AsciiTempMode:$AsciiTempMode `
              -VerboseOutput:$VerboseOutput `
              -InPlace:$InPlace `
              -PreserveTimestamps:$PreserveTimestamps
