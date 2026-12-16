#requires -Version 7
[CmdletBinding(DefaultParameterSetName='Private')]
param(
    [Parameter(ParameterSetName='Private')][string]$Root,
    [Parameter(Mandatory,ParameterSetName='Machine')][switch]$System,
    [Parameter(ParameterSetName='Machine')][switch]$Uninstall,
    [string]$Feed,
    [string]$ToolchainCache,
    [Parameter(ParameterSetName='Private')][string]$SourceDotnet = (Split-Path (Get-Command dotnet.exe -CommandType Application | Select-Object -First 1).Source)
)
$ErrorActionPreference = 'Stop'
if (!$IsWindows -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') { throw 'Requires Windows x64.' }
$bundle = if (Test-Path "$PSScriptRoot/packages") { $PSScriptRoot } else { "$PSScriptRoot/../../artifacts/libnx" }
if ($System) {
    $options = @{ System = $true; Uninstall = $Uninstall }
    if ($ToolchainCache) { $options.Cache = $ToolchainCache }
    if (!$Uninstall -and ($Feed -or (Test-Path "$PSScriptRoot/packages"))) {
        $options.Kit = $PSScriptRoot
        if ($Feed) { $options.Feed = $Feed }
    }
    & "$PSScriptRoot/install-libnx.ps1" @options
    return
}
if (!$Root) { $Root = "$bundle/dotnet" }
if (!$Feed) { $Feed = "$bundle/packages" }
$Root = [IO.Path]::GetFullPath($Root)
$Feed = (Resolve-Path -LiteralPath $Feed).Path
$SourceDotnet = (Resolve-Path -LiteralPath $SourceDotnet).Path
if (Test-Path -LiteralPath $Root) {
    if (Get-ChildItem -LiteralPath $Root -Force | Select-Object -First 1) {
        throw "Choose an empty directory for the private .NET CLI: $Root"
    }
}
$manifest = Get-Content "$PSScriptRoot/workload/WorkloadManifest.json" -Raw | ConvertFrom-Json
foreach ($pack in $manifest.packs.PSObject.Properties) {
    $path = "$Feed/$($pack.Name).$($pack.Value.version).nupkg"
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Build or supply the local workload pack $path" }
}
$sdk = Get-ChildItem "$SourceDotnet/sdk" -Directory | Where-Object Name -match '^11\.0\.1\d\d$' |
    Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1 -ExpandProperty Name
if (!$sdk) { throw 'Install a .NET 11.0.1xx x64 SDK first.' }
$runtime = Get-ChildItem "$SourceDotnet/shared/Microsoft.NETCore.App" -Directory | Where-Object Name -match '^11\.0\.\d+$' |
    Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1 -ExpandProperty Name
if (!$runtime) { throw 'Missing .NET 11 runtime.' }
# Download and verify the compiler before touching the private CLI. A retry reuses completed downloads.
$tools = $null
if (Test-Path -LiteralPath "$bundle/devkitpro.lock.json") {
    if (!$ToolchainCache) { $ToolchainCache = Join-Path $bundle 'downloads' }
    $tools = Join-Path $bundle 'tools'
    & "$bundle/install-toolchain.ps1" -Cache $ToolchainCache -Destination $tools
}
# Copy only the CLI, built-in references and manifests for this band.
# Do not copy system MSI workload registration or modify the source SDK.
New-Item -ItemType Directory -Force $Root | Out-Null
foreach ($file in 'dotnet.exe','LICENSE.txt','ThirdPartyNotices.txt') {
    Copy-Item -LiteralPath "$SourceDotnet/$file" -Destination $Root
}
foreach ($dir in "sdk/$sdk","host/fxr/$runtime","shared/Microsoft.NETCore.App/$runtime",
    "shared/Microsoft.AspNetCore.App/$runtime","shared/Microsoft.WindowsDesktop.App/$runtime",
    "templates/$runtime",'packs/NETStandard.Library.Ref/2.1.0',
    "packs/Microsoft.NETCore.App.Host.win-x64/$runtime","packs/Microsoft.NETCore.App.Ref/$runtime",
    "packs/Microsoft.AspNetCore.App.Ref/$runtime","packs/Microsoft.WindowsDesktop.App.Ref/$runtime") {
    if (Test-Path -LiteralPath "$SourceDotnet/$dir") {
        New-Item -ItemType Directory -Force (Split-Path "$Root/$dir") | Out-Null
        Copy-Item -LiteralPath "$SourceDotnet/$dir" -Destination "$Root/$dir" -Recurse
    }
}
# A private CLI must use the bundle's manifest even if the machine has a newer libnx.
$manifests = 'sdk-manifests/11.0.100'
New-Item -ItemType Directory -Force "$Root/$manifests" | Out-Null
Get-ChildItem -LiteralPath "$SourceDotnet/$manifests" -Directory |
    Where-Object Name -ne 'nativeaot.libnx' |
    Copy-Item -Destination "$Root/$manifests" -Recurse
$dest = "$Root/$manifests/nativeaot.libnx/$($manifest.version)"
New-Item -ItemType Directory -Force $dest | Out-Null
Copy-Item "$PSScriptRoot/workload/WorkloadManifest.*" $dest
# Scope configuration to this PowerShell session. No user or machine environment edits.
@'
$env:DOTNET_ROOT = $PSScriptRoot
$env:DOTNET_ROOT_X64 = $PSScriptRoot
$env:DOTNET_CLI_HOME = Join-Path $PSScriptRoot '.cli-home'
$env:DOTNET_CLI_WORKLOAD_UPDATE_NOTIFY_DISABLE = 'true'
$env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
# The private CLI contains only .NET 11. Allow .NET 10 build helpers such as WindEngine.Pack.
if (!$env:DOTNET_ROLL_FORWARD) { $env:DOTNET_ROLL_FORWARD = 'Major' }
$env:PATH = "$PSScriptRoot;$env:PATH"
'@ | Set-Content -LiteralPath "$Root/activate.ps1" -Encoding utf8NoBOM
. "$Root/activate.ps1"
Push-Location -LiteralPath $Root
try {
    & "$Root/dotnet.exe" workload install libnx --skip-manifest-update --source $Feed
    if ($LASTEXITCODE) { throw 'Local libnx workload installation failed.' }
    if ($tools) {
        $sdkPack = "$Root/packs/NativeAOT.Libnx.Sdk/$($manifest.packs.'NativeAOT.Libnx.Sdk'.version)"
        if (!(Test-Path -LiteralPath "$sdkPack/Sdk/Sdk.props")) { throw "Missing installed SDK at $sdkPack" }
        New-Item -ItemType Directory -Force "$sdkPack/devkitpro" | Out-Null
        Copy-Item "$tools/opt/devkitpro/*" -Destination "$sdkPack/devkitpro" -Recurse -Force
    }
} finally {
    Pop-Location
}
Write-Host "To use this .NET CLI in another PowerShell session run: . '$Root/activate.ps1'"
