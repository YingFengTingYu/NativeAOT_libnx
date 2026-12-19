#requires -Version 7
[CmdletBinding(DefaultParameterSetName='Private')]
param(
    [Parameter(ParameterSetName='Private')][string]$Root,
    [Alias('ToolchainCache')][string]$Cache = "$env:LOCALAPPDATA/NativeAOT.Libnx/downloads",
    [Parameter(Mandatory,ParameterSetName='Machine')][switch]$System,
    [Parameter(ParameterSetName='Machine')][switch]$Uninstall,
    [Parameter(ParameterSetName='Machine')][string]$Kit,
    [Parameter(ParameterSetName='Machine')][string]$Feed
)
$ErrorActionPreference = 'Stop'
if (!$IsWindows -or [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture -ne 'X64') {
    throw 'Use PowerShell 7 x64 on Windows.'
}
# The release packer pins these two lines in the downloadable installer.
$release = '11.0.1-preview.4'
$sha256 = '01c09e2f21ac61bec57e404df260dc7b378b347aaa417c23c908918ed3611701'
$band = '11.0.100'
$Cache = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Cache))

function Expand-LibnxRelease([string]$Destination) {
    $dir = Join-Path $Cache $release
    $name = 'NativeAOT.Libnx.Workload.win-x64.zip'
    $archive = Join-Path $dir $name
    $url = "https://github.com/YingFengTingYu/NativeAOT_libnx/releases/download/v$release/$name"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    if (!(Test-Path -LiteralPath $archive) -or (Get-FileHash -LiteralPath $archive).Hash -ne $sha256) {
        $partial = "$archive.$([guid]::NewGuid().ToString('N')).partial"
        Invoke-WebRequest -Uri $url -OutFile $partial -MaximumRetryCount 3
        if ((Get-FileHash -LiteralPath $partial).Hash -ne $sha256) { throw 'Workload SHA-256 mismatch.' }
        [IO.File]::Move($partial, $archive, $true)
    }
    # Bind verification and extraction to the same file, including for elevated installs.
    $stream = [IO.File]::OpenRead($archive)
    try {
        if ((Get-FileHash -InputStream $stream).Hash -ne $sha256) { throw 'Workload SHA-256 mismatch.' }
        $stream.Position = 0
        [IO.Compression.ZipFile]::ExtractToDirectory($stream, $Destination)
    } finally { $stream.Dispose() }
}

function Remove-LibnxStage([string]$Path, [string]$Parent) {
    $full = [IO.Path]::GetFullPath($Path)
    if ([IO.Path]::GetDirectoryName($full) -ne [IO.Path]::GetFullPath($Parent) -or
        [IO.Path]::GetFileName($full) -notmatch '^\.libnx-stage-[0-9a-f]{32}$') { throw 'Unexpected staging directory.' }
    if (Test-Path -LiteralPath $full) {
        if ((Get-Item -LiteralPath $full -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected staging link.' }
        [IO.Directory]::Delete($full, $true)
    }
}

if (!$System) {
    if (!$Root) { $Root = "$env:LOCALAPPDATA/NativeAOT.Libnx/$release/dotnet" }
    if (!$sha256) {
        & "$PSScriptRoot/install-workload.ps1" -Root $Root -ToolchainCache $Cache
        return
    }
    $stage = Join-Path $Cache ".libnx-stage-$([guid]::NewGuid().ToString('N'))"
    try {
        Expand-LibnxRelease $stage
        & "$stage/install-workload.ps1" -Root $Root -ToolchainCache $Cache
    } finally { Remove-LibnxStage $stage $Cache }
    return
}

# Always target the Windows x64 machine SDK, even in an activated private CLI.
$machine = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'dotnet'
if (!(Test-Path -LiteralPath "$machine/metadata/workloads/$band/installertype/msi" -PathType Leaf) -or
    !(Get-ChildItem -LiteralPath "$machine/sdk" -Directory -Filter '11.0.1??' | Where-Object Name -match '^11\.0\.1\d\d$')) {
    throw 'System mode requires a Windows x64 MSI or Visual Studio .NET SDK 11.0.1xx in Program Files. Use -Root for an isolated CLI.'
}
$admin = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (!$admin.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run -System from an elevated PowerShell 7 window. Private installs do not need elevation.'
}

# Windows SDKs with an MSI marker look up standalone workload IDs here.
# Only the libnx record is ours. Never change the SDK installer type or VS registrations.
$record = "SOFTWARE\Microsoft\dotnet\InstalledWorkloads\Standalone\x64\$band\libnx"
$hklm = [Microsoft.Win32.Registry]::LocalMachine
$owner = 'NativeAOT.Libnx.Installer'
$key = $hklm.OpenSubKey($record)
$installed = $null
if ($key) {
    try {
        $installed = $key.GetValue($owner)
        if (!$installed -or $key.SubKeyCount -or $key.ValueCount -ne 1) {
            throw 'An existing libnx registration belongs to a different installer. No changes made.'
        }
    } finally { $key.Dispose() }
}

function Get-LibnxLocations([string]$Version, [string]$ManifestVersion) {
    if ($Version -cnotmatch '^11\.0\.1(?:-preview\.[0-9]+)?$' -or $ManifestVersion -ne '11.0.1') {
        throw "Unsupported libnx pack or manifest version $Version / $ManifestVersion."
    }
    [ordered]@{
        Sdk = "packs\NativeAOT.Libnx.Sdk\$Version"
        Template = "template-packs\nativeaot.libnx.templates.$Version.nupkg"
        Manifest = "sdk-manifests\$band\nativeaot.libnx\$ManifestVersion"
    }
}

function Assert-LibnxPath([string]$Path) {
    $current = [IO.Path]::GetFullPath($Path)
    if (!$current.StartsWith("$machine\", [StringComparison]::OrdinalIgnoreCase)) { throw "Invalid destination $Path" }
    while ($current -ne $machine) {
        if ((Test-Path -LiteralPath $current) -and ((Get-Item -Force -LiteralPath $current).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Refusing to replace a link at $current."
        }
        $current = [IO.Path]::GetDirectoryName($current)
    }
}

function Move-LibnxComponent([string]$Source, [string]$Destination) {
    Assert-LibnxPath $Source
    Assert-LibnxPath $Destination
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Destination)) | Out-Null
    if ([IO.Directory]::Exists($Source)) { [IO.Directory]::Move($Source, $Destination) }
    else { [IO.File]::Move($Source, $Destination) }
}

function Test-LibnxPayload([string]$Folder) {
    foreach ($name in @('Sdk/Sdk.props','Sdk/Publish.targets','bindings/Libnx.dll','runtime/lib/bootstrapper.o',
        'runtime/lib/libRuntime.WorkstationGC.a','host/clrjit_universal_arm64_x64.dll',
        'devkitpro/devkitA64/bin/aarch64-none-elf-gcc.exe','devkitpro/tools/bin/elf2nro.exe','devkitpro/libnx/lib/libnx.a')) {
        if (!(Test-Path -LiteralPath "$Folder/$name" -PathType Leaf)) {return $false}
    }
    return $true
}

if ($Uninstall -and !$installed) { Write-Host 'No system libnx installation owned by this script.'; return }
$stage = Join-Path $machine ".libnx-stage-$([guid]::NewGuid().ToString('N'))"
$preserve = $false
[IO.Directory]::CreateDirectory($stage) | Out-Null
try {
    if ($Uninstall) {
        $version = $installed
        $paths = Get-LibnxLocations $installed '11.0.1'
    } else {
        if (!$Kit -and !$sha256) { $Kit = $PSScriptRoot }
        if (!$Kit) {
            if ($Feed) { throw '-Feed requires an explicit -Kit.' }
            $Kit = Join-Path $stage kit
            Expand-LibnxRelease $Kit
        }
        $Kit = (Resolve-Path -LiteralPath $Kit).ProviderPath
        if (!$Feed) { $Feed = Join-Path $Kit packages }
        $manifest = Get-Content -LiteralPath "$Kit/workload/WorkloadManifest.json" -Raw | ConvertFrom-Json
        $version = $manifest.packs.'NativeAOT.Libnx.Sdk'.version
        $paths = Get-LibnxLocations $version $manifest.version
        if ($manifest.packs.'NativeAOT.Libnx.Templates'.version -ne $version -or !$manifest.workloads.libnx) {
            throw 'Incompatible libnx template or workload manifest.'
        }
        if ($installed -and $installed -ne $version) {
            throw "libnx $installed is installed. Run -System -Uninstall before changing versions."
        }
    }
    foreach ($relative in $paths.Values) {
        $destination = Join-Path $machine $relative
        Assert-LibnxPath $destination
        if (!$installed -and (Test-Path -LiteralPath $destination)) { throw "Refusing to overwrite unmanaged files at $destination." }
    }
    if (!$Uninstall) {
        if ($installed -and (Test-LibnxPayload (Join-Path $machine $paths.Sdk)) -and
            (Test-Path -LiteralPath (Join-Path $machine $paths.Template)) -and
            (Test-Path -LiteralPath "$machine/$($paths.Manifest)/WorkloadManifest.json") -and
            (Test-Path -LiteralPath "$machine/$($paths.Manifest)/WorkloadManifest.targets")) {
            Write-Host "libnx $version is already installed in $machine."
            return
        }
        $sdkDir = Join-Path $stage Sdk
        [IO.Compression.ZipFile]::ExtractToDirectory("$Feed/NativeAOT.Libnx.Sdk.$version.nupkg", $sdkDir)
        Copy-Item -LiteralPath "$Feed/NativeAOT.Libnx.Templates.$version.nupkg" -Destination "$stage/Template"
        New-Item -ItemType Directory -Path "$stage/Manifest" | Out-Null
        foreach ($ext in 'json','targets') {
            Copy-Item -LiteralPath "$Kit/workload/WorkloadManifest.$ext" -Destination "$stage/Manifest"
        }
        if (!(Test-Path -LiteralPath "$sdkDir/devkitpro") -and (Test-Path -LiteralPath "$Kit/devkitpro.lock.json")) {
            & "$Kit/install-toolchain.ps1" -Cache $Cache -Destination "$stage/tools"
            [IO.Directory]::Move("$stage/tools/opt/devkitpro", "$sdkDir/devkitpro")
        }
        if (!(Test-LibnxPayload $sdkDir)) {throw 'Incomplete libnx SDK or devkitPro toolchain.'}
    }

    # Same-volume renames keep partial packs out of the SDK. Publish the manifest last.
    $saved = @()
    $added = @()
    $preserve = $true
    try {
        foreach ($name in 'Manifest','Template','Sdk') {
            $destination = Join-Path $machine $paths[$name]
            if ($installed -and (Test-Path -LiteralPath $destination)) {
                Move-LibnxComponent $destination "$stage/previous/$name"
                $saved += $name
            }
        }
        if ($Uninstall) {
            $hklm.DeleteSubKey($record, $false)
        } else {
            foreach ($name in 'Sdk','Template','Manifest') {
                Move-LibnxComponent "$stage/$name" (Join-Path $machine $paths[$name])
                $added += $name
            }
            if (!$installed) {
                $key = $hklm.CreateSubKey($record)
                try {
                    try { $key.SetValue($owner, $version) } finally { $key.Dispose() }
                } catch {
                    $hklm.DeleteSubKey($record, $false)
                    throw
                }
            }
        }
    } catch {
        foreach ($name in $added) { Move-LibnxComponent (Join-Path $machine $paths[$name]) "$stage/$name" }
        foreach ($name in $saved) { Move-LibnxComponent "$stage/previous/$name" (Join-Path $machine $paths[$name]) }
        $preserve = $false
        throw
    }
    $preserve = $false
    $action = if ($Uninstall) { 'Removed' } else { 'Installed' }
    Write-Host "$action libnx $version for the system SDK in $machine."
} finally {
    if (!$preserve) {
        Remove-LibnxStage $stage $machine
    } else { Write-Warning "Preserved recovery files in $stage/previous" }
}
