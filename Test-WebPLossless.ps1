param([Parameter(Mandatory)][string]$Path)

$ErrorActionPreference = 'Stop'
$Reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
try {
    $Stream = $Reader.BaseStream
    $Ascii = [Text.Encoding]::ASCII
    if ($Stream.Length -lt 12 -or $Ascii.GetString($Reader.ReadBytes(4)) -cne 'RIFF') { return $false }
    $End = 8L + $Reader.ReadUInt32()
    if ($End -ne $Stream.Length -or $Ascii.GetString($Reader.ReadBytes(4)) -cne 'WEBP') { return $false }

    $Lossless = $false
    while ($Stream.Position -lt $End) {
        if ($End - $Stream.Position -lt 8) { return $false }
        $Id = $Ascii.GetString($Reader.ReadBytes(4))
        $Size = [long]$Reader.ReadUInt32()
        # RIFF pads odd-sized chunks to the next even byte.
        $Next = $Stream.Position + $Size + ($Size % 2)
        if ($Next -gt $End) { return $false }
        switch -CaseSensitive ($Id) {
            'VP8X' {
                if ($Size -ne 10 -or ($Reader.ReadByte() -band 0x02)) { return $false }
            }
            'ANIM' { return $false }
            'ANMF' { return $false }
            'VP8 ' { return $false }
            'VP8L' {
                if ($Lossless -or $Size -lt 5 -or $Reader.ReadByte() -ne 0x2f) { return $false }
                $Lossless = $true
            }
        }
        $Stream.Position = $Next
    }
    return $Lossless
} finally {
    $Reader.Dispose()
}
