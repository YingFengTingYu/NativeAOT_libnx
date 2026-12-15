#requires -Version 7
param(
    [string]$DevkitPro,
    [string]$Image = 'nativeaot-libnx-build:11.0.1',
    [ValidateRange(1, 64)][int]$Jobs = 6,
    [switch]$UseExistingImage
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$jit = "$root/artifacts/obj/libnx/jit"
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (!$IsWindows -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') { throw 'Build on Windows x64' }
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vs) { throw 'Install the Visual Studio C++ x64 build tools, CMake and Ninja.' }
if (!$DevkitPro) {
    & "$PSScriptRoot/install-toolchain.ps1"
    $DevkitPro = "$root/artifacts/libnx/tools/opt/devkitpro"
}
$DevkitPro = (Resolve-Path $DevkitPro).Path
Push-Location -LiteralPath $root
try {
    if (!$UseExistingImage) {
        docker build -t $Image -f ports/libnx/Dockerfile ports/libnx
        if ($LASTEXITCODE) { throw 'Docker image build failed' }
    }
    docker run --rm --volume "${root}:/runtime" --workdir /runtime --env "LIBNX_BUILD_JOBS=$Jobs" $Image bash -ec 'bash ports/libnx/build-runtime.sh && bash ports/libnx/generate-interop-list.sh'
    if ($LASTEXITCODE) { throw 'ARM64 runtime build failed' }
    Import-Module "$vs/Common7/Tools/Microsoft.VisualStudio.DevShell.dll"
    Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
    cmake -S src/coreclr -B $jit -G Ninja -DCMAKE_BUILD_TYPE=Release -DCLR_CMAKE_HOST_ARCH=x64 -DCLR_CMAKE_TARGET_ARCH=x64 -DCLR_CMAKE_TARGET_OS=windows -DCLI_CMAKE_FALLBACK_OS=win10
    if ($LASTEXITCODE) { throw 'JIT configure failed' }
    cmake --build $jit --parallel $Jobs --target clrjit_universal_arm64_x64
    if ($LASTEXITCODE) { throw 'JIT build failed' }
    & "$PSScriptRoot/stage.ps1" -DevkitPro $DevkitPro
    dotnet run --project ports/libnx/tests/Abi -c Release
    if ($LASTEXITCODE) { throw 'ABI checks failed' }
    & "$PSScriptRoot/tests/check-link.ps1" -DevkitPro $DevkitPro
    dotnet publish ports/libnx/samples/Hello -c Release -o artifacts/libnx/hello
    if ($LASTEXITCODE) { throw 'Failed to publish Hello' }
    & "$PSScriptRoot/pack.ps1"
} finally {
    Pop-Location
}
