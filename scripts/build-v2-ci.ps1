# CI-only build, no local dependency installation.
$ErrorActionPreference = 'Stop'
if ($env:BONSAI_V2_RELEASE_APPROVED -ne 'yes') { throw 'V2 release build is not enabled. Phase 2 only authorizes source and host checks.' }
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') { throw 'Hosted GitHub Actions only' }
$Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if ((Resolve-Path $env:GITHUB_WORKSPACE).Path -ne $Root) { throw 'Workspace mismatch' }
$Work = Join-Path $Root '.build-work'
$Src = Join-Path $Work 'prism-src'
$Build = Join-Path $Work 'build'
$Pkg = Join-Path $Work 'package'
if ((Test-Path $Build) -or (Test-Path $Pkg)) { throw 'Expected fresh build and package directories' }
function Run([string]$Exe, [string[]]$Arguments) {
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Exe failed ($LASTEXITCODE)" }
}
$Lock = Get-Content (Join-Path $Root 'source-lock.json') -Raw | ConvertFrom-Json
$Head = & git -C $Src rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $Head -ne $Lock.prism_commit) { throw 'Wrong source commit' }
if (-not $env:CUDA_PATH) { throw 'CUDA_PATH missing' }
$Nvcc = Join-Path $env:CUDA_PATH 'bin/nvcc.exe'
$CudaVersion = & $Nvcc --version
if ($LASTEXITCODE -ne 0 -or ($CudaVersion -join "`n") -notmatch 'release 13\.3,') { throw 'Wrong CUDA compiler version' }
New-Item -ItemType Directory $Pkg | Out-Null
$Info = Join-Path $Pkg 'BUILD-INFO.txt'
@('Experimental: compilation only; no GPU inference validation.', "Source commit: $Head", "Kit commit: $env:GITHUB_SHA", "Runner image: $env:ImageOS $env:ImageVersion", "Run: $env:GITHUB_SERVER_URL/$env:GITHUB_REPOSITORY/actions/runs/$env:GITHUB_RUN_ID", ($CudaVersion -join "`n")) | Set-Content -Encoding utf8 $Info
(& cmake --version) | Add-Content $Info
(& node --version) | Add-Content $Info
# Both binaries use the same generator, toolchain, UI and settings.
$Flags = @('-S', $Src, '-B', $Build, '-G', 'Visual Studio 17 2022', '-A', 'x64', '-T', "cuda=$env:CUDA_PATH",
    '-DGGML_CUDA=ON', '-DGGML_CUDA_GRAPHS=ON', '-DCMAKE_CUDA_ARCHITECTURES=86', '-DGGML_NATIVE=OFF', '-DBUILD_SHARED_LIBS=ON',
    '-DLLAMA_BUILD_SERVER=ON', '-DLLAMA_BUILD_TOOLS=ON', '-DLLAMA_BUILD_TESTS=OFF', '-DLLAMA_BUILD_EXAMPLES=OFF',
    '-DLLAMA_BUILD_APP=OFF', '-DLLAMA_BUILD_UI=ON', '-DLLAMA_USE_PREBUILT_UI=OFF', '-DLLAMA_OPENSSL=OFF', '-DLLAMA_SUBPROCESS=OFF')
$Flags | Add-Content $Info
function Assert-X64PE([string]$Path) {
    $Stream = [System.IO.File]::OpenRead($Path)
    try {
        $Reader = [System.IO.BinaryReader]::new($Stream)
        if ($Stream.Length -lt 70 -or $Reader.ReadUInt16() -ne 0x5A4D) {
            throw "Not a PE binary: $Path"
        }
        $Stream.Position = 0x3c
        $Offset = $Reader.ReadUInt32()
        if ($Offset -lt 64 -or $Offset + 6 -gt $Stream.Length) {
            throw "Invalid PE header offset: $Path"
        }
        $Stream.Position = $Offset
        if ($Reader.ReadUInt32() -ne 0x00004550 -or $Reader.ReadUInt16() -ne 0x8664) {
            throw "Not an x64 PE binary: $Path"
        }
    } finally { $Stream.Dispose() }
}
function Record-Imports([string]$Path, [string]$Variant) {
    $LinkerLine = Select-String -LiteralPath (Join-Path $Build 'CMakeCache.txt') -Pattern '^CMAKE_LINKER:FILEPATH=' | Select-Object -First 1
    if (-not $LinkerLine) {
        "PE imports not collected for $Variant/$([IO.Path]::GetFileName($Path)): CMAKE_LINKER unavailable" | Add-Content $Info
        return
    }
    $Linker = $LinkerLine.Line.Substring($LinkerLine.Line.IndexOf('=') + 1)
    if (-not (Test-Path -LiteralPath $Linker -PathType Leaf)) {
        "PE imports not collected for $Variant/$([IO.Path]::GetFileName($Path)): linker unavailable" | Add-Content $Info
        return
    }
    $Imports = & $Linker /dump /dependents $Path
    if ($LASTEXITCODE -ne 0) {
        "PE import inspection failed for $Variant/$([IO.Path]::GetFileName($Path)): exit $LASTEXITCODE; package not cleared" | Add-Content $Info
        return
    }
    "PE imports: $Variant/$([IO.Path]::GetFileName($Path))" | Add-Content $Info
    $Imports | Add-Content $Info
}
# Both binaries use the same generator, toolchain, UI and settings.
$Flags = @('-S', $Src, '-B', $Build, '-G', 'Visual Studio 17 2022', '-A', 'x64', '-T', "cuda=$env:CUDA_PATH",
    '-DGGML_CUDA=ON', '-DCMAKE_CUDA_ARCHITECTURES=86', '-DGGML_NATIVE=OFF', '-DBUILD_SHARED_LIBS=ON',
    '-DLLAMA_BUILD_SERVER=ON', '-DLLAMA_BUILD_TOOLS=ON', '-DLLAMA_BUILD_TESTS=OFF', '-DLLAMA_BUILD_EXAMPLES=OFF',
    '-DLLAMA_BUILD_APP=OFF', '-DLLAMA_BUILD_UI=ON', '-DLLAMA_USE_PREBUILT_UI=OFF', '-DLLAMA_OPENSSL=OFF', '-DLLAMA_SUBPROCESS=OFF')
$Flags | Add-Content $Info
function Build-And-Stage([string]$Name) {
    Run 'cmake' @('--build', $Build, '--config', 'Release', '--target', 'llama-server', '--parallel', '2')
    $Bin = Join-Path $Build 'bin/Release'
    if (-not (Test-Path (Join-Path $Bin 'llama-server.exe'))) { throw 'Missing server binary' }
    $Dst = Join-Path $Pkg $Name
    New-Item -ItemType Directory $Dst | Out-Null
    # Keep all project-built DLLs together, but don't redistribute NVIDIA CUDA libraries here.
    $Files = @(Get-ChildItem -LiteralPath $Bin -File | Where-Object { $_.Name -eq 'llama-server.exe' -or ($_.Extension -eq '.dll' -and $_.Name -notmatch '^(cudart|cublas|cufft|curand|cusparse|cusolver|nvrtc|nvJitLink|nvfatbin|nvvm)') })
    foreach ($f in $Files) { Copy-Item -LiteralPath $f.FullName -Destination $Dst }
    if (-not (Test-Path (Join-Path $Dst 'ggml-cuda.dll'))) { throw 'CUDA backend not found; review build, do not mix binaries' }
    foreach ($f in $Files) {
        $Staged = Join-Path $Dst $f.Name
        Assert-X64PE $Staged
        Record-Imports $Staged $Name
    }
    "Compiled and staged $Name (x64 PE verified; runtime execution not tested)." | Add-Content $Info
    Write-Output "Compiled and staged $Name (x64 PE verified; runtime execution not tested)."
}
Run 'cmake' $Flags
Build-And-Stage 'baseline'
# Future opt-in R2 CI policy must only be invoked after release authorization.
# Calibration runs on the unmodified pinned source. Its native behavior still requires GPU acceptance.
if ($env:BONSAI_R2_BUILD_EXPERIMENTS -eq 'yes') {
    Run 'cmake' @('--build', $Build, '--config', 'Release', '--target', 'llama-kv-mean-center', '--parallel', '2')
    $CalibrationExe = Join-Path $Build 'bin/Release/llama-kv-mean-center.exe'
    Assert-X64PE $CalibrationExe
    Copy-Item -LiteralPath $CalibrationExe -Destination (Join-Path $Pkg 'baseline')
    Record-Imports $CalibrationExe 'baseline'
    $Flags += '-DGGML_CUDA_FA_QUANTS=q4_0-q4_0;q8_0-q8_0;f16-f16;bf16-bf16;q4_0-pq2_0m;pq2_0m-pq2_0m;q8_0-q4_0;q4_0-q8_0;q5_0-q5_0;q8_0-q5_0'
}
# Apply exact source patch after reference build. Build dir is outside checkout.
$PatchPath = Join-Path $Pkg 'source.patch'
# Python writes UTF-8 bytes; redirect using cmd to avoid PowerShell encoding conversion.
Push-Location $Root
try {
    cmd /d /c "python scripts\patch_loop4.py --repo .build-work\prism-src --apply > .build-work\package\source.patch"
    if ($LASTEXITCODE -ne 0) { throw 'Patch application failed' }
} finally { Pop-Location }
if ((Get-Item $PatchPath).Length -eq 0) { throw 'Patch is empty' }
Run 'cmake' $Flags
Build-And-Stage 'lab'
Copy-Item -LiteralPath (Join-Path $Src 'LICENSE') -Destination (Join-Path $Pkg 'UPSTREAM-LICENSE.txt')
Copy-Item -LiteralPath (Join-Path $Root 'LICENSE') -Destination (Join-Path $Pkg 'PROJECT-LICENSE.txt')
Copy-Item -LiteralPath (Join-Path $Root 'THIRD-PARTY-NOTICES.md') -Destination (Join-Path $Pkg 'V1-THIRD-PARTY-NOTICES.md')
# Stage the one campaign UI and support data, not design screenshots, tests or cached run results.
$Bench = Join-Path $Pkg 'benchmark-lab'
New-Item -ItemType Directory $Bench | Out-Null
foreach ($f in @('BenchmarkJson.cs','Campaign-Core.psm1','Campaign-Engine.psm1','CampaignGuard.cs','Diagnostics-Bridge.psm1','LocalHttp.cs','Run-Campaign.ps1','Research-Policy.psm1','Runtime-Bridge.ps1','Start-BenchmarkLab.ps1','Start-BenchmarkLab.cmd','base-profile.json','SHA256SUMS.json','THIRD-PARTY-NOTICES.md','README.md')) {
    Copy-Item -LiteralPath (Join-Path $Root ('benchmark-lab/'+$f)) -Destination $Bench
}
foreach ($d in @('web','bank')) { Copy-Item -LiteralPath (Join-Path $Root ('benchmark-lab/'+$d)) -Destination $Bench -Recurse }
Copy-Item -LiteralPath (Join-Path $Root 'desktop/assets/BonsaiLoopLab.ico') -Destination $Bench
$Research = Join-Path $Pkg 'research-r2'
New-Item -ItemType Directory ($Research+'/research_ext') | Out-Null
Copy-Item -LiteralPath (Join-Path $Root 'research-r2/research_ext/candidates.json') -Destination ($Research+'/research_ext')
$Diag = Join-Path $Pkg 'diagnostics-package'
New-Item -ItemType Directory ($Diag+'/examples') | Out-Null
Copy-Item -LiteralPath (Join-Path $Root 'diagnostics-package/examples/diagnostics-settings.json') -Destination ($Diag+'/examples')

Copy-Item -LiteralPath (Join-Path $Root 'source-lock.json') -Destination $Pkg
Copy-Item -LiteralPath (Join-Path $Root 'docs/v2/README.md') -Destination $Pkg
Copy-Item -LiteralPath (Join-Path $Root 'docs/v2/VALIDATION.md') -Destination $Pkg
foreach ($f in Get-ChildItem -LiteralPath (Join-Path $Root 'windows') -File) { Copy-Item -LiteralPath $f.FullName -Destination $Pkg }
foreach ($dir in @('profiles','fixtures')) { Copy-Item -LiteralPath (Join-Path $Root $dir) -Destination (Join-Path $Pkg $dir) -Recurse }
foreach ($doc in @('THIRD-PARTY-NOTICES.md','IMPLEMENTATION-STATUS.md','IMPLEMENTATION-PLAN.md')) { Copy-Item -LiteralPath (Join-Path $Root ('docs/v2/'+$doc)) -Destination $Pkg }
# Capture compiler and toolkit provenance; distribution remains blocked until exact bundled components reviewed.
if (-not (Select-String -LiteralPath (Join-Path $Build 'CMakeCache.txt') -Pattern '^GGML_CUDA_GRAPHS:BOOL=ON$' -Quiet)) { throw 'CUDA graphs were not enabled' }
# Preserve CMake settings and compiler choice for audit.
Select-String -LiteralPath (Join-Path $Build 'CMakeCache.txt') -Pattern '^(CMAKE_(CUDA|CXX)_COMPILER|CMAKE_GENERATOR|CMAKE_CUDA_ARCHITECTURES|GGML_CUDA|LLAMA_BUILD_UI|LLAMA_USE_PREBUILT_UI)' | ForEach-Object { $_.Line } | Add-Content $Info
# Record names of upstream license / notice and UI lockfiles, not a clearance decision.
Get-ChildItem -LiteralPath $Src -Recurse -File | Where-Object { $_.Name -match '^(LICENSE|COPYING|NOTICE)(\.|$)|^package-lock\.json$' -and $_.FullName -notmatch '[\\/](node_modules|\.git)[\\/]' } | ForEach-Object { $_.FullName.Substring($Src.Length+1).Replace('\','/') } | Set-Content -Encoding utf8 (Join-Path $Pkg 'UPSTREAM-NOTICE-INVENTORY.txt')
$Manifest = @(Get-ChildItem -LiteralPath $Pkg -Recurse -File | Sort-Object FullName | ForEach-Object {
    $Rel = $_.FullName.Substring($Pkg.Length + 1).Replace('\','/')
    [PSCustomObject]@{path=$Rel; sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()}
})
ConvertTo-Json -InputObject $Manifest -Depth 3 | Set-Content -LiteralPath (Join-Path $Pkg 'SHA256SUMS.json') -Encoding utf8
