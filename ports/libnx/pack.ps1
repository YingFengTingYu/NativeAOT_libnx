# Local development package. Includes the complete pinned Windows toolchain.
param([string]$Root = "$PSScriptRoot/../../artifacts/libnx")
$ErrorActionPreference = 'Stop'
foreach ($required in 'devkitpro/devkitA64/bin/aarch64-none-elf-gcc.exe','runtime/lib/bootstrapper.o','bindings/Libnx.dll','host/clrjit_universal_arm64_x64.dll') {
    if (!(Test-Path -LiteralPath "$Root/sdk/$required" -PathType Leaf)) { throw "Missing SDK component $required" }
}
dotnet pack "$PSScriptRoot/workload/NativeAOT.Libnx.Templates.nuspec" -o "$Root/packages"
if ($LASTEXITCODE) { throw 'Template packaging failed' }
# Use explicit paths. NuGet versions differ in which glob prefix they strip.
[xml]$package = Get-Content "$PSScriptRoot/NativeAOT.Libnx.Sdk.nuspec" -Raw
$files = $package.DocumentElement.LastChild
$base = (Resolve-Path "$Root/sdk").Path
foreach ($folder in 'Sdk','bindings','devkitpro','host','licenses','runtime') {
    foreach ($file in (Get-ChildItem -LiteralPath "$base/$folder" -File -Recurse)) {
        $item = $package.CreateElement('file', $files.NamespaceURI)
        $relative = [IO.Path]::GetRelativePath($base, $file.FullName)
        $item.SetAttribute('src', "sdk/$relative")
        $item.SetAttribute('target', $relative)
        [void]$files.AppendChild($item)
    }
}
$package.Save([IO.Path]::GetFullPath("$Root/NativeAOT.Libnx.Sdk.nuspec"))
dotnet pack "$Root/NativeAOT.Libnx.Sdk.nuspec" -o "$Root/packages"
if ($LASTEXITCODE) { throw 'SDK packaging failed' }

# Bundle just the workload and installer. The target machine supplies its own .NET SDK.
$Root = (Resolve-Path -LiteralPath $Root).Path
$manifest = Get-Content "$PSScriptRoot/workload/WorkloadManifest.json" -Raw | ConvertFrom-Json
$archive = Join-Path $Root "NativeAOT.Libnx.Workload.win-x64.zip"
$stream = [IO.File]::Open($archive, [IO.FileMode]::Create)
try {
    $zip = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($name in 'install-workload.ps1','workload/WorkloadManifest.json','workload/WorkloadManifest.targets') {
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, "$PSScriptRoot/$name", $name)
        }
        foreach ($pack in $manifest.packs.PSObject.Properties) {
            $name = "packages/$($pack.Name).$($pack.Value.version).nupkg"
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, "$Root/$name", $name, [IO.Compression.CompressionLevel]::NoCompression)
        }
    } finally { $zip.Dispose() }
} finally { $stream.Dispose() }
Write-Host "Local workload bundle: $archive"
