param(
    [Parameter(Mandatory=$true, Position=0)][string]$InputPath,
    [Parameter(Position=1)][string]$OutputPath,
    [Parameter(Mandatory=$true)][string]$ToolPath,
    [Parameter(Mandatory=$true)][string[]]$ArgumentSets,
    [Parameter(Mandatory=$true)][string[]]$Extensions,
    [string]$OutputExtension,
    [string]$ValidatorPath,
    [string]$ValidatorArgs = '{src} {dest}',
    [int]$ThrottleLimit = 0,
    [switch]$AsciiTempMode,
    [switch]$VerboseOutput,
    [switch]$InPlace,
    [switch]$PreserveTimestamps,
    [string]$PreProcessorPath,
    [string]$PreProcessorArgs = '{src}'
)

# --- 1. Localization & Formatting ---
$SystemLanguage = (Get-Culture).TwoLetterISOLanguageName
$Messages = @{
    "Start" = @{ "ru" = "НАЧАЛО: {0}"; "en" = "START: {0}" }
    "SizeHeader" = @{ "ru" = "Размер в байтах:"; "en" = "Size in bytes:" }
    "SizeRowHeader" = @{ "ru" = "исх.    сейчас  % от исх.    имя и пути (секунд обработки)"; "en" = "orig.   current % of orig.   name and path (processing seconds)" }
    "NotCompressed" = @{ "ru" = "не сжался"; "en" = "not compressed" }
    "ErrorProcessing" = @{ "ru" = "ошибка"; "en" = "error" }
    "ValidationFailed" = @{ "ru" = "ошибка валидации"; "en" = "validation failed" }
    "Skipped" = @{ "ru" = "пропущен"; "en" = "skipped" }
    "NoFilesCompressed" = @{ "ru" = "Оптимизация не выполнена: ни один файл не был сжат."; "en" = "Optimization not performed: no files were compressed." }
    "End" = @{ "ru" = "КОНЕЦ: {0}"; "en" = "END: {0}" }
    "ReplacePrompt" = @{ "ru" = "Заменить оригинальные файлы? (Y/N)"; "en" = "Replace original files? (Y/N)" }
    "DoneReplaced" = @{ "ru" = "Готово. Оригиналы заменены."; "en" = "Done. Originals replaced." }
    "DoneSaved" = @{ "ru" = "Готово. Сохранено в {0}"; "en" = "Done. Saved to {0}" }
    "DoneInPlace" = @{ "ru" = "Готово. Файлы успешно заменены на месте."; "en" = "Done. Files replaced in-place." }
    "FilesProcessed" = @{ "ru" = "Файлов обработано: {0}/{1}"; "en" = "Files processed: {0}/{1}" }
    "InputSize" = @{ "ru" = "Входной размер: {0}"; "en" = "Input size: {0}" }
    "OutputSize" = @{ "ru" = "Выходной размер: {0}"; "en" = "Output size: {0}" }
    "TotalSaved" = @{ "ru" = "Всего сохранено: {0} ({1}%)"; "en" = "Total saved: {0} ({1}%)" }
    "Unoptimized" = @{ "ru" = "({0} файлов не могут быть оптимизированы)"; "en" = "({0} files could not be optimized further)" }
}

function Get-Msg {
    param($Key, $FmtArgs)
    $t = $Messages[$Key][$SystemLanguage]
    if (-not $t) { $t = $Messages[$Key]["en"] }
    if ($null -ne $FmtArgs) { return $t -f $FmtArgs }
    return $t
}

function Format-Size {
    param([long]$Bytes, [switch]$Short)
    if ($Bytes -eq 0) { return $Short ? "0 bytes" : "0 bytes (0 bytes)" }

    $Unit = "bytes"
    $Val = $Bytes

    if ($Bytes -ge 1GB) { $Val = [math]::Round($Bytes / 1GB, 2); $Unit = "GiB" }
    elseif ($Bytes -ge 1MB) { $Val = [math]::Round($Bytes / 1MB, 2); $Unit = "MiB" }
    elseif ($Bytes -ge 1KB) { $Val = [math]::Round($Bytes / 1KB, 2); $Unit = "KiB" }

    if ($Short -or $Unit -eq "bytes") {
        return "$Val $Unit"
    } else {
        return "$Val $Unit ($Bytes bytes)"
    }
}

# --- 2. Input validation ---
if (-not $InputPath) { Write-Error "Input Path Missing"; exit 1 }
if (-not (Test-Path -LiteralPath $InputPath)) { Write-Error "Input Path not found: $InputPath"; exit 1 }

if (-not $OutputPath) {
    $OutputPath = $InputPath
    if ($InPlace) {
        $ConfirmReplace = $false
        $ImmediateReplace = $true
    } else {
        $ConfirmReplace = $true
        $ImmediateReplace = $false
    }
} else {
    if (-not (Test-Path -LiteralPath $OutputPath)) { New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null }
    # Игнорируем флаг InPlace, так как указана выходная папка
    $ConfirmReplace = $false
    $ImmediateReplace = $false
}

if (-not (Test-Path -LiteralPath $ToolPath)) { Write-Error "Tool not found: $ToolPath"; exit 1 }
if ($PreProcessorPath) { $PreProcessorPath = (Resolve-Path -LiteralPath $PreProcessorPath -ErrorAction Stop).ProviderPath }
if ($ValidatorPath) { $ValidatorPath = (Resolve-Path -LiteralPath $ValidatorPath -ErrorAction Stop).ProviderPath }

# --- 3. Collecting files ---
Write-Host (Get-Msg "Start" (Get-Date))

$Files = Get-ChildItem -LiteralPath $InputPath -Include $Extensions -Recurse -File
$TotalFiles = $Files.Count

if ($TotalFiles -eq 0) {
    Write-Host (Get-Msg "NoFilesCompressed")
    Write-Host (Get-Msg "End" (Get-Date))
    exit 0
}

if ($VerboseOutput) {
    Write-Host (Get-Msg "SizeHeader")
    Write-Host (Get-Msg "SizeRowHeader")
}

# --- 4. Parallel processing ---
if ($ThrottleLimit -le 0) {
    $ProcessorCores = (Get-CimInstance Win32_Processor).NumberOfCores
    $ThrottleLimit = if ($ProcessorCores) { [math]::Max(1, $ProcessorCores) } else { 2 }
}

$AsciiTempDir = $null
if ($AsciiTempMode) {
    $RandomSuffix = [System.IO.Path]::GetRandomFileName()
    $AsciiTempDir = Join-Path $env:TEMP ("imgopt_ascii_temp_" + $RandomSuffix)

    if (-not (Test-Path -LiteralPath $AsciiTempDir)) {
        New-Item -ItemType Directory -Path $AsciiTempDir -Force | Out-Null
    }
}

$Script:ProcessedCount = 0

$Results = $Files | ForEach-Object -Parallel {
    $File = $_
    $ToolPath = $using:ToolPath
    $ArgSets = $using:ArgumentSets
    $OutDirRoot = $using:OutputPath
    $InDirRoot = $using:InputPath
    $ReplaceMode = $using:ConfirmReplace
    $ImmediateReplace = $using:ImmediateReplace
    $OutExt = $using:OutputExtension
    $ValPath = $using:ValidatorPath
    $ValArgs = $using:ValidatorArgs
    $AsciiTempMode = $using:AsciiTempMode
    $AsciiTempDir = $using:AsciiTempDir
    $UseTimestamps = $using:PreserveTimestamps
    $PrePath = $using:PreProcessorPath
    $PreArgs = $using:PreProcessorArgs

    $Messages = $using:Messages
    $Lang = $using:SystemLanguage
    function Get-MsgPar {
        param($Key, $FmtArgs)
        $t = $Messages[$Key][$Lang]
        if (-not $t) { $t = $Messages[$Key]["en"] }
        if ($FmtArgs) { return $t -f $FmtArgs }
        return $t
    }

    function Run-ProcessSafe {
        param($Exe, $Arguments)
        $pInfo = New-Object System.Diagnostics.ProcessStartInfo
        $pInfo.FileName = $Exe
        $pInfo.Arguments = $Arguments
        $pInfo.UseShellExecute = $false
        $pInfo.CreateNoWindow = $true
        $pInfo.RedirectStandardOutput = $true
        $pInfo.RedirectStandardError = $true

        $p = New-Object System.Diagnostics.Process
        $p.StartInfo = $pInfo
        try {
            $p.Start() | Out-Null
            $stdOutTask = $p.StandardOutput.ReadToEndAsync()
            $stdErrTask = $p.StandardError.ReadToEndAsync()
            $p.WaitForExit()
            $null = $stdOutTask.Result
            $null = $stdErrTask.Result
            return $p.ExitCode
        } finally {
            if ($p) { $p.Dispose() }
        }
    }

    function Invoke-FileHook {
        param([string]$Path, [string]$Template, [string]$Source, [string]$Destination)
        $ErrorActionPreference = 'Stop'
        if ([IO.Path]::GetExtension($Path) -eq '.ps1') {
            # Split the template before substituting paths. Never evaluate file names as code.
            $Parameters = @(
                foreach ($Token in [regex]::Matches($Template, '"[^"]*"|\S+')) {
                    $Token.Value.Trim('"').Replace('{src}', $Source).Replace('{dest}', $Destination)
                }
            )
            $Result = & $Path @Parameters
            if ($Result -isnot [bool]) { throw "$Path must return one Boolean value" }
            return $Result
        }
        $Arguments = $Template.Replace('{src}', ('"' + $Source + '"')).Replace('{dest}', ('"' + $Destination + '"'))
        return (Run-ProcessSafe -Exe $Path -Arguments $Arguments) -eq 0
    }

    $StartTime = Get-Date
    $OriginalSize = $File.Length
    $OrigLastWriteTime = $File.LastWriteTime
    $OrigCreationTime  = $File.CreationTime

    $NewName = $File.Name
    if ($OutExt) { $NewName = $File.BaseName + $OutExt }

    if ($ReplaceMode) {
        $FinalOutputFile = Join-Path $File.DirectoryName ($File.BaseName + ".opti" + [System.IO.Path]::GetExtension($NewName))
    } elseif ($ImmediateReplace) {
        $FinalOutputFile = Join-Path $File.DirectoryName $NewName
    } else {
        $RelPath = $File.DirectoryName.Substring($InDirRoot.Length).TrimStart('\', '/')
        $TargetDir = Join-Path $OutDirRoot $RelPath
        if (-not (Test-Path -LiteralPath $TargetDir)) { New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null }
        $FinalOutputFile = Join-Path $TargetDir $NewName
    }

    $BestTempFile = $null
    $BestSize = $OriginalSize + 1
    $BestParams = ""
    $TempInputFile = $null
    $TempFile = $null
    $TempDirToUse = if ($AsciiTempDir) { $AsciiTempDir } else { [IO.Path]::GetTempPath() }
    $SourceFile = $File.FullName

    try {
        if ($AsciiTempMode -or $PrePath) {
            $TempInputFile = Join-Path $TempDirToUse ([IO.Path]::GetRandomFileName() + $File.Extension)
            [IO.File]::Copy($File.FullName, $TempInputFile)
            $SourceFile = $TempInputFile
        }
        if ($PrePath -and -not (Invoke-FileHook $PrePath $PreArgs $SourceFile)) {
            $OutStr = "$OriginalSize`t----`t$(Get-MsgPar 'Skipped')`t`t$($File.Name)"
            return @{ Original = $File.FullName; Success = $false; OriginalSize = $OriginalSize; OptimizedSize = $OriginalSize; OutputStr = $OutStr }
        }

        $ValidationFailed = $false
        foreach ($ArgsTemplate in $ArgSets) {
            $HasDest = $ArgsTemplate.Contains("{dest}")

            if ($HasDest) {
                $TempFile = [System.IO.Path]::GetTempFileName()
                if ($OutExt) { $TempFile += $OutExt }
                $CurrentArgs = $ArgsTemplate.Replace("{src}", "`"$SourceFile`"").Replace("{dest}", "`"$TempFile`"")
            } else {
                $tempFileName = [System.IO.Path]::GetRandomFileName() + $File.Extension
                $TempFile = Join-Path $tempDirToUse $tempFileName
                [IO.File]::Copy($SourceFile, $TempFile)
                $CurrentArgs = $ArgsTemplate.Replace("{src}", "`"$TempFile`"")
            }

            $ExitCode = Run-ProcessSafe -Exe $ToolPath -Arguments $CurrentArgs

            if ($ExitCode -eq 0 -and (Test-Path -LiteralPath $TempFile) -and (Get-Item -LiteralPath $TempFile).Length -gt 0) {
                $CurSize = (Get-Item -LiteralPath $TempFile).Length
                $ValidationPassed = $true
                if ($ValPath -and $CurSize -lt $BestSize) {
                    $ValidationPassed = Invoke-FileHook $ValPath $ValArgs $SourceFile $TempFile
                    if (-not $ValidationPassed) { $ValidationFailed = $true }
                }

                if ($ValidationPassed -and $CurSize -lt $BestSize) {
                    $BestSize = $CurSize
                    $BestParams = $ArgsTemplate
                    if ($BestTempFile -and (Test-Path -LiteralPath $BestTempFile)) { Remove-Item -LiteralPath $BestTempFile -ErrorAction SilentlyContinue }
                    $BestTempFile = $TempFile
                } else {
                    Remove-Item -LiteralPath $TempFile -ErrorAction SilentlyContinue
                }
            } else {
                Remove-Item -LiteralPath $TempFile -ErrorAction SilentlyContinue
            }
        }

        $TimeSpent = [math]::Round(((Get-Date) - $StartTime).TotalSeconds, 2)

        if ($BestTempFile -and $BestSize -lt $OriginalSize) {

            if ($ImmediateReplace) {
                # Если расширение изменилось, удаляем старый файл
                if ($File.FullName -ne $FinalOutputFile -and (Test-Path -LiteralPath $File.FullName)) {
                    Remove-Item -LiteralPath $File.FullName -Force -ErrorAction SilentlyContinue
                }
                Move-Item -LiteralPath $BestTempFile -Destination $FinalOutputFile -Force
            } else {
                Copy-Item -LiteralPath $BestTempFile -Destination $FinalOutputFile -Force
                Remove-Item -LiteralPath $BestTempFile -ErrorAction SilentlyContinue
            }

            if ($UseTimestamps) {
                $NewCreation = if ($OrigCreationTime -gt $OrigLastWriteTime) { $OrigLastWriteTime } else { $OrigCreationTime }
                try {
                    [System.IO.File]::SetLastWriteTime($FinalOutputFile, $OrigLastWriteTime)
                    [System.IO.File]::SetCreationTime($FinalOutputFile, $NewCreation)
                } catch { }
            }

            $Percent = [math]::Round(($BestSize / $OriginalSize) * 100, 2)
            $ParamInfo = if ($ArgSets.Count -gt 1) { " [Params: $BestParams]" } else { "" }
            $OutStr = "$OriginalSize`t$BestSize`t$Percent`t`t$($File.Name) ($TimeSpent)$ParamInfo"

            return @{ Original = $File.FullName; Optimized = $FinalOutputFile; Success = $true; OriginalSize = $OriginalSize; OptimizedSize = $BestSize; OutputStr = $OutStr }
        } else {
            if ($BestTempFile) { Remove-Item -LiteralPath $BestTempFile -ErrorAction SilentlyContinue }
            $Status = if ($ValidationFailed) { 'ValidationFailed' } else { 'NotCompressed' }
            $OutStr = "$OriginalSize`t----`t$(Get-MsgPar $Status)`t`t$($File.Name)"

            return @{ Original = $File.FullName; Success = $false; OriginalSize = $OriginalSize; OptimizedSize = $OriginalSize; OutputStr = $OutStr }
        }
    }
    catch {
        $OutStr = "$OriginalSize`t----`t$(Get-MsgPar 'ErrorProcessing')`t`t$($File.Name) ($($_.Exception.Message))"
        foreach ($Candidate in @($TempFile, $BestTempFile)) {
            if ($Candidate) { Remove-Item -LiteralPath $Candidate -ErrorAction SilentlyContinue }
        }
        return @{ Original = $File.FullName; Success = $false; OriginalSize = $OriginalSize; OptimizedSize = $OriginalSize; OutputStr = $OutStr }
    }
    finally {
        if ($TempInputFile) {
            Remove-Item -LiteralPath $TempInputFile -ErrorAction SilentlyContinue
        }
    }

} -ThrottleLimit $ThrottleLimit | ForEach-Object {
    $Script:ProcessedCount++
    if (-not $VerboseOutput) {
        $msg = Get-Msg "FilesProcessed" @($Script:ProcessedCount, $TotalFiles)
        Write-Host "`r$msg    " -NoNewline
    } else {
        if ($_.OutputStr) { Write-Host $_.OutputStr }
    }
    $_ # Прокидываем объект дальше в массив $Results
}

# --- 5. Summary & Replacement ---
if (-not $VerboseOutput) {
    Write-Host "" # Закрываем строку после "\r"
} else {
    Write-Host (Get-Msg "FilesProcessed" @($TotalFiles, $TotalFiles))
}

$TotalInput = 0
$TotalOutput = 0
$Unoptimized = 0

foreach ($R in $Results) {
    $TotalInput += $R.OriginalSize
    $TotalOutput += $R.OptimizedSize
    if (-not $R.Success) { $Unoptimized++ }
}

$Saved = $TotalInput - $TotalOutput
$SavedPercent = if ($TotalInput -gt 0) { [math]::Round(($Saved / $TotalInput) * 100, 2) } else { 0 }

Write-Host (Get-Msg "InputSize" (Format-Size $TotalInput))
Write-Host (Get-Msg "OutputSize" (Format-Size $TotalOutput))
Write-Host (Get-Msg "TotalSaved" @((Format-Size $Saved -Short), $SavedPercent))

if ($Unoptimized -gt 0) {
    Write-Host (Get-Msg "Unoptimized" $Unoptimized)
}

Write-Host (Get-Msg "End" (Get-Date))

if ($ConfirmReplace -and $Results) {
    $SuccessfulResults = $Results | Where-Object { $_ -and $_.Success }

    if ($SuccessfulResults.Count -gt 0) {
        $R = Read-Host (Get-Msg "ReplacePrompt")
        if ($R -eq 'Y' -or $R -eq 'y') {
            foreach ($Res in $SuccessfulResults) {
                if ($Res.Success) {
                    $OriginalFile = $Res.Original
                    $OptimizedFile = $Res.Optimized

                    $FinalExt = [System.IO.Path]::GetExtension($OptimizedFile).Replace(".opti", "")
                    $FinalPath = [System.IO.Path]::ChangeExtension($OriginalFile, $FinalExt)

                    if ($OriginalFile -eq $FinalPath) {
                        Move-Item -LiteralPath $OptimizedFile -Destination $OriginalFile -Force
                    } else {
                        if (Test-Path -LiteralPath $OriginalFile) { Remove-Item -LiteralPath $OriginalFile -Force }
                        Move-Item -LiteralPath $OptimizedFile -Destination $FinalPath -Force
                    }
                }
            }
            Write-Host (Get-Msg "DoneReplaced")
        } else {
            Write-Host (Get-Msg "DoneSaved" $OutputPath)
        }
    } else {
        Write-Host (Get-Msg "NoFilesCompressed")
    }
} elseif ($ImmediateReplace) {
    if ($Saved -gt 0) { Write-Host (Get-Msg "DoneInPlace") }
    else { Write-Host (Get-Msg "NoFilesCompressed") }
} else {
    Write-Host (Get-Msg "DoneSaved" $OutputPath)
}

if ($AsciiTempMode -and $AsciiTempDir -and (Test-Path -LiteralPath $AsciiTempDir)) {
    Remove-Item -LiteralPath $AsciiTempDir -Recurse -Force -ErrorAction SilentlyContinue
}
