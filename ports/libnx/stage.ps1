param(
    [string]$Source = (Resolve-Path "$PSScriptRoot/../..").Path,
    [string]$DevkitPro = $env:DEVKITPRO,
    [string]$Jit,
    [string]$Destination = "$PSScriptRoot/../../artifacts/libnx/sdk",
    [switch]$LinkDevkitPro
)
$ErrorActionPreference = 'Stop'
if (!$Jit) {
    $jitName = if ($IsLinux) { 'libclrjit_universal_arm64_x64.so' } else { 'clrjit_universal_arm64_x64.dll' }
    $Jit = "$Source/artifacts/obj/libnx/jit/jit/$jitName"
}
dotnet build "$PSScriptRoot/Libnx" -c Release
if ($LASTEXITCODE) { throw 'Binding build failed' }
foreach ($dir in 'Sdk','bindings','runtime/lib','host','licenses') {
    New-Item -ItemType Directory -Force "$Destination/$dir" | Out-Null
}
Copy-Item "$PSScriptRoot/Sdk/*" "$Destination/Sdk" -Force
Copy-Item "$PSScriptRoot/Libnx/bin/Release/net11.0/Libnx.dll" "$Destination/bindings" -Force
Copy-Item "$PSScriptRoot/Libnx.*targets","$PSScriptRoot/linker-aot.ld","$PSScriptRoot/native/inline.c","$Source/artifacts/libnx/interop/directpinvoke.txt" "$Destination/runtime" -Force
Copy-Item -LiteralPath $Jit -Destination "$Destination/host" -Force
$native = "$Source/artifacts/obj/libnx/runtime"
$libs = Get-ChildItem -LiteralPath $native -Filter '*.a' -File -Recurse
foreach ($name in 'Runtime.WorkstationGC','Runtime.VxsortDisabled','bootstrapperdll','aotminipal','System.Native','System.Security.Cryptography.Native.Libnx','System.IO.Compression.Native','z','zstd','brotlienc','brotlidec','brotlicommon','standalonegc-disabled','eventpipe-disabled') {
    $lib = @($libs | Where-Object Name -eq "lib$name.a")
    if ($lib.Count -ne 1) { throw "Missing or duplicate lib$name.a" }
    Copy-Item -LiteralPath $lib[0].FullName -Destination "$Destination/runtime/lib" -Force
}
Copy-Item "$native/nativeaot/Bootstrap/base/CMakeFiles/bootstrapper.dir/__/main.cpp.obj" "$Destination/runtime/lib/bootstrapper.o" -Force
Copy-Item "$PSScriptRoot/LICENSE.libnx.md","$PSScriptRoot/devkitpro.lock.json","$Source/LICENSE.TXT","$Source/THIRD-PARTY-NOTICES.TXT" "$Destination/licenses" -Force
if ($DevkitPro -and $LinkDevkitPro) {
    $link = "$Destination/devkitpro"
    $resolved = (Resolve-Path -LiteralPath $DevkitPro).Path
    $current = Get-Item -LiteralPath $link -ErrorAction SilentlyContinue
    if (!$current) {
        New-Item -ItemType SymbolicLink -Path $link -Target $resolved | Out-Null
    } elseif ($current.LinkType -ne 'SymbolicLink' -or $current.Target -ne $resolved) {
        throw "Remove the previous toolchain staging path first: $link"
    }
} elseif ($DevkitPro) {
    foreach ($dir in 'devkitA64','libnx','portlibs','tools','licenses') {
        New-Item -ItemType Directory -Force "$Destination/devkitpro/$dir" | Out-Null
        Copy-Item "$DevkitPro/$dir/*" "$Destination/devkitpro/$dir" -Recurse -Force
    }
}
Write-Host "Prepared $Destination"
