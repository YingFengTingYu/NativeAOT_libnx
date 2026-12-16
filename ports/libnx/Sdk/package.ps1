# Adapted from WindEngine tools/WindEngine.Publish/package-switch.ps1.
param(
    [Parameter(Mandatory)][string]$Object, [Parameter(Mandatory)][string]$Output,
    [string]$Assets, [string]$Platform, [string]$Deko, [string]$Title, [string]$Author,
    [string]$Version, [string]$Icon, [string]$ApplicationId, [long]$SaveSize, [long]$JournalSize,
    [ValidateSet('Nro', 'Nsp')][string]$Format = 'Nro', [string]$KeysPath, [string]$NspPacker
)
$ErrorActionPreference = 'Stop'
$exe = if ([IO.Path]::DirectorySeparatorChar -eq '\') { '.exe' } else { '' }
if (!$Author) { $Author = 'NativeAOT' }
if (!$Version) { $Version = '1.0.0' }
if ($Platform -and !$Assets) { throw 'WindEngine requires game assets' }
if ($Assets) { $Assets = (Resolve-Path -LiteralPath $Assets).Path }
if ($Icon) { $Icon = (Resolve-Path -LiteralPath $Icon).Path }
if ($Format -eq 'Nsp') {
    if ($ApplicationId -notmatch '^01[0-9a-f]{10}0000$') { throw 'NSP requires a valid WindSwitchApplicationId.' }
    if (!$KeysPath -or !(Test-Path -LiteralPath $KeysPath -PathType Leaf)) {
        throw 'NSP requires WindSwitchKeysPath for a local prod.keys file.'
    }
    $KeysPath = (Resolve-Path -LiteralPath $KeysPath).Path
    if (!$Assets) { throw 'Set LibnxRomFs for NSP publishing.' }
    $assetPrefix = $Assets.TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    if ($KeysPath.StartsWith($assetPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Keep prod.keys outside the game RomFS directory.'
    }
    if (!$NspPacker) { $NspPacker = "hacbrewpack$exe" }
    $command = Get-Command $NspPacker -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (!$command) { throw 'Install hacBrewPack or set WindSwitchNspPacker.' }
    $NspPacker = $command.Source
}
function Invoke-Tool([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program exited with $LASTEXITCODE." }
}
if ($Platform) {
    $Platform = (Resolve-Path -LiteralPath $Platform).Path
    $trust = Get-Content -LiteralPath "$Platform/ca-bundle.lock.json" -Raw | ConvertFrom-Json
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $hash = [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes("$Platform/cacert.pem"))).Replace('-', '')
        if ($hash -ne $trust.sha256) { throw 'The Switch CA bundle does not match its pinned SHA-256.' }
    }
    finally { $sha.Dispose() }
}
$kit = (Resolve-Path "$PSScriptRoot/../devkitpro").Path.Replace('\', '/')
$runtime = (Resolve-Path "$PSScriptRoot/../runtime").Path
$env:DEVKITPRO = $kit
$gcc = "$kit/devkitA64/bin/aarch64-none-elf"
$outputPath = [IO.Path]::GetFullPath($Output)
$work = Join-Path (Split-Path $outputPath) 'libnx'
New-Item -ItemType Directory -Force $work | Out-Null
if ($Format -eq 'Nsp') {
    foreach ($tool in @("elf2nso$exe", "npdmtool$exe")) {
        if (!(Test-Path -LiteralPath "$kit/tools/bin/$tool" -PathType Leaf)) {
            throw "The Switch publishing SDK does not include $tool."
        }
    }
}
$flags = @('-O2', '-march=armv8-a+crc+crypto', '-mtune=cortex-a57', '-mtp=soft', '-ftls-model=local-exec',
    '-fPIE', '-ffunction-sections', '-fdata-sections', '-D__SWITCH__', '-DEGL_NO_X11', "-I$kit/libnx/include", "-I$kit/portlibs/switch/include")
if ($ApplicationId) {
    if ($ApplicationId -notmatch '^[0-9a-fA-F]{16}$' -or $ApplicationId -eq '0000000000000000') { throw 'Invalid application ID.' }
    foreach ($size in @($SaveSize, $JournalSize)) {
        if ($size -le 0 -or $size % 0x4000 -ne 0) { throw 'Save and journal sizes must be positive multiples of 16 KiB.' }
    }
    $flags += "-DWIND_SWITCH_APPLICATION_ID=0x${ApplicationId}ULL"
}
$bridge = Join-Path $work 'libnx-inline.o'
Invoke-Tool "$gcc-gcc$exe" ($flags + @('-c', "$runtime/inline.c", '-o', $bridge))
if ($Platform) {
    $objects = foreach ($source in @("$Platform/main.c", "$Platform/audio.c", "$Platform/input.c", "$Platform/platform.c",
            "$Platform/https.c", "$Platform/tls_verify.c", "$Deko/Native/deko3d.c")) {
        $obj = Join-Path $work (([IO.Path]::GetFileNameWithoutExtension($source)) + '.o')
        Invoke-Tool "$gcc-gcc$exe" ($flags + @('-c', $source, '-o', $obj))
        $obj
    }
    $caObject = Join-Path $work 'ca-bundle.o'
    Invoke-Tool "$gcc-gcc$exe" @('-c', "$Platform/ca-bundle.S", '-Xassembler', '-I', '-Xassembler', $Platform, '-o', $caObject)
    $objects += $caObject
    $bootstrap = @('-Wl,--whole-archive', "$runtime/lib/libbootstrapperdll.a", '-Wl,--no-whole-archive')
} else {
    $objects = @()
    $bootstrap = @("$runtime/lib/bootstrapper.o")
}
$archives = @('libRuntime.WorkstationGC.a', 'libRuntime.VxsortDisabled.a', 'libaotminipal.a', 'libSystem.Native.a', 'libSystem.Security.Cryptography.Native.Libnx.a',
    'libSystem.IO.Compression.Native.a', 'libz.a', 'libzstd.a', 'libbrotlienc.a', 'libbrotlidec.a', 'libbrotlicommon.a', 'libstandalonegc-disabled.a', 'libeventpipe-disabled.a')
$link = $flags + @("-specs=$kit/libnx/switch.specs") + $objects + @($Object, $bridge) + $bootstrap + @('-Wl,--start-group') + @($archives | ForEach-Object { "$runtime/lib/$_" }) +
    @("-L$kit/libnx/lib", "-L$kit/portlibs/switch/lib", '-lmbedx509', '-lmbedcrypto', '-ldeko3d', '-lEGL', '-ldrm_nouveau', '-lglapi', '-lstdc++',
    '-lnx', '-lm', '-Wl,--end-group', '-Wl,--eh-frame-hdr', "-Wl,-T,$runtime/linker-aot.ld", '-o', "$work/application.elf")
Invoke-Tool "$gcc-g++$exe" $link
$nacp = "$work/application.nacp"
$metadata = @('--create', $Title, $Author, $Version, $nacp)
if ($ApplicationId) { $metadata += "--titleid=$ApplicationId" }
Invoke-Tool "$kit/tools/bin/nacptool$exe" $metadata
if ($ApplicationId) {
    $data = [IO.File]::ReadAllBytes($nacp)
    if ($data.Length -ne 0x4000) { throw 'Unexpected NACP length.' }
    $data[0x3025] = 1
    [BitConverter]::GetBytes($SaveSize).CopyTo($data, 0x3080)
    [BitConverter]::GetBytes($JournalSize).CopyTo($data, 0x3088)
    [IO.File]::WriteAllBytes($nacp, $data)
}
if ($Assets -and !(Test-Path -LiteralPath $Assets -PathType Container)) { throw "Missing game RomFS directory: $Assets" }
if ($Format -eq 'Nro') {
    $arguments = @("$work/application.elf", "$work/application.nro", "--nacp=$nacp")
    if ($Assets) { $arguments += "--romfsdir=$Assets" }
    if ($Icon) { $arguments += "--icon=$Icon" }
    Invoke-Tool "$kit/tools/bin/elf2nro$exe" $arguments
    & "$PSScriptRoot/Align-RomFs.ps1" -Nro "$work/application.nro"
    Copy-Item -LiteralPath "$work/application.nro" -Destination $outputPath -Force
    return
}

$stage = Join-Path $work ("nsp-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
try {
    foreach ($dir in @('exefs', 'control')) {
        New-Item -ItemType Directory -Path (Join-Path $stage $dir) | Out-Null
    }
    $titleId = $ApplicationId.ToLowerInvariant()
    Invoke-Tool "$kit/tools/bin/elf2nso$exe" @("$work/application.elf", "$stage/exefs/main")
    $program = [IO.File]::ReadAllText("$PSScriptRoot/nsp-program.json").Replace('@TITLE_ID@', $titleId)
    [IO.File]::WriteAllText("$stage/program.json", $program, [Text.UTF8Encoding]::new($false))
    Invoke-Tool "$kit/tools/bin/npdmtool$exe" @("$stage/program.json", "$stage/exefs/main.npdm")
    Copy-Item -LiteralPath $nacp -Destination "$stage/control/control.nacp"
    if ($Icon) { Copy-Item -LiteralPath $Icon -Destination "$stage/control/icon_AmericanEnglish.dat" }

    Push-Location -LiteralPath $stage
    try {
        # hacBrewPack can print NCA key material. Do not persist or forward tool output.
        $ErrorActionPreference = 'Continue'
        try {
            & $NspPacker --nspdir $stage --nologo --nopatchnacplogo --keygeneration 1 --romfsdir $Assets -k $KeysPath *> $null
            if ($LASTEXITCODE -ne 0) { throw 'hacBrewPack failed. Check the supplied prod.keys and packer version.' }
        }
        finally { $ErrorActionPreference = 'Stop' }
    }
    finally { Pop-Location }

    $candidate = Join-Path $stage "$titleId.nsp"
    if (!(Test-Path -LiteralPath $candidate -PathType Leaf)) { throw 'Expected an NSP from hacBrewPack.' }
    $inputFile = [IO.File]::OpenRead($candidate)
    try {
        $magic = New-Object byte[] 4
        if ($inputFile.Read($magic, 0, 4) -ne 4 -or [Text.Encoding]::ASCII.GetString($magic) -ne 'PFS0') {
            throw 'hacBrewPack did not produce a valid NSP container.'
        }
    }
    finally { $inputFile.Dispose() }
    if ([IO.File]::Exists($outputPath)) {
        [IO.File]::Replace($candidate, $outputPath, [NullString]::Value)
    } else {
        [IO.File]::Move($candidate, $outputPath)
    }
}
finally {
    $workPath = (Resolve-Path -LiteralPath $work).Path
    $stagePath = (Resolve-Path -LiteralPath $stage).Path
    if ((Split-Path -Parent $stagePath) -ne $workPath -or (Split-Path -Leaf $stagePath) -notmatch '^nsp-[0-9a-f]{32}$') {
        throw 'Invalid NSP staging directory.'
    }
    Remove-Item -LiteralPath $stagePath -Recurse -Force
}
