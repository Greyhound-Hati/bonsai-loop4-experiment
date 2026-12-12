# Bonsai Loop Lab v0.2.0 — experimental source build kit

This is a candidate source implementation of the revised v0.2.0 plan, for the existing `Greyhound-Hati/bonsai-loop4-experiment` repository. It is not a compiled binary or a proven improvement. See `IMPLEMENTATION-STATUS.md` for precise scope and remaining tests. The pinned source/model/CUDA hashes are unchanged. No model, CUDA or upstream binary is included.

## Hati: build this on a separate branch

Read `HATI-BUILD-INSTRUCTIONS.md` and `IMPLEMENTATION-STATUS.md`. Preserve the existing `build/loop4-v0.1.0` and `main` branches, all artifacts, and the repository's license. Create `build/loop-lab-v0.2.0` from the last v0.1 development commit, overlay this source kit, remove obsolete `windows/Start-Test.ps1` from the **new branch only** if present, and commit all files together. Do not copy the ZIP as a single opaque repo file. Workflow is restricted to that branch and relevant source changes; host-only tests gate expensive CUDA compilation. Never change active v0.1 CI or the user's PC. If the hosted job fails, fix the actual cause on the new branch, preserve pins, do not bypass tests or silently change scope. Do not distribute binaries before exact license review and owner clearance. A subsequent build may be necessary to obtain the cleared runtime because evidence-only uploads do not retain binaries.

## Local extraction (only after successful build, reviewed ZIP, and v0.1 acceptance)

Extract the cleared runtime package directly to a new `F:\Bonsai-Loop4\v0.2.0\`, keeping all its contents including manifest and `baseline`/`lab` DLL directories. Do not overwrite any v0.1 files. It shares the already verified `F:\Bonsai-Loop4\models\Ternary-Bonsai-2.5-27B-PTQ1_0.gguf`, original CUDA archive and verified extracted `F:\Bonsai-Loop4\cuda\` directory. If CUDA has not yet been extracted, follow the verified v0.1 process; do not install CUDA, Visual Studio, Python or any drivers locally. PowerShell 5.1 and built-in .NET are enough. `Add-Type` compiles the small launcher helper in memory; no runtime recompile or compiler installation.

```powershell
Set-Location -LiteralPath 'F:\Bonsai-Loop4\v0.2.0'
.\Check-Package.ps1
.\Initialize-Lab.ps1
.\Start-Lab.ps1 -Profile disabled -DryRun
.\Start-Lab.ps1 -Profile reference
# Ctrl+C, verify exit; then disabled, zero, loop4 in that order
```

Open http://127.0.0.1:18081 in the browser, after readiness. The launcher checks package, model, CUDA DLLs, port, inherited config, GPU identity, available RAM and conservative temperature/VRAM thresholds. It starts only its own server and one read-only nvidia-smi child. Ctrl+C stops its owned processes; no unrelated processes are killed. Start small and keep manual GPU observation during initial acceptance. A reset, OOM or system instability is still possible. No unattended tests without owner acceptance. Localhost is not an OS-level network sandbox.

`Initialize-Lab.ps1` copies immutable profile templates into `F:\Bonsai-Loop4\profiles` if absent; edit those copies or create new `.json` files in that folder. It never overwrites existing copies. Profiles specify startup settings; restart the server to change topology/cache/CUDA. No runtime rebuild. Only supported keys/values allowed; no arbitrary command line or shell eval. The harness logs explicit parameters and model/build hashes. `reference` and `disabled` share deliberately no-cache settings, not exact v0.1 default prompt-cache settings. `reference-upstream-cache` includes the upstream 8192 MiB / 32-checkpoint defaults; may refuse if RAM insufficient. To reproduce v0.1 compare against its own validated logs with matched effective settings.

## Benchmarks

Use small smoke tests only after local acceptance; the `-ApprovedLocalAcceptance` flag confirms this gate, not license clearance. Dry run needs no GPU. Explicitly repeat profile names to obtain ABBA order. No automatic unattended campaign is created.

```powershell
.\Run-Benchmark.ps1 -Profile reference,disabled,zero,loop4 -Suite smoke -Repeats 1 -DryRun
.\Run-Benchmark.ps1 -Profile reference,disabled,disabled,reference -Suite smoke -Repeats 3 -ApprovedLocalAcceptance
# For long output/copy tests, use longer-budget profiles; verify context/VRAM first.
.\Run-Benchmark.ps1 -Profile copy-reference,copy-ngram -Suite copy -Repeats 3 -ApprovedLocalAcceptance
.\Compare-Runs.ps1 -Campaign 'campaign-YYYYMMDDTHHMMSSmmmZ-xxxxxxxx' -Baseline reference -Export
```

Use `-Cache cold` (default, `cache_prompt=false`, check actual cache counts) or `-Cache warm` (cache reuse requested; measure returned counts, not guaranteed). Fixtures are original synthetic prompts, saved once per campaign; exact-answer scoring is intentionally strict. The initial suite is a smoke/screening set, not a scientific benchmark of general intelligence. No live Power BI, Hermes or arbitrary code execution. `-Suite quality`, `copy`, `mixed`, `prefill` offer additional fixtures. Generated text, exposed reasoning and tool calls are retained as complete API response in standard mode; no hidden activations or private internal reasoning. Default profile cap 128 tokens is for initial smoke only; adjust explicitly to test longer reasoning. `quality-reference` / `quality-disabled` have longer context and generation caps. `budget-*` compare caps on a matched context and output budget. Do not run `context-*` profiles before lower lengths pass; 64K is not promised to fit.

Result folders contain exact profile, hashes, fixture copy, request-level timings, hardware samples, bounded startup/tail diagnostics, events and summary. `transcripts.jsonl.gz` contains one response JSON string per request. `metrics` mode omits transcripts; `off` retains mandatory manifest/summary and in-memory aggregate timing only, still runs safety checks. `diagnostic` is not a normal throughput benchmark. Use standard for reasoning evaluation. TTFT and budget-hit are null when not reported; reasoning characters are not reasoning token counts. GPU sampled peaks are lower bounds; metrics exclude cached prompt tokens. No raw text captured from manual browser/Hermes requests. Compression takes place after inference and verifies decompression hash before removing only the redundant raw copy. Interrupted `.partial` artifacts remain; compare refuses incomplete runs. No automatic deletion or retention expiry. Default campaign budget 1 GiB and 2 GiB free-disk reserve, configurable budget; current launcher reserves a conservative response buffer and may refuse before quota is full. Keep approved synthetic fixtures only. Do not use logs to claim a performance or accuracy improvement absent paired local measurements.

## Controls and rollback

Runtime defaults preserve upstream CUDA settings. `prefill_opt`, `graph_opt` and optional fusion settings are `auto` (unset), `on`, `off`. `batch_invariant=false` leaves presence-only variable unset. N-gram modes are exposed only with loops disabled until rollback is validated. No new CUDA kernels, MTP, extra model files, global environment changes, driver/clocks/registry changes, or web UI changes. No silent offload/context clamping; check effective startup log and stop on fallback. Only experiment folder is used. To rollback, stop the owned server and use your existing software unchanged.

Read `VALIDATION.md`, `IMPLEMENTATION-STATUS.md`, `THIRD-PARTY-NOTICES.md` and `IMPLEMENTATION-PLAN.md`. Unverified experimental settings default off.

Inspect saved reasoning without unpacking the whole archive:

```powershell
.\Read-Transcripts.ps1 -Campaign '<campaign-id>' -Run '<run-id>' -TestId 'evidence-2' | ConvertTo-Json -Depth 20
.\Read-Transcripts.ps1 -Campaign '<campaign-id>' -Run '<run-id>' -VerifyAll
```

This streams records and verifies their response hash. The launcher additionally screens a conservative approximate model + KV + recurrent-state + 400 MiB guard budget; it can reject a feasible configuration, and passing is not proof of sufficient workspace. The owner must use a different explicit profile rather than bypassing guards. The estimate uses checkpoint family geometry, not measured allocations.
