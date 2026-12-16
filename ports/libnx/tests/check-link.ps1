param([string]$DevkitPro = $env:DEVKITPRO)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = (Resolve-Path -LiteralPath $DevkitPro).Path.Replace('\', '/')
$env:DEVKITPRO = $kit
$out = "$root/../../artifacts/libnx/test"
New-Item -ItemType Directory -Force $out | Out-Null
$entries = Import-Csv -LiteralPath "$root/api.tsv" -Delimiter ([char]9)
$symbols = @($entries.entrypoint | Sort-Object -Unique)
if ($symbols.Count -ne $entries.Count -or $entries.Count -ne 4009) { throw 'Unexpected libnx 4.12.0 API set' }
# Require the definition even when --gc-sections would normally discard it.
$accessors = @('dotnet_libnx_addr_g_bsdResult','dotnet_libnx_addr_g_bsdErrno','dotnet_libnx_addr___nxlink_host')
($symbols + $accessors) | ForEach-Object { "-Wl,--require-defined=$_" } | Set-Content "$out/required.rsp" -Encoding ascii
'int main(void) { return 0; }' | Set-Content "$out/main.c" -Encoding ascii
$exe = if ([IO.Path]::DirectorySeparatorChar -eq '\') { '.exe' } else { '' }
& "$kit/devkitA64/bin/aarch64-none-elf-gcc$exe" "-specs=$kit/libnx/switch.specs" -march=armv8-a+crc+crypto -mtp=soft -O2 -fPIE -ffunction-sections -fdata-sections -D__SWITCH__ "-I$kit/libnx/include" "$root/native/inline.c" "$out/main.c" "@$out/required.rsp" "-L$kit/libnx/lib" -lnx -lm -o "$out/api.elf"
if ($LASTEXITCODE) { throw 'Unable to link the libnx API' }
Write-Host "$($symbols.Count) ARM64 functions and $($accessors.Count) data accessors linked"
