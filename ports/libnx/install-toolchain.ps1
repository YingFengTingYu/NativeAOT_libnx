#requires -Version 7
param(
    [string]$Cache = "$PSScriptRoot/../../artifacts/libnx/downloads",
    [string]$Destination = "$PSScriptRoot/../../artifacts/libnx/tools"
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
New-Item -ItemType Directory -Force $Destination, $Cache | Out-Null
foreach ($item in (Get-Content "$PSScriptRoot/devkitpro.lock.json" -Raw | ConvertFrom-Json)) {
    $name = [IO.Path]::GetFileName(([Uri]$item.url).AbsolutePath)
    $file = Join-Path $Cache $name
    if (!(Test-Path -LiteralPath $file) -or (Get-FileHash -LiteralPath $file).Hash -ne $item.sha256) {
        Write-Host "Downloading $name"
        Invoke-WebRequest -Uri $item.url -OutFile "$file.partial" -MaximumRetryCount 3
        if ((Get-FileHash -LiteralPath "$file.partial").Hash -ne $item.sha256) { throw "Invalid SHA-256 for $name" }
        Move-Item -LiteralPath "$file.partial" -Destination $file -Force
    }
    tar.exe -xf $file -C $Destination opt
    if ($LASTEXITCODE) { throw "Cannot extract $name. Use a bsdtar with zstd support." }
}
Write-Host "Windows tools in $Destination/opt/devkitpro"
