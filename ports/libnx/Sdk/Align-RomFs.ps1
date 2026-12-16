# switch-tools 1.13.1 on Windows omits inter-file padding past the signed
# 32-bit file position limit. The ASET and RomFS tables still use 64-bit offsets.
param([Parameter(Mandatory)][string]$Nro)
$ErrorActionPreference = 'Stop'
if ((Get-Item -LiteralPath $Nro).Length -lt 2GB) { return }

$file = [IO.File]::Open($Nro, 'Open', 'ReadWrite', 'None')
try {
    $reader = [IO.BinaryReader]::new($file)
    $file.Position = 16
    if ($reader.ReadUInt32() -ne 0x304f524e) { throw 'Invalid NRO header.' }
    $file.Position = 24
    [long]$aset = $reader.ReadUInt32()
    $file.Position = $aset
    if ($reader.ReadUInt32() -ne 0x54455341) { throw 'Missing NRO asset table.' }
    $file.Position = $aset + 40
    [long]$rom = $aset + $reader.ReadInt64()
    [long]$end = $rom + $reader.ReadInt64()
    [long]$missing = $end - $file.Length
    if (!$missing) { return }
    if ($missing -lt 0 -or $rom -le $aset -or $rom -ge $file.Length) { throw 'Invalid RomFS extent.' }

    # The file table is last. Read it relative to EOF, before correcting the padding.
    $file.Position = $rom + 56
    [long]$table = $rom + $reader.ReadInt64() - $missing
    [long]$length = $reader.ReadInt64()
    [long]$data = $rom + $reader.ReadInt64()
    if ($table + $length -ne $file.Length -or $table -lt $data -or $data -lt $rom) {
        throw 'Invalid RomFS file table.'
    }
    $entries = for ($pos = $table; $pos -lt $file.Length; $pos += 32 + (($nameLength + 3) -band -4)) {
        $file.Position = $pos + 8
        $offset = $reader.ReadInt64()
        $size = $reader.ReadInt64()
        $file.Position = $pos + 28
        $nameLength = $reader.ReadUInt32()
        if ($size -lt 0 -or $offset -lt 0 -or $offset + $size -gt $table + $missing - $data) {
            throw 'Invalid RomFS file entry.'
        }
        [pscustomobject]@{ Start = $data + $offset; Size = $size }
    }
    [long]$previous = $data
    [long]$shift = 0
    $gaps = @(foreach ($entry in ($entries | Sort-Object Start, Size)) {
        $padding = $entry.Start - $previous
        if ($padding -lt 0 -or $padding -gt 15) { throw 'Unexpected RomFS alignment.' }
        if ($padding -and $previous -ge 2GB) {
            $shift += $padding
            [pscustomobject]@{ Start = $entry.Start; Padding = $padding; Shift = $shift }
        }
        $previous = $entry.Start + $entry.Size
    })
    # Never guess how to repair unrelated truncation.
    if ($shift -ne $missing) { throw "Unexpected RomFS size mismatch ($missing bytes)." }

    # Work backwards, moving each affected byte once, including the metadata.
    $buffer = [byte[]]::new(1MB)
    $zeros = [byte[]]::new(16)
    $file.SetLength($end)
    for ($i = $gaps.Count - 1; $i -ge 0; $i--) {
        $gap = $gaps[$i]
        while ($end -gt $gap.Start) {
            $count = [int][Math]::Min([long]$buffer.Length, [long]($end - $gap.Start))
            $end -= $count
            $file.Position = $end - $gap.Shift
            if ($file.Read($buffer, 0, $count) -ne $count) { throw 'Short RomFS read.' }
            $file.Position = $end
            $file.Write($buffer, 0, $count)
        }
        $end -= $gap.Padding
        $file.Position = $end
        $file.Write($zeros, 0, $gap.Padding)
    }
    Write-Host "Restored $missing bytes of RomFS padding in $Nro."
}
finally { $file.Dispose() }
