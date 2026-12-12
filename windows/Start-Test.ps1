[CmdletBinding()]
param([Parameter(Mandatory=$true)][ValidateSet('baseline','disabled','zero','loop4')][string]$Mode)
$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
# A fixed, isolated destination; do not run inside any existing AI install.
if (([IO.Path]::GetFullPath($Root)).TrimEnd('\') -ne 'F:\Bonsai-Loop4') { throw 'Extract the compiled artifact directly to a new F:\Bonsai-Loop4 folder first.' }
& (Join-Path $Root 'Check-Package.ps1')
$Existing = @(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue)
if ($Existing.Count) { throw 'Another llama-server is active. Nothing was stopped. Close it yourself before testing.' }
$Port = 18081
if (@([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | Where-Object Port -eq $Port).Count) { throw "Port $Port occupied; no processes were stopped." }
# Fail rather than inherit existing llama / CUDA tuning or configuration.
$Conflicts = @(Get-ChildItem Env: | Where-Object { $_.Name -match '^(LLAMA_|GGML_|CUDA_|CUBLAS_|PRISM_|BONSAI_LOOP4$)' })
if ($Conflicts.Count) { throw ('Conflicting process environment variables (names only): ' + (($Conflicts | ForEach-Object Name) -join ', ')) }
$Smi = Get-Command nvidia-smi.exe -CommandType Application
$Rows = @(& $Smi.Source --query-gpu=name,memory.free,temperature.gpu --format=csv,noheader,nounits)
if ($LASTEXITCODE -ne 0 -or $Rows.Count -ne 1) { throw 'Expected one readable NVIDIA GPU' }
$Parts = $Rows[0] -split ',' | ForEach-Object { $_.Trim() }
if ($Parts.Count -ne 3 -or $Parts[0] -ne 'NVIDIA GeForce RTX 3070') { throw 'This launcher is limited to the intended RTX 3070 experiment' }
if ([int]$Parts[1] -lt 7100 -or [int]$Parts[2] -ge 80) { throw "Insufficient initial GPU headroom or temperature too high: $($Rows[0])" }
$Model = Join-Path $Root 'models/Ternary-Bonsai-2.5-27B-PTQ1_0.gguf'
# Check-Package defines its function in script scope; define a local path check for the model.
$i = Get-Item -LiteralPath $Model -Force
while ($null -ne $i) {
    if (($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Model path contains a reparse point' }
    if ($i -is [IO.FileInfo]) { $i = $i.Directory } else { $i = $i.Parent }
}
if ((Get-FileHash -LiteralPath $Model -Algorithm SHA256).Hash -ne '929560ec9d37cf3cadd4b00cc87b51c570082a628dd830b4692dc0b2ed18dbbe') { throw 'Model hash mismatch. Use the pinned original non-MTP GGUF.' }
# Verify the CUDA extraction against the verified vendor ZIP before using any DLLs.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$CudaZip = Join-Path $Root 'cudart-llama-bin-win-cuda-13.3-x64.zip'
$CudaDir = Join-Path $Root 'cuda'
if (-not (Test-Path -LiteralPath $CudaDir -PathType Container)) { throw 'Extract the verified CUDA ZIP into the new cuda subfolder first' }
$Archive = [IO.Compression.ZipFile]::OpenRead($CudaZip)
$Expected = @{}
try {
    foreach ($Entry in $Archive.Entries) {
        if ($Entry.Name -notlike '*.dll') { continue }
        $Rel = $Entry.FullName.Replace('\','/')
        if ($Rel -notmatch '^[A-Za-z0-9._/-]+$' -or $Rel.StartsWith('/') -or ($Rel -split '/') -contains '..') { throw 'Unsafe DLL archive entry' }
        $Target = Join-Path $CudaDir $Rel
        $f = Get-Item -LiteralPath $Target -Force
        $j = $f
        while ($null -ne $j) {
            if (($j.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'CUDA path contains a reparse point' }
            if ($j -is [IO.FileInfo]) { $j = $j.Directory } else { $j = $j.Parent }
        }
        $Stream = $Entry.Open()
        $Hasher = [Security.Cryptography.SHA256]::Create()
        try { $Hash = ([BitConverter]::ToString($Hasher.ComputeHash($Stream))).Replace('-','') } finally { $Hasher.Dispose(); $Stream.Dispose() }
        if ((Get-FileHash -LiteralPath $Target -Algorithm SHA256).Hash -ne $Hash) { throw "CUDA DLL hash mismatch: $Rel" }
        $Expected[$f.FullName] = $true
    }
} finally { $Archive.Dispose() }
$Dlls = @(Get-ChildItem -LiteralPath $CudaDir -Recurse -File -Filter '*.dll')
if (-not $Dlls.Count -or $Dlls.Count -ne $Expected.Count) { throw 'Unexpected CUDA DLL count' }
foreach ($f in $Dlls) { if (-not $Expected.ContainsKey($f.FullName)) { throw "Unexpected CUDA DLL: $($f.Name)" } }
$Dirs = @($Dlls | ForEach-Object DirectoryName | Sort-Object -Unique)
if ($Dirs.Count -ne 1 -or -not @($Dlls | Where-Object Name -like 'cudart64*.dll').Count) { throw 'Expected a single directory with CUDA runtime DLLs' }
$Bin = Join-Path $Root $(if ($Mode -eq 'baseline') {'baseline'} else {'loop4'})
$Exe = Join-Path $Bin 'llama-server.exe'
# All env changes are process-only and restored on exit. No setx, registry or driver changes.
$OldPath = $env:PATH
$OldCache = $env:LLAMA_CACHE
$OldCudaCache = $env:CUDA_CACHE_PATH
$OldTemp = $env:TEMP
$OldTmp = $env:TMP
$Scratch = Join-Path $Root 'scratch'
if (-not (Test-Path -LiteralPath $Scratch)) { New-Item -ItemType Directory -Path $Scratch | Out-Null }
if ((Get-Item -LiteralPath $Scratch -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Scratch is a reparse point' }
try {
    $env:PATH = "$Bin;$($Dirs[0]);$env:SystemRoot\System32;$env:SystemRoot"
    $env:LLAMA_CACHE = $Scratch
    $env:CUDA_CACHE_PATH = $Scratch
    $env:TEMP = $Scratch
    $env:TMP = $Scratch
    if ($Mode -eq 'zero') { $env:BONSAI_LOOP4 = '0' }
    if ($Mode -eq 'loop4') { $env:BONSAI_LOOP4 = '0.125' }
    Push-Location $Bin
    try {
        Write-Host "Mode: $Mode. Local only: http://127.0.0.1:$Port . Ctrl+C to stop. Monitor GPU in a second window."
        & $Exe -m $Model -ngl 999 -c 2048 -b 64 -ub 64 -np 1 -n 128 --fit off --spec-type none --offline --jinja --host 127.0.0.1 --port $Port
        if ($LASTEXITCODE -ne 0) { throw "Experimental server exited $LASTEXITCODE; do not retry with larger limits." }
    } finally { Pop-Location }
} finally {
    Remove-Item Env:BONSAI_LOOP4 -ErrorAction SilentlyContinue
    $env:PATH = $OldPath
    $env:LLAMA_CACHE = $OldCache
    $env:CUDA_CACHE_PATH = $OldCudaCache
    $env:TEMP = $OldTemp
    $env:TMP = $OldTmp
}
