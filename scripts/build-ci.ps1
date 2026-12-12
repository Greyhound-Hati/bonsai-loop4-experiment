# CI-only build, no local dependency installation.
$ErrorActionPreference = 'Stop'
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
    # Smoke test in build directory with runner toolkit in process PATH.
    $SavedPath = $env:PATH
    try {
        $env:PATH = (Join-Path $env:CUDA_PATH 'bin') + ';' + $SavedPath
        Run (Join-Path $Bin 'llama-server.exe') @('--version')
    } finally { $env:PATH = $SavedPath }
}
Run 'cmake' $Flags
Build-And-Stage 'baseline'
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
Build-And-Stage 'loop4'
Copy-Item -LiteralPath (Join-Path $Src 'LICENSE') -Destination (Join-Path $Pkg 'UPSTREAM-LICENSE.txt')
Copy-Item -LiteralPath (Join-Path $Root 'source-lock.json') -Destination $Pkg
Copy-Item -LiteralPath (Join-Path $Root 'README.md') -Destination $Pkg
Copy-Item -LiteralPath (Join-Path $Root 'VALIDATION.md') -Destination $Pkg
Copy-Item -LiteralPath (Join-Path $Root 'windows/Start-Test.ps1') -Destination $Pkg
Copy-Item -LiteralPath (Join-Path $Root 'windows/Check-Package.ps1') -Destination $Pkg
Copy-Item -LiteralPath (Join-Path $Root 'windows/Monitor-GPU.ps1') -Destination $Pkg
# Preserve CMake settings and compiler choice for audit.
Select-String -LiteralPath (Join-Path $Build 'CMakeCache.txt') -Pattern '^(CMAKE_(CUDA|CXX)_COMPILER|CMAKE_GENERATOR|CMAKE_CUDA_ARCHITECTURES|GGML_CUDA|LLAMA_BUILD_UI|LLAMA_USE_PREBUILT_UI)' | ForEach-Object { $_.Line } | Add-Content $Info
$Manifest = @(Get-ChildItem -LiteralPath $Pkg -Recurse -File | Sort-Object FullName | ForEach-Object {
    $Rel = $_.FullName.Substring($Pkg.Length + 1).Replace('\','/')
    [PSCustomObject]@{path=$Rel; sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()}
})
ConvertTo-Json -InputObject $Manifest -Depth 3 | Set-Content -LiteralPath (Join-Path $Pkg 'SHA256SUMS.json') -Encoding utf8
