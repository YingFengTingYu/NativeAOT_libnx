# Local kits include the toolchain. GitHub releases fetch pinned devkitPro packages at installation.
param([string]$Root = "$PSScriptRoot/../../artifacts/libnx", [switch]$ForRelease)
$ErrorActionPreference = 'Stop'
if ($IsLinux -and $ForRelease) { throw 'Linux release download scripts are not implemented; build a local Linux kit.' }
$hostRid = if ($IsLinux) { 'linux-x64' } else { 'win-x64' }
$gcc = if ($IsLinux) { 'aarch64-none-elf-gcc' } else { 'aarch64-none-elf-gcc.exe' }
$jit = if ($IsLinux) { 'libclrjit_universal_arm64_x64.so' } else { 'clrjit_universal_arm64_x64.dll' }
foreach ($required in "devkitpro/devkitA64/bin/$gcc",'runtime/lib/bootstrapper.o','bindings/Libnx.dll',"host/$jit") {
    if (!(Test-Path -LiteralPath "$Root/sdk/$required" -PathType Leaf)) { throw "Missing SDK component $required" }
}
$Root = (Resolve-Path -LiteralPath $Root).Path
$output = if ($ForRelease) { Join-Path $Root 'release' } else { $Root }
New-Item -ItemType Directory -Force "$output/packages" | Out-Null
dotnet pack "$PSScriptRoot/workload/NativeAOT.Libnx.Templates.nuspec" -o "$output/packages"
if ($LASTEXITCODE) { throw 'Template packaging failed' }
# Use explicit paths. NuGet versions differ in which glob prefix they strip.
[xml]$package = Get-Content "$PSScriptRoot/NativeAOT.Libnx.Sdk.nuspec" -Raw
$files = $package.DocumentElement.LastChild
$base = (Resolve-Path "$Root/sdk").Path
foreach ($folder in 'Sdk','bindings','devkitpro','host','licenses','runtime') {
    if (($ForRelease -or $IsLinux) -and $folder -eq 'devkitpro') { continue }
    foreach ($file in (Get-ChildItem -LiteralPath "$base/$folder" -File -Recurse)) {
        $item = $package.CreateElement('file', $files.NamespaceURI)
        $relative = [IO.Path]::GetRelativePath($base, $file.FullName)
        $item.SetAttribute('src', "sdk/$relative")
        $item.SetAttribute('target', $relative)
        [void]$files.AppendChild($item)
    }
}
$spec = Join-Path $Root $(if ($ForRelease) { "NativeAOT.Libnx.Release.nuspec" } else { "NativeAOT.Libnx.Sdk.nuspec" })
$package.Save($spec)
dotnet pack $spec -o "$output/packages"
if ($LASTEXITCODE) { throw 'SDK packaging failed' }

# Bundle just the workload and installer. The target machine supplies its own .NET SDK.
$manifest = Get-Content "$PSScriptRoot/workload/WorkloadManifest.json" -Raw | ConvertFrom-Json
$archive = Join-Path $output "NativeAOT.Libnx.Workload.$hostRid.zip"
$stream = [IO.File]::Open($archive, [IO.FileMode]::Create)
try {
    $zip = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create)
    try {
        $scripts = @('install-workload.ps1','install-libnx.ps1','workload/WorkloadManifest.json','workload/WorkloadManifest.targets')
        if ($IsLinux) { $scripts = @('install-workload-linux.sh','install-toolchain-linux.sh','devkitpro.linux-x64.lock.json','workload/WorkloadManifest.json','workload/WorkloadManifest.targets') }
        if ($ForRelease) { $scripts += @('install-toolchain.ps1','devkitpro.lock.json') }
        foreach ($name in $scripts) {
            if ($name -eq 'install-libnx.ps1') {
                # An embedded installer cannot pin its own ZIP. Keep its private and
                # system entry points offline so neither can fetch the previous kit.
                $version = $manifest.packs.'NativeAOT.Libnx.Sdk'.version
                $local = Get-Content -LiteralPath "$PSScriptRoot/$name" -Raw
                $local = $local -replace '(?m)^[$]release = .+$', ('$$release = ' + "'$version'")
                $local = $local -replace '(?m)^[$]sha256 = .+$', '$$sha256 = $null'
                if (!$local.Contains('$sha256 = $null')) { throw 'Missing local installer marker.' }
                $writer = [IO.StreamWriter]::new($zip.CreateEntry($name).Open(), [Text.UTF8Encoding]::new($false))
                try { $writer.Write($local) } finally { $writer.Dispose() }
                continue
            }
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, "$PSScriptRoot/$name", $name)
        }
        foreach ($pack in $manifest.packs.PSObject.Properties) {
            $name = "packages/$($pack.Name).$($pack.Value.version).nupkg"
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, "$output/$name", $name, [IO.Compression.CompressionLevel]::NoCompression)
        }
    } finally { $zip.Dispose() }
} finally { $stream.Dispose() }
$digest = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
"$digest  $([IO.Path]::GetFileName($archive))" | Set-Content -LiteralPath "$archive.sha256" -Encoding ascii
if ($ForRelease) {
    # Generate the standalone downloader separately so its checksum can pin the completed ZIP.
    $version = $manifest.packs.'NativeAOT.Libnx.Sdk'.version
    $installer = Get-Content -LiteralPath "$PSScriptRoot/install-libnx.ps1" -Raw
    $installer = $installer -replace '(?m)^[$]release = .+$', ('$$release = ' + "'$version'")
    $installer = $installer -replace '(?m)^[$]sha256 = .+$', ('$$sha256 = ' + "'$digest'")
    if (!$installer.Contains($digest) -or !$installer.Contains("'$version'")) { throw 'Missing release pins.' }
    Set-Content -LiteralPath "$output/install-libnx.ps1" -Value $installer -Encoding utf8NoBOM -NoNewline
    $scriptDigest = (Get-FileHash -LiteralPath "$output/install-libnx.ps1" -Algorithm SHA256).Hash.ToLowerInvariant()
    "$scriptDigest  install-libnx.ps1" | Set-Content -LiteralPath "$output/install-libnx.ps1.sha256" -Encoding ascii
}
Write-Host "Workload bundle: $archive ($digest)"
