# Bonsai Loop Lab — D1 Diagnostics R2

**Revised work package for v0.2.0.** Replaces D1. Original standalone code and integration contract, not an installed runtime or compiled Prism build. Target Windows x64, pinned Prism fork, local Bonsai testbench. No changes to existing GitHub branch or active binary.

## Start here

1. Read `R2-AUDIT.md` for defects corrected and integration gates, `STORAGE-POLICY.md` for exact budget semantics, `ERROR-CATALOGUE.md` for coverage requirements, `IMPLEMENTATION.md` for feature design, and `HATI-HANDOFF.md` for instructions.
2. Run synthetic tests in Python 3.10+ (standard library only). C++17 reference header uses no upstream dependencies. On Windows PowerShell from package root:

```powershell
python -m unittest discover -s tests -v
$env:PYTHONPATH = '.'
python tests/storage_stress.py
python -m diagnostics.cli demo ./demo-runs --mode nan
python -m diagnostics.cli review ./demo-runs RUN-DEMO
```

The demo intentionally injects an error. CLI completion does not mean benchmark PASS; inspect status. Use a unique run ID for repeated demos. Do not point demo at production data. For native compile using GCC/Clang: `c++ -std=c++17 -Wall -Wextra -Werror tests/native_smoke.cpp -o native-smoke` then execute; with MSVC use `/std:c++17 /EHsc /W4`. Windows/CUDA integration is still pending.

| File | Purpose |
|---|---|
| `diagnostics/core.py` | Bounded finite-worker capture, mandatory journal, watchdog, incident and review |
| `diagnostics/storage.py` | Cooperative root lock, cumulative quota, head/tail capture |
| `diagnostics/errors.py` | 68 error codes, native hints, failure signatures, exit decoding |
| `diagnostics/report.py` | Compact human-readable incident report |
| `diagnostics/telemetry.py` | Best-effort system/process counters; GPU sampled by core |
| `diagnostics/validation.py` | Actual execution invariant verification helper |
| `diagnostics/settings.py` | Configurable collector and retry settings mapping |
| `diagnostics/campaign.py` | Immutable manifest, safe follow-up, compact summary |
| `diagnostics/export.py` | Bounded allowlisted compressed diagnostic export |
| `runtime/bonsai_diag.hpp` | C++17 native hook reference; actual pinned-source instrumentation required |
| `ui/diagnostics-panel.js` | Framework-neutral review panel reference |
| `examples/diagnostics-settings.json` | Proposed editable defaults |
| `tests/` | CPU regression suite, storage stress and native smoke |
| `examples/sample-incident.txt` | Actual generated synthetic incident overview |
| `VALIDATION.md`, `TEST-OUTPUT.txt`, `STORAGE-STRESS-OUTPUT.json` | Verified test evidence and residual limitations |

Preserve current upstream copyright/license notices and independent experimental attribution (llama.cpp, ggml, PrismML, AtomicChat Loop4 and relevant research). Compilation is not blocked by distribution prep, distribution is gated on license review. No automatic uploads, memory dumps, production changes, live GPU or desktop automation. Never collect credentials or whole environment. The reference does not patch Prism or implement the resident server and UI automatically. Integrate as specified rather than treating standalone success as production acceptance.
