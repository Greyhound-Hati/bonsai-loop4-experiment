# Acceptance gates — v0.1.0 fixed Loop4

## What was actually verified when preparing this kit

- Official exact upstream commit/release and original model hash were checked via public pages.
- Reviewed pinned source excerpts: qwen35 architecture metadata, trunk loading, normal attention/FFN residuals, generic optional scales, device assignment, physical tensor registration, separate recurrent/KV state handling, Hadamard lookup by original tensor name.
- The old execution-order remapping is replaced by ascending logical layer order and descriptor aliases. The MTP load loop is not entered in Loop4 because non-MTP is enforced and logical `n_layer == n_layer_all`.
- Python fixture tests: 9 passed locally (anchor uniqueness, missing/duplicate anchor rejection, git apply check and apply on synthetic files, wrong directory/pin, link checks, 68-slot mapping). On Windows, symlink tests may skip if permission is absent; the code still checks reparse attributes. These tests are not a complete upstream checkout or C++ build.
- Workflow and scripts prepared, not executed on GitHub or Windows in the preparation environment. Exact checkout patch application, CUDA compiler compatibility, C++ compile/link, Web UI and DLL packaging are outstanding. No inference has been run. No PC modifications have been performed.

## Gate A — remote build

All workflow steps must pass, including the dry-run against the exact upstream commit. Inspect `source.patch`: only `src/llama-hparams.h`, `src/models/qwen35.cpp`, `src/llama-model.cpp` changed. Confirm build provenance and both runtime folders. Refuse unexplained warnings about CUDA architecture, missing UI or unavailable backend. `--version` is a smoke test, not a GPU test.

## Gate B — startup/physical memory

Use the exact original non-MTP model, 2K context, identical settings, single GPU, no existing model server. Verify hashes first, check monitored GPU headroom, start only one server at a time. Capture startup logs and nvidia-smi snapshots for `baseline`, `disabled`, `zero` and `loop4`. Record model-weight GPU/CPU buffer sizes, attention cache, recurrent buffers, graph buffers, GPU memory before/after, core temperature and any errors. Do not confuse logical offload layer count with weight bytes.

- Baseline and disabled should have 64 trunk layers and matching weight buffers. No `Bonsai Loop4` log.
- Zero and Loop4 should report `Bonsai Loop4: 64 physical layers, 68 logical layers, strength 0.000/0.125`. Weight buffer bytes should remain the same for the same offload configuration. Additional recurrent state for three layers, KV state for one layer and graph overhead are expected. Exact byte equality across backends is not assumed; any material weight-buffer increase is a blocker.
- Startup errors, fallback to unwanted CPU weights, repeated GPU OOM, missing GPU backend, or less than 400 MiB sustained free VRAM are failures for this PC's first GPU test. Stop; do not retry by weakening system protections. Temperature and resource readings are not hardware certification.

## Gate C — short deterministic generation

Run this in a separate PowerShell while exactly one experimental server is running. It talks only to the loopback test port. Choose the correct `$Mode` manually; save output under the separate experiment directory, never in the existing model folder.

```powershell
$ErrorActionPreference = 'Stop'
$Mode = 'baseline' # change to disabled, zero, loop4 for each corresponding run
$Out = 'F:\Bonsai-Loop4\test-results'
if (-not (Test-Path -LiteralPath $Out)) { New-Item -ItemType Directory -Path $Out | Out-Null }
if ((Get-Item -LiteralPath $Out -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unsafe results path' }
$Prompts = @('The capital of Belgium is', 'Compute 12 + 7. Answer:', 'A square has four sides. A triangle has', 'Complete the sequence: 2, 4, 8, 16,')
for ($i = 0; $i -lt $Prompts.Count; $i++) {
    $Body = @{ prompt=$Prompts[$i]; n_predict=16; temperature=0; seed=42; n_probs=10; cache_prompt=$false; stream=$false } | ConvertTo-Json
    $Result = Invoke-RestMethod -Uri 'http://127.0.0.1:18081/completion' -Method Post -ContentType 'application/json' -Body $Body -TimeoutSec 120
    $File = Join-Path $Out ("$Mode-$i.json")
    if (Test-Path -LiteralPath $File) { throw 'Result already exists; preserve old evidence' }
    $Result | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $File -Encoding utf8
}
```

Compare baseline vs disabled first. Expect identical greedy tokens except demonstrable numerical near-ties; compare returned probabilities and inspect deviations. Then compare baseline vs zero. Zero-strength should implement the same residual function as baseline, but state allocations/graph kernels may cause rounding differences. A changed answer, material probability drift, invalid values, or any mismatch not explained by measured near-ties is a blocker. Inspect all responses, not just text. The completion endpoint exposes limited probabilities, not necessarily full logits; if these are absent, this is only a smoke test, not numerical certification. Do not invent an error tolerance after seeing results. Full-logit comparison and repeatability calibration are required for a stronger acceptance claim. Do not treat successful HTTP responses as proof of cache correctness.

## Gate D — state correctness

After short controls pass, repeat the same prompt with `cache_prompt=false`, then a controlled shared-prefix test with `cache_prompt=true`. Compare results for the same inputs with and without caching (allow measured numerical near-ties, not unexplained semantic drift). Test two short multi-turn chats in llama-ui, new chat/reset and restart. Compare prefix/chunking paths and confirm no crashes or leakage between sessions. No saved KV/session files across configurations.

## Gate E — AtomicChat reference parity (required before claiming reproduction)

Obtain the exact published AtomicChat Loop4 reference, verify its published hash and source revision, and run it using a stock compatible runtime under the same decoding settings. The initial strict launcher is intentionally restricted to the pinned original model, so it does not yet include a reference launch mode. A separate reviewed reference launcher/configuration will be needed. On an 8 GB GPU, the duplicated-weight reference may not fit with equivalent offload; do not force it. If necessary use a larger GPU for both comparisons. Compare probability distributions on fixed prefixes and a longer fixed corpus, including perplexity, with tolerances established from baseline repeat runs before evaluation. Residual scaling of FP16 coefficients vs output activations and kernel differences can cause small deviations. Until this passes, describe the patch as a proposed reproduction, not equivalent or validated.

## Gate F — performance/quality (not part of first startup)

Only after A–E pass: grow context gradually under monitored headroom, compare time, throughput, memory, reasoning length and accuracy on held-out objective tasks. Compare equal time/compute where possible. Do not use the unverified Gaberil translation as objective ground truth. No MTP, other models, arbitrary ranges, integration or public binary release in v0.1.0.
