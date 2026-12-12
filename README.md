# Bonsai Loop4 v0.1.0 — experimental build kit

**Status: source candidate, not a compiled or GPU-validated runtime.** Supersedes the earlier unpinned patch. Do not copy binaries into a working installation. There are no executables or model weights in this source ZIP.

## Fixed inputs

- PrismML fork: https://github.com/PrismML-Eng/llama.cpp
- Release: `prism-b12368-cefef7c` (2026-12-10); exact commit `cefef7c9d1415814ef2d00ca721ee1b8a6984d55`.
- Build: standard GitHub-hosted `windows-2022`, Visual Studio 2022, CUDA Toolkit **13.3.0**, x64 / SM 8.6. Source and actions are pinned; hosted runner image, MSVC/CMake/Node versions and network-delivered dependencies can change. Build provenance is recorded, not claimed bit-for-bit reproducible.
- CUDA 13.3 was selected after reviewing the older CUDA 12.4 compiler constraints. The official same-commit release provides a Windows x64 CUDA 13.3 runtime DLL archive. No driver/toolkit installation is required on the test PC if its existing driver and OS are compatible.
- Original non-MTP PTQ1_0 model: https://huggingface.co/prism-ml/Ternary-Bonsai-2.5-27B-GGUF/blob/28a7093cc25bc151cc2b284c5570f12ce343fdcf/Ternary-Bonsai-2.5-27B-PTQ1_0.gguf — hash in `source-lock.json`. This file is listed as 5.99 GB at the pinned revision.
- Reference: https://huggingface.co/AtomicChat/Ternary-Bonsai-2.5-27B-Loop4-GGUF

## Scope and implementation

The only enabled configuration repeats physical layers 28–31 once (zero-based). The original 64 layers remain in the original GGUF. The loader allocates 68 logical descriptors, loads 64 physical blocks and their optional scales, then moves descriptor references 32–63 to slots 36–67 in descending order and aliases slots 28–31 into slots 32–35. Metadata and device assignments follow the descriptors. The graph still visits logical layers 0–67 in normal ascending order. The repeated three DeltaNet layers and one full-attention layer have separate logical state slots. The two residual updates in the repeated block are scaled by 0.125 (or 0 for the validation control). No modifications to the original model bytes, quantization or CUDA kernels.

The runtime has the same physical pointers for repeated weights; this does not prove that the backend never creates additional buffers. Scaling computed outputs rather than FP16 weight coefficients may introduce small numerical differences. The experiment is restricted to the original dense 64-layer Qwen35 PTQ1_0 non-MTP checkpoint, a single GPU, full layer offload, text generation, no adapters, no speculative decoding. The launcher additionally verifies the exact model SHA-256. Do not generalize to other models or MTP until validated.

## 1. Put the source kit on GitHub (no local build)

Extract the **source ZIP** into a new empty `F:\Bonsai-Loop4-buildkit` folder. This folder must be separate from the compiled test directory `F:\Bonsai-Loop4`. Do not extract into any existing llama.cpp or PrismML folder. There is no need to run the Python or CI scripts locally.

Create a new EMPTY public repository at https://github.com/new, for example `bonsai-loop4-experiment`. Do not add a README or other files when creating it. A public repository with a standard hosted runner normally has free Actions compute under GitHub's applicable terms. Do not enable paid or self-hosted runners. The dedicated build branch can trigger hosted CI; compile evidence is retained for seven days. The hosted workflow does not upload executables or DLLs. No model files or personal configuration belong in the repository.

Use the already installed Git in PowerShell, from a new window:

```powershell
Set-Location -LiteralPath 'F:\Bonsai-Loop4-buildkit'
git init -b main
git add -- .github scripts windows .gitignore README.md VALIDATION.md source-lock.json
git diff --cached --stat
git diff --cached --name-only
```

Review the file list: it should contain only this kit's files. If Git has no identity configured, use a repository-only identity (`git config --local user.name ...` and `git config --local user.email ...`, using your GitHub no-reply address if desired). Do not alter global Git configuration. Then:

```powershell
git commit -m "Experimental fixed Bonsai Loop4 build kit"
git remote add origin https://github.com/YOUR-USERNAME/bonsai-loop4-experiment.git
git push -u origin main
```

Replace `YOUR-USERNAME` with your own GitHub username. GitHub authentication may use your normal Git Credential Manager; this is separate from the AI runtime. A browser-based upload is also possible, but the workflow must be placed at `.github/workflows/build.yml`, including the leading dot. Keep the repository public only if you are comfortable with the source being public. The kit does not contain model weights, secrets, or personal account information.

## 2. Start the remote build when ready

On the repository's Actions tab, choose **Build Bonsai Loop4 (experimental)** → **Run workflow** → branch `main` → **Run workflow**. The job:

1. Fetches the exact upstream commit into `.build-work/prism-src`; runs patch fixture tests and `git apply --check` against the real checkout. No source changes during the dry run.
2. Installs the pinned CUDA development toolkit on the disposable hosted runner, not on your PC. CUDA installer and UI dependencies are third-party network inputs; no elevated local commands are needed.
3. Builds the stock server and stages its binaries, applies the patch to the isolated checkout, then builds and stages the experimental server with the same settings. Both include source-built Web UI; HTTPS and subprocess-based server tools are disabled for this local text experiment. The build reuses an intermediate build directory, but final baseline and experimental executables/DLLs are separately packaged. It checks that both contain the CUDA backend and that `--version` executes on the build runner.
4. Creates a manifest, exact source diff, upstream license and build provenance. Uploads compile evidence only after the build succeeds; no runtime archive is uploaded.

The first real checkout, Windows build and GPU tests have not been performed at kit preparation time. A failed anchor, CUDA install, compilation, UI build, missing DLL or smoke test is a blocker. Do not skip checks, change the commit, use unsupported compiler flags or substitute DLLs. Save the build log to diagnose. The Windows runner may run out of disk/time; if so, adjust the build only after reviewing the failure, without changing your local PC.

## 3. Prepare the separate test folder (only after a successful build)

1. Obtain a separately cleared runtime ZIP. The compile-evidence artifact is not a runtime and must not be used for this step. Extract **directly** into a new `F:\Bonsai-Loop4` folder, not into the source kit or your existing installation.
2. Download the official CUDA runtime DLL ZIP from the exact release: https://github.com/PrismML-Eng/llama.cpp/releases/download/prism-b12368-cefef7c/cudart-llama-bin-win-cuda-13.3-x64.zip . Save the intact ZIP in `F:\Bonsai-Loop4`.
3. Copy an existing matching non-MTP original GGUF, or download from the pinned model page above, into `F:\Bonsai-Loop4\models\Ternary-Bonsai-2.5-27B-PTQ1_0.gguf`. A copy avoids touching any model store. The launcher will reject MTP/abliterated/different revision files rather than guessing. You can compare the SHA-256 using `Get-FileHash -Algorithm SHA256 -LiteralPath ...`.
4. Verify the artifact and official archive before extracting any CUDA DLLs:

```powershell
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath 'F:\Bonsai-Loop4'
.\Check-Package.ps1
if (Test-Path -LiteralPath '.\cuda') { throw 'cuda already exists; use a clean extraction' }
Expand-Archive -LiteralPath '.\cudart-llama-bin-win-cuda-13.3-x64.zip' -DestinationPath '.\cuda'
```

Run the above as a script/block with stop-on-error (`$ErrorActionPreference = 'Stop'`) so a verification failure prevents extraction. Do not reuse a pre-existing runtime folder. The launcher compares extracted CUDA DLL hashes against the verified vendor ZIP before using them. The generated manifest detects corruption and accidental mixing; it is not a publisher signature. Only run binaries built from the reviewed public repository and your own successful workflow. If Windows blocks script execution, inspect the script; do not change machine/user execution policy, disable antivirus or bypass organizational security controls. If Windows is missing a VC runtime DLL or the CUDA driver is incompatible, stop instead of installing or copying random DLLs.

Expected directory layout:

```
F:\Bonsai-Loop4\
  baseline\llama-server.exe and its own DLLs
  loop4\llama-server.exe and its own DLLs
  cuda\... official runtime DLLs
  cudart-llama-bin-win-cuda-13.3-x64.zip
  models\Ternary-Bonsai-2.5-27B-PTQ1_0.gguf
  Start-Test.ps1
  Check-Package.ps1
  Monitor-GPU.ps1
  BUILD-INFO.txt
  SHA256SUMS.json
  source.patch
  source-lock.json
  UPSTREAM-LICENSE.txt
  README.md
  VALIDATION.md
```

## 4. Run controlled tests, not production workloads

Save open work. Close the currently running AI model yourself using its existing normal controls. Nothing here automatically closes other processes. Start the read-only monitor in a second PowerShell window:

```powershell
Set-Location -LiteralPath 'F:\Bonsai-Loop4'
.\Monitor-GPU.ps1
```

Start ONE test in the first window. Each server runs foreground; stop it with Ctrl+C and confirm it is gone before running the next. Commands in required order:

```powershell
.\Start-Test.ps1 -Mode baseline
# After stopping and validating baseline:
.\Start-Test.ps1 -Mode disabled
# After stopping and validating disabled:
.\Start-Test.ps1 -Mode zero
# After stopping and validating zero:
.\Start-Test.ps1 -Mode loop4
```

For each, the browser address is http://127.0.0.1:18081 . Start with the short requests in VALIDATION.md; the web UI is for subsequent interactive tests. Do not connect Hermes or existing apps. The first launch is deliberately small (2048 context, batch/ubatch 64, one slot, default prediction limit 128). Requests can override prediction settings, so do not submit unbounded jobs. The launcher checks the fixed test directory, hashes, inherited configuration, competing llama-server processes, port, GPU identity, free VRAM (7100 MiB minimum at launch) and initial core temperature (below 80 C). If any check fails, stop and inspect; do not weaken thresholds just to make it run. These are conservative screening thresholds, not guarantees. They are not continuously enforced; use the monitor, stop at 85 C, sustained free VRAM below 400 MiB or any instability. No unattended tests initially. No TDR, power, fan, clock, registry, driver, services, shortcuts, global PATH or existing application modifications. CUDA and scratch/cache paths are process-local. `--offline` controls llama.cpp downloads, not an OS-level network sandbox.

## 5. Rollback and limits

Stop only the experimental server (Ctrl+C in its window), close its browser tab and PowerShell, then use your original setup as before. After preserving any logs you want, the new test folder can be deleted manually. Keep the source kit separately if you want to rebuild. Do not mix project DLLs between the two runtime folders or with another installation. No existing files should need restoration. A GPU driver reset, out-of-memory condition, system instability or shared resource contention can nevertheless affect unrelated programs. The launch guard is not a hardware safety certification. Stop on failure; don't increase power limits, modify TDR or disable protections.

## Credits, licenses, and distribution

Bonsai Loop4 is an independent experimental project, not an official PrismML release. This project adds a shared-weight layer-looping patch and build/validation kit to a pinned PrismML fork of llama.cpp and ggml. It credits AtomicChat's Bonsai Loop4 experiment as the experimental reference.

See [upstream credits and third-party notices](THIRD-PARTY-NOTICES.md), the [original pinned upstream license](UPSTREAM-LICENSE.txt), and the [license for this kit's own contribution](LICENSE). A successful hosted build does not authorize publication. The hosted workflow uploads only compile evidence while binary distribution is on hold.

## V2 development branch only

This branch is the separate, Bonsai-only Loop Lab development candidate. Its
paired runtime, scheduler, diagnostic integration and UI validation status are
described in [V2 source integration provenance](docs/v2/PACKAGE-PROVENANCE.md).
For a no-GPU preview on Windows, run
`./benchmark-lab/Start-BenchmarkLab.ps1 -PreviewOnly`. This is not a ready
binary, proof of GPU inference, authorization for unattended campaigns, or a
candidate for merging into main.
