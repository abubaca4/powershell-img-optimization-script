param(
    [Parameter(Mandatory=$true, Position=0)][string]$InputPath,
    [Parameter(Position=1)][string]$OutputPath,
    [int]$j,
    [switch]$AsciiTempMode = $true,
    [switch]$VerboseOutput,
    [switch]$InPlace,
    [switch]$PreserveTimestamps
)

$ScriptDir = $PSScriptRoot
$CoreScript = Join-Path $ScriptDir "Core-Optimizer.ps1"
$Tool = Join-Path $ScriptDir "ect\ect.exe"

$ArgsTemplate = "-9 -gzip --disable-png --disable-jpg -quiet {src}"

& $CoreScript -InputPath $InputPath -OutputPath $OutputPath `
              -ToolPath $Tool `
              -ArgumentSets @($ArgsTemplate) `
              -Extensions @("*.gz", "*.gzip", "*.tgz", "*.svgz") `
              -ThrottleLimit $j `
              -AsciiTempMode:$AsciiTempMode `
              -VerboseOutput:$VerboseOutput `
              -InPlace:$InPlace `
              -PreserveTimestamps:$PreserveTimestamps
