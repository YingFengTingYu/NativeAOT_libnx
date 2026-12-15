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
