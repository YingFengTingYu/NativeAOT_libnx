#requires -Version 7
param(
    [Parameter(Mandatory)][string]$EdenCli,
    [Parameter(Mandatory)][string]$Nro,
    [string]$Output = "$PSScriptRoot/../../../artifacts/libnx/eden",
    [string[]]$Expect = @('Hello from C# on net11.0-libnx!'),
    [ValidateRange(1, 3600)][int]$TimeoutSeconds = 240,
    [switch]$WaitForExit
)
$ErrorActionPreference = 'Stop'
$exe = Get-Item -LiteralPath $EdenCli
$inputFile = Get-Item -LiteralPath $Nro
$outputRoot = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
$run = Join-Path $outputRoot ([Guid]::NewGuid().ToString('N'))
foreach ($dir in 'config','log','nand','sdmc','load','dump','tas','screenshots','shader') {
    New-Item -ItemType Directory -Force "$run/user/$dir" | Out-Null
}
# Use a private portable profile so the user's emulator settings stay unchanged.
Copy-Item -LiteralPath $exe.FullName -Destination "$run/eden-cli.exe"
foreach ($license in 'LICENSE.txt','LICENSES') {
    $file = Join-Path $exe.DirectoryName $license
    if (Test-Path -LiteralPath $file) { Copy-Item -LiteralPath $file -Destination $run -Recurse }
}
@"
[Core]
use_multi_core\default=false
use_multi_core=true
[Cpu]
cpu_accuracy\default=false
cpu_accuracy=1
[Renderer]
backend\default=false
backend=1
[Debugging]
log_filter\default=false
log_filter="*:Info"
[Miscellaneous]
flush_line\default=false
flush_line=true
"@ | Set-Content "$run/user/config/sdl2-config.ini" -Encoding utf8NoBOM
$log = "$run/user/log/eden_log.txt"
Get-FileHash -LiteralPath $exe.FullName,$inputFile.FullName | Select-Object Path,Hash |
    ConvertTo-Json | Set-Content "$run/inputs.json"
$process = Start-Process "$run/eden-cli.exe" -WindowStyle Hidden -PassThru -ArgumentList @('-g',('"{0}"' -f $inputFile.FullName)) -RedirectStandardOutput "$run/out.log" -RedirectStandardError "$run/err.log"
$timer = [Diagnostics.Stopwatch]::StartNew()
try {
    while ($timer.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        if (Test-Path -LiteralPath $log -PathType Leaf) {
            try {
                $stream = [IO.File]::Open($log,'Open','Read','ReadWrite, Delete')
                $reader = [IO.StreamReader]::new($stream)
                try { [string]$text = $reader.ReadToEnd() } finally { $reader.Dispose() }
            } catch [IO.IOException] {
                if ($process.HasExited) { throw }
                Start-Sleep -Milliseconds 300
                continue
            }
            if ($text) {
                if ($text -match 'Unhandled exception:|FailFast|System\.InvalidDataException:|NX\.FS\.\w+ FAIL') { throw "Guest failed. See $log" }
                $offset = 0
                foreach ($marker in $Expect) {
                    $offset = $text.IndexOf([string]$marker, [int]$offset, [StringComparison]::Ordinal)
                    if ($offset -lt 0) { break }
                    $offset += $marker.Length
                }
                if ($offset -ge 0) {
                    if ($WaitForExit) {
                        if (!$process.WaitForExit([Math]::Max(1, [int](1000 * ($TimeoutSeconds - $timer.Elapsed.TotalSeconds))))) {
                            throw "No clean exit after completion marker. See $log"
                        }
                        $final = Get-Content -LiteralPath $log -Raw
                        if ($process.ExitCode -ne 0 -or $final -match 'Unhandled exception:|FailFast|System\.InvalidDataException:|<Critical>|NX\.FS\.\w+ FAIL') {
                            throw "Eden exit=$($process.ExitCode). See $log"
                        }
                        Write-Host "Eden exit=$($process.ExitCode)"
                    }
                    Write-Host "PASS $($inputFile.Name) in Eden (Vulkan). See $log"
                    return
                }
            }
        }
        if ($process.HasExited) { throw "Eden exited with $($process.ExitCode) before all markers. See $log" }
        Start-Sleep -Milliseconds 500
    }
    throw "No completion marker after $TimeoutSeconds seconds. See $log"
} finally {
    if (!$process.HasExited) { Stop-Process -InputObject $process }
    $process.Dispose()
}
