# Shared binary ZIP reader. Keep names as bytes to avoid guessing legacy encodings.
$ZipUtf8 = [Text.UTF8Encoding]::new($false, $true)

function Read-ZipBytes([IO.BinaryReader]$Reader, [int]$Count) {
    $Bytes = $Reader.ReadBytes($Count)
    if ($Bytes.Length -ne $Count) { throw 'Truncated ZIP' }
    return ,$Bytes
}

function Read-ZipHeader([IO.BinaryReader]$Reader, [switch]$Central) {
    if ($Central) {
        $Fixed = Read-ZipBytes $Reader 46
        $Signature = 0x02014b50
        $Lengths = 28
        $CommentLength = [BitConverter]::ToUInt16($Fixed, 32)
        if ([BitConverter]::ToUInt16($Fixed, 34)) { throw 'Split ZIP' }
    } else {
        $Fixed = Read-ZipBytes $Reader 30
        $Signature = 0x04034b50
        $Lengths = 26
        $CommentLength = 0
    }
    if ([BitConverter]::ToUInt32($Fixed, 0) -ne $Signature) { throw 'Invalid ZIP header' }
    $FlagOffset = if ($Central) { 8 } else { 6 }
    $Flags = [BitConverter]::ToUInt16($Fixed, $FlagOffset)
    if ($Flags -band 1) { throw 'Encrypted ZIP' }
    $Name = Read-ZipBytes $Reader ([BitConverter]::ToUInt16($Fixed, $Lengths))
    if (!$Name.Length -or $Name.Contains([byte]0)) { throw 'Invalid ZIP name' }
    if ($Flags -band 0x800) { $null = $ZipUtf8.GetCharCount($Name) }
    return @{
        Fixed = $Fixed
        FlagOffset = $FlagOffset
        LengthOffset = $Lengths
        Name = $Name
        Utf8 = [bool]($Flags -band 0x800)
        Extra = Read-ZipBytes $Reader ([BitConverter]::ToUInt16($Fixed, $Lengths + 2))
        Comment = Read-ZipBytes $Reader $CommentLength
    }
}

function Read-ZipIndex([IO.BinaryReader]$Reader) {
    $Stream = $Reader.BaseStream
    $Stream.Position = [Math]::Max(0L, $Stream.Length - 65535 - 22)
    $Tail = Read-ZipBytes $Reader ($Stream.Length - $Stream.Position)
    for ($i = $Tail.Length - 22; $i -ge 0; $i--) {
        if ([BitConverter]::ToUInt32($Tail, $i) -eq 0x06054b50 -and
            $i + 22 + [BitConverter]::ToUInt16($Tail, $i + 20) -eq $Tail.Length) { break }
    }
    if ($i -lt 0) { throw 'Missing ZIP end record' }
    $Stream.Position -= $Tail.Length - $i
    $End = Read-ZipBytes $Reader ($Tail.Length - $i)
    $Count = [BitConverter]::ToUInt16($End, 10)
    $Directory = [long][BitConverter]::ToUInt32($End, 16)
    if ([BitConverter]::ToUInt32($End, 4) -or $Count -eq 65535 -or
        $Count -ne [BitConverter]::ToUInt16($End, 8) -or
        $Directory + [BitConverter]::ToUInt32($End, 12) -ne $Stream.Length - $End.Length) {
        throw 'Invalid, ZIP64 or split ZIP'
    }
    $Stream.Position = $Directory
    $Entries = @(
        for ($i = 0; $i -lt $Count; $i++) {
            $Central = Read-ZipHeader $Reader -Central
            $Packed = [BitConverter]::ToUInt32($Central.Fixed, 20)
            $Size = [BitConverter]::ToUInt32($Central.Fixed, 24)
            if ($Packed -eq [uint32]::MaxValue -or $Size -eq [uint32]::MaxValue) { throw 'ZIP64' }
            @{
                Central = $Central
                Offset = [long][BitConverter]::ToUInt32($Central.Fixed, 42)
                Crc = [BitConverter]::ToUInt32($Central.Fixed, 16)
                Packed = $Packed
                Size = $Size
            }
        }
    )
    if ($Stream.Position -ne $Stream.Length - $End.Length) { throw 'Invalid ZIP directory' }
    $Ordered = @($Entries | Sort-Object { $_.Offset })
    $Next = 0L
    foreach ($Entry in $Ordered) {
        if ($Entry.Offset -lt $Next -or $Entry.Offset -ge $Directory) { throw 'Invalid ZIP offset' }
        $Stream.Position = $Entry.Offset
        $Local = Read-ZipHeader $Reader
        $Entry.Local = $Local
        $Entry.DataOffset = $Stream.Position
        $Next = $Stream.Position + $Entry.Packed
        if ($Next -gt $Directory -or $Local.Utf8 -ne $Entry.Central.Utf8 -or
            ![Linq.Enumerable]::SequenceEqual($Local.Name, $Entry.Central.Name)) {
            throw 'Inconsistent ZIP headers'
        }
    }
    return @{ Entries = $Entries; Ordered = $Ordered; Directory = $Directory; End = $End }
}
