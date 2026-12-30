param([string]$Path)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Zip-Headers.ps1"

function Get-NameCrc32([byte[]]$Name) {
    $Crc = [uint32]::MaxValue
    foreach ($Byte in $Name) {
        $Crc = $Crc -bxor $Byte
        for ($Bit = 0; $Bit -lt 8; $Bit++) {
            if ($Crc -band 1) { $Crc = ($Crc -shr 1) -bxor 0xedb88320u }
            else { $Crc = $Crc -shr 1 }
        }
    }
    return $Crc -bxor [uint32]::MaxValue
}

function Convert-ZipName($Entry) {
    $PathBytes = $null
    foreach ($Header in $Entry.Central, $Entry.Local) {
        $Extra = $Header.Extra
        $Kept = 0
        for ($i = 0; $i -lt $Extra.Length; $i += 4 + $Length) {
            if ($i + 4 -gt $Extra.Length) { throw 'Truncated ZIP extra field' }
            $Length = [BitConverter]::ToUInt16($Extra, $i + 2)
            if ($i + 4 + $Length -gt $Extra.Length) { throw 'Invalid ZIP extra length' }
            if ([BitConverter]::ToUInt16($Extra, $i) -eq 0x7075) {
                # Info-ZIP Unicode Path v1 binds the UTF-8 name to the original bytes.
                if ($Length -le 5 -or $Extra[$i + 4] -ne 1 -or
                    [BitConverter]::ToUInt32($Extra, $i + 5) -ne (Get-NameCrc32 $Header.Name)) {
                    throw 'Invalid ZIP Unicode Path'
                }
                $Value = [byte[]]::new($Length - 5)
                [Array]::Copy($Extra, $i + 9, $Value, 0, $Value.Length)
                $null = $ZipUtf8.GetCharCount($Value)
                if ($Value.Contains([byte]0) -or
                    ($Header.Utf8 -and ![Linq.Enumerable]::SequenceEqual($Value, $Header.Name)) -or
                    ($null -ne $PathBytes -and ![Linq.Enumerable]::SequenceEqual($Value, $PathBytes))) {
                    throw 'Conflicting ZIP names'
                }
                $PathBytes = $Value
            } else {
                [Array]::Copy($Extra, $i, $Extra, $Kept, 4 + $Length)
                $Kept += 4 + $Length
            }
        }
        if ($Kept -ne $Extra.Length) {
            $Header.Extra = [byte[]]::new($Kept)
            [Array]::Copy($Extra, $Header.Extra, $Kept)
        }
    }
    if ($null -eq $PathBytes) { return $false }
    foreach ($Header in $Entry.Central, $Entry.Local) {
        $Lengths = $Header.LengthOffset
        $Header.Name = $PathBytes
        $Header.Fixed[$Header.FlagOffset + 1] = $Header.Fixed[$Header.FlagOffset + 1] -bor 8 # bit 11
        [BitConverter]::GetBytes([uint16]$PathBytes.Length).CopyTo($Header.Fixed, $Lengths)
        [BitConverter]::GetBytes([uint16]$Header.Extra.Length).CopyTo($Header.Fixed, $Lengths + 2)
    }
    return $true
}

function Write-ZipHeader($Writer, $Header) {
    $Writer.Write($Header.Fixed)
    $Writer.Write($Header.Name)
    $Writer.Write($Header.Extra)
    $Writer.Write($Header.Comment)
}

function Copy-ZipRange($Stream, $Writer, $Buffer, [long]$End) {
    while ($Stream.Position -lt $End) {
        $Count = $Stream.Read($Buffer, 0, [Math]::Min([long]$Buffer.Length, $End - $Stream.Position))
        if (!$Count) { throw 'Truncated ZIP payload' }
        $Writer.Write($Buffer, 0, $Count)
    }
}

$Reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
$Temp = $null
try {
    try {
        $Zip = Read-ZipIndex $Reader
        $Changed = $false
        foreach ($Entry in $Zip.Entries) {
            if (Convert-ZipName $Entry) { $Changed = $true }
        }
        if (!$Changed) { return $true }

        $Temp = [IO.Path]::GetTempFileName()
        $Writer = [IO.BinaryWriter]::new([IO.File]::OpenWrite($Temp))
        try {
            # Copy compressed data, prefixes and descriptors verbatim between headers.
            $Buffer = [byte[]]::new(131072)
            $Stream = $Reader.BaseStream
            $Stream.Position = 0
            foreach ($Entry in $Zip.Ordered) {
                Copy-ZipRange $Stream $Writer $Buffer $Entry.Offset
                [BitConverter]::GetBytes([uint32]$Writer.BaseStream.Position).CopyTo($Entry.Central.Fixed, 42)
                Write-ZipHeader $Writer $Entry.Local
                $Stream.Position = $Entry.DataOffset
            }
            Copy-ZipRange $Stream $Writer $Buffer $Zip.Directory
            $Directory = $Writer.BaseStream.Position
            foreach ($Entry in $Zip.Entries) { Write-ZipHeader $Writer $Entry.Central }
            [BitConverter]::GetBytes([uint32]($Writer.BaseStream.Position - $Directory)).CopyTo($Zip.End, 12)
            [BitConverter]::GetBytes([uint32]$Directory).CopyTo($Zip.End, 16)
            $Writer.Write($Zip.End)
        } finally { $Writer.Dispose() }
    } finally { $Reader.Dispose() }
    [IO.File]::Move($Temp, $Path, $true)
    return $true
} finally {
    if ($Temp) { [IO.File]::Delete($Temp) }
}
