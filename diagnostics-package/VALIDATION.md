# R2 validation — executed in the available Linux build environment

- Python: `python -m unittest discover -s tests -v`: **60/60 passed**, see TEST-OUTPUT.txt. This includes the original 20 tests (two expected behaviors intentionally updated: disk gate pre-admission exception and nonzero exit classification) plus 40 new tests of bounded logs, critical saturation, cumulative quotas, watchdog, protocol corruption, native errors, config mismatch, retry signatures, execution validation, telemetry, export, settings and recovery.
- Storage stress: `PYTHONPATH=. python tests/storage_stress.py`: **passed**. 29 successful synthetic attempts; 58,000,000 bytes of stderr generated, 1,961,907 managed bytes retained (about 1.87 MiB). Refused next worker before exhausting 6 MiB cap. See STORAGE-STRESS-OUTPUT.json. Conservative reservation causes an early pause, by design. Actual usage varies with test data. No large files or actual disk exhaustion simulated.
- C++17: `c++ -std=c++17 -Wall -Wextra -Werror tests/native_smoke.cpp -o ...`: **compiled and ran**, three emitted lines parsed as valid JSON. Reference header only, not compiled against Prism/CUDA.
- Review JS: syntax check only with Node (if installed); no browser UI or end-to-end testing here.
- Example: generated real synthetic incident and saved its human-readable report in `examples/sample-incident.txt`. No GPU model used.

## Remaining integration tests (not performed)

Windows/MSVC runtime and Job Object process-tree assignment/cleanup, Windows performance counters and filesystem behavior, CUDA runtime probes including asynchronous errors, pinned-source transforms and integration compilation, resident server request routing and cancellation, source-specific effective settings and feature execution invariants, full UI wiring, actual hardware fault/health behavior, GPU baseline/performance overhead, host-wide quota across other scheduler artifacts and crash dump policy. Actual disk-full or power loss cannot guarantee persistent logs; host must surface failure even if storage is unavailable. Native catalogue coverage is a design/implementation target, not proof every probe exists. No current project source or binaries modified.

The root/campaign budgets apply to cooperating managed writers and logical file bytes. The finite-worker reference does not implement global Windows descendant ownership or resident-server multiplexing; Hati must integrate them. No GPU live acceptance was performed. No full model weights or binary distributions included.
