# Read-only verification. Run from the extracted compiled artifact, not the source kit.
$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
function Assert-NoReparse([string]$Path) {
    $i = Get-Item -LiteralPath $Path -Force
    while ($null -ne $i) {
        if (($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Reparse point refused: $($i.FullName)" }
        if ($i -is [IO.FileInfo]) { $i = $i.Directory } else { $i = $i.Parent }
    }
}
Assert-NoReparse $Root
$ManifestPath = Join-Path $Root 'SHA256SUMS.json'
Assert-NoReparse $ManifestPath
$Manifest = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
if ($Manifest.Count -lt 8) { throw 'Incomplete artifact manifest' }
$Listed = @{}
foreach ($f in $Manifest) {
    if ($f.path -notmatch '^[A-Za-z0-9._/-]+$' -or ($f.path -split '/') -contains '..' -or $f.path.StartsWith('/') -or $f.sha256 -notmatch '^[0-9a-f]{64}$') { throw 'Unsafe manifest entry' }
    if ($Listed.ContainsKey($f.path)) { throw 'Duplicate manifest entry' }
    $Listed[$f.path] = $true
    $p = Join-Path $Root $f.path
    Assert-NoReparse $p
    if ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ne $f.sha256) { throw "Hash mismatch: $($f.path)" }
}
foreach ($mode in @('baseline','lab')) {
    $dir = Join-Path $Root $mode
    Assert-NoReparse $dir
    foreach ($f in Get-ChildItem -LiteralPath $dir -Force) {
        if ($f.PSIsContainer -or -not $Listed.ContainsKey("$mode/$($f.Name)")) { throw "Unexpected runtime file: $($f.Name)" }
    }
    foreach ($name in @('llama-server.exe','ggml-cuda.dll')) {
        if (-not $Listed.ContainsKey("$mode/$name")) { throw "Missing $mode/$name" }
    }
}
$CudaZip = Join-Path (Split-Path -Parent $Root) 'cudart-llama-bin-win-cuda-13.3-x64.zip'
Assert-NoReparse $CudaZip
if ((Get-FileHash -LiteralPath $CudaZip -Algorithm SHA256).Hash -ne '1462a050eb4c684921ba51dcc4cc488a036674c3e73e9945ee705b854808d03e') { throw 'CUDA ZIP does not match official release' }
Write-Host 'Artifact hashes and official CUDA ZIP hash match. This does not certify runtime correctness.'
