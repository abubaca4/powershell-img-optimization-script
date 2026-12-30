param([string]$Source, [string]$Destination)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Zip-Headers.ps1"

function Get-ZipEntries($Path) {
    $Reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try { return ,(Read-ZipIndex $Reader).Entries }
    finally { $Reader.Dispose() }
}

$Before = Get-ZipEntries $Source
$After = Get-ZipEntries $Destination
if ($Before.Count -ne $After.Count) { return $false }
for ($i = 0; $i -lt $Before.Count; $i++) {
    $a = $Before[$i]
    $b = $After[$i]
    if ($a.Size -ne $b.Size -or $a.Crc -ne $b.Crc -or
        $a.Central.Utf8 -ne $b.Central.Utf8 -or
        ![Linq.Enumerable]::SequenceEqual($a.Central.Name, $b.Central.Name)) {
        return $false
    }
}
return $true
