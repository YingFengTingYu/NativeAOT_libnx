#requires -Version 7.3
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$EdenCli,
    [string]$Output = (Join-Path ([IO.Path]::GetTempPath()) ("Libnx Storage " + [guid]::NewGuid().ToString('N')))
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$exe = (Resolve-Path -LiteralPath $EdenCli).Path
if (Test-Path -LiteralPath $Output) { throw "Choose a new output directory: $Output" }
$Output = (New-Item -ItemType Directory -Path $Output).FullName
Push-Location -LiteralPath $Output
try {
    dotnet new libnx -o "NX Storage"
    $project = "$Output/NX Storage/NX Storage.csproj"
    $sdk = (dotnet msbuild $project -nologo -getProperty:LibnxSdkRoot | Select-Object -Last 1).Trim()
    if (!$sdk) { throw 'Activate the Windows x64 libnx workload first.' }
    $tool = (Resolve-Path -LiteralPath "$sdk/devkitpro").Path
    $bin = "$tool/devkitA64/bin"
    $envPath = $env:Path
    $oldKit = $env:DEVKITPRO
    try {
        $env:DEVKITPRO = $tool
        $env:Path = "$bin;$env:Path"
        $flags = @('-O2','-march=armv8-a+crc+crypto','-mtune=cortex-a57','-mtp=soft','-ftls-model=local-exec','-fPIE','-ffunction-sections','-fdata-sections','-D__SWITCH__',"-I$tool/libnx/include","-specs=$tool/libnx/switch.specs")
        & "$bin/aarch64-none-elf-gcc.exe" @flags "$PSScriptRoot/native.c" "-L$tool/libnx/lib" -lnx -o control.elf
        # switch-tools 1.13.1 otherwise omits the ASET table even with --romfsdir.
        & "$tool/tools/bin/nacptool.exe" --create 'Native Storage' libnx '1.0.0' control.nacp
        & "$tool/tools/bin/elf2nro.exe" control.elf control.nro --nacp=control.nacp "--romfsdir=$PSScriptRoot/romfs"
    } finally {
        $env:Path = $envPath
        $env:DEVKITPRO = $oldKit
    }
    $runner = "$PSScriptRoot/../run-eden.ps1"
    & $runner -EdenCli $exe -Nro ./control.nro -Output ./native -Expect 'NX.FS.NATIVE PASS exit=0' -WaitForExit
    Copy-Item -LiteralPath "$PSScriptRoot/Program.cs" -Destination "NX Storage" -Force
    Copy-Item -LiteralPath "$PSScriptRoot/romfs" -Destination "NX Storage" -Recurse
    dotnet publish $project -c Release -o app
    & $runner -EdenCli $exe -Nro "./app/NX Storage.nro" -Output ./managed -Expect 'NX.FS.MANAGED PASS exit=0' -WaitForExit
    foreach ($test in 'native','managed') {
        Get-Content "$test/*/user/log/eden_log.txt" | Where-Object { $_ -match 'NX\.FS\.' } |
            ForEach-Object { $_ -replace '^.*(?=NX\.FS\.)','' } | Set-Content "$test.txt" -Encoding utf8NoBOM
    }
    Write-Host "Verified native and managed storage. See $Output"
} finally { Pop-Location }
