# Bounded logging and retention policy (R2)

All figures are binary units (KiB = 1024 bytes; MiB = 1024 KiB). The defaults below are recommendations chosen for local overnight experimentation, not limits on context length or inference. They are editable in the testbench setup; changing diagnostics does not modify the tested model configuration. On a low-storage PC the root may reside on another local disk. Avoid logging to an unbounded shared or cloud-synced path.

| Storage class | Default | Overflow behavior |
|---|---:|---|
| Raw stderr | 256 KiB / attempt | Keep head 128 KiB + rolling tail 128 KiB; continue draining and parsing native errors; disclose omitted bytes |
| Model response stdout | 1 MiB / attempt | Keep head/tail; mark `OUTPUT_LIMIT`; do not score incomplete response |
| Optional structured events and sampled telemetry | 256 KiB / attempt | Keep prefix, bounded recent recorder, count dropped events; continue test |
| Mandatory error and lifecycle journal | 512 KiB / attempt | Preserve prior critical records; `DIAG_CRITICAL_LIMIT`, pause campaign if evidence compromised |
| Recent flight recorder | 256 KiB / 4000 records / 60 seconds | Oldest evicted; limited by all three; periodically checkpointed (live file capped at 512 KiB) |
| Incident JSON | 256 KiB | Trim oldest optional context; preserve first/last error and omitted count |
| Incident text | 32 KiB | Bounded overview, references JSON for retained detail |
| Single native record | 16 KiB | Oversized mandatory record rejected; no false success |
| All managed files for campaign | 256 MiB | Pause before admission when reserved worst-case won't fit |
| All managed files across campaigns | 1 GiB | Same; no automatic deletion |
| Minimum volume free reserve | 1 GiB | Gate admission and check during attempt |
| Single incident export input | 8 MiB | Reject over-limit export; zip compressed and temporary-copy room reserved |
| Tensor snapshots / memory dumps | Off | Require explicit request, separate quota and available disk checks before capture |

Default raw + optional + critical stream payload maximum is 2 MiB per attempt. It is **not** the full on-disk attempt cap: manifest, state, result, incident, resources, checkpoint and temporary writes also consume space. The finite reference conservatively reserves 8 MiB per admitted default attempt (`2 × sum of four stream limits + 4 MiB`), covering bounded metadata and transient copies. This is reserved headroom, not preallocated disk usage. Logical byte accounting includes managed files, including previous campaigns under the dedicated root; filesystem allocation overhead, external processes and arbitrary worker-created files are not guaranteed by this calculation. This is not an OS disk quota. All writers must honor the same root lock/budget. Never store models, binaries or unrestricted dumps under the managed diagnostic root. Exports outside the root are checked against destination free space and input cap; host must include their output in a separate managed export budget or count them under the same root.

## Retention and daily use

- Successful attempts usually use much less than their limits; preserve results and mandatory configuration/validation summaries. Optional trace is capped; do not write full hidden states, per-token tensor dumps or repeated full prompts. Preserve relevant recent context on failure. Full optional trace may be unavailable, explicitly disclosed.
- Keep failed attempts immutable and preserve their evidence. Do not automatically delete files or compress/delete originals on a quota hit. UI shows actual root/campaign usage, free reserve, projected next-attempt reservation and paused reason. Offer explicit export/archive/remove of completed campaigns, after user confirmation, or move to a larger diagnostic root. Never remove an active run or delete model files.
- Diagnostic export is compressed, allowlisted, atomic where supported and never overwrites an existing archive. Raw head/tail files are opt-in. Default package includes incident, manifest, config, critical and optional structured events. Review sensitive paths, prompts and native messages before sharing.
- `HeadTail` keeps exact bytes; `.tail` is separate and may begin mid-line/mid-UTF-8 sequence. UI must display a gap and decode with replacement only for raw viewing. Do not concatenate it as a valid complete response. `capture.json` records bytes received, retained and omitted. On collector interruption, live checkpoint/tail is best effort, possibly incomplete; no guaranteed final count. Root locks are cooperative; OS releases on process exit. Never use concurrent noncooperating writers.
- The 1 GiB disk reserve is not a guarantee against simultaneous external writes, storage hardware failure, power loss or a malicious process. Check free space regularly, preserve a small emergency status via host's existing bounded scheduler record, and stop if mandatory storage is unavailable. If no write is possible, show the error on screen/stderr rather than pretend evidence exists. Disk scans occur at admission, every 10 seconds during work, and finalization; volume free space checked about every second. CPU-only reference measurements do not establish benchmark overhead on GPU.

## Size stress result

The supplied `tests/storage_stress.py` deliberately uses a 6 MiB cumulative cap and much smaller per-stream caps than production. The measured result from this package is in `STORAGE-STRESS-OUTPUT.json`: 29 successful attempts, 58,000,000 bytes of generated raw stderr, 1,961,907 managed bytes retained; admission stopped before another worker could run, because remaining space could not guarantee worst-case evidence. The test does not allocate actual gigabytes or fill a volume. It validates noisy-log handling and conservative cumulative admission, not physical filesystem quota or live CUDA behavior.
