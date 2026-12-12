# Bonsai Loop Lab · R2 — Additional inference research

**12 December 2026 | Source-only work package | Target: next v0.2.0 development build**

Independent experiment, not an official PrismML release. This is additive to the latest Loop Lab runtime, automation, D1 diagnostics and UI packages. No change was made to the user's repository, running application, installed runtime, original model or machine. No GPU inference was run. The supplied Python reference modules use only the standard library and are host-tested, not integrated into the real Windows application. The native mechanisms are already present in the pinned upstream tree; no speculative C++ implementation is included or required to expose them.

## Start here

1. Read `HATI-HANDOFF.md` and `docs/IMPLEMENTATION.md`.
2. Read `docs/RESEARCH.md` for evidence, counterevidence and why candidates were selected.
3. Run `python -m unittest discover -s tests -v` from this directory (Python 3.10+ already available to the Python-based D1/testbench implementation; do not install a second runtime just for this package).
4. Copy the `research_ext` modules into the existing testbench package namespace; wire the functions to the current config compiler, case dispatcher, scheduler, diagnostic recorder and UI. Adapt import paths to actual repository structure. No separate runner, server, GUI, storage system or project.
5. Keep all existing v0.1.0 acceptance gates, and complete initial v0.2.0 regression before running experiments. Use existing build and safety infrastructure. The next local validation is owner-controlled. Publication remains gated by licensing.

## Contents

| File | Purpose |
|---|---|
| `research_ext/extension.py` | Strict opt-in config, request mapping, CUDA build flag generation, startup env/argv, calibration argv, manifest, theoretical memory, effective-state checking |
| `research_ext/candidates.json` | Named overlays, controls and capability gates; no full Cartesian matrix |
| `research_ext/catalog.py` | Clone and resolve candidate profiles without mutating baseline |
| `research_ext/bias.py` | Bounded reader for pinned upstream's small GGUF calibration artifact; shape, finite-value and basis verification |
| `research_ext/corpus.py` | Build bounded calibration text from explicit, approved non-benchmark files; exact-hash leakage guard |
| `research_ext/policies.py` | Small public format checker, bounded format repair, evidence reordering, exact-answer consensus heuristic |
| `tests/test_extension.py` | Host-only regression suite (synthetic artifacts, no real model) |
| `docs/IMPLEMENTATION.md` | Integration contract, native build procedure, staged GPU validation, UI/diagnostic acceptance |
| `docs/RESEARCH.md` | Literature and community findings, ranking and limitations |
| `docs/VALIDATION.md` | Host verification and outstanding integration gates |

## Scope and pinned inputs

- Repo: `Greyhound-Hati/bonsai-loop4-experiment`; inspected branch `build/loop4-v0.1.0`, tree `ddf4857bec6982f90bd1da98a4a8b350fac9cb6a`. Its actual files are build-kit scripts and validation, not a fully implemented v0.2.0 GUI/scheduler. The later v0.2.0 plan and D1 handoff were read from the user's saved artifacts. **The integration seams below are contracts, not claims that exact future filenames exist.**
- Upstream PrismML llama.cpp `cefef7c9d1415814ef2d00ca721ee1b8a6984d55`, release `prism-b12368-cefef7c`. CUDA 13.3, Windows x64, SM86, RTX 3070 8 GiB, i7-9700F. Detect actual RAM; never assume upgrade installed.
- Original non-MTP `Ternary-Bonsai-2.5-27B-PTQ1_0.gguf`, revision `28a7093cc25bc151cc2b284c5570f12ce343fdcf`, SHA-256 `929560ec9d37cf3cadd4b00cc87b51c570082a628dd830b4692dc0b2ed18dbbe`. Do not modify the GGUF or download alternate weights. MTP is not part of this experiment.
- Reuse the validated source-lock, compiler, package manifest, verified CUDA DLL archive, isolated directories and baseline. R2 defaults off. No live Hermes source changes or production runtime changes. No new services, external API, GPU UI allocation, Python dependency, model training or novel CUDA kernels.

Credits: upstream llama.cpp/ggml, PrismML, Qwen, AtomicChat and the research authors cited in `docs/RESEARCH.md`. R2 provides original integration helpers rather than importing third-party code or model weights. Retain the repository's existing licensing and attribution obligations. Do not copy upstream source into this package or distribute upstream binaries/derived calibration artifacts until applicable terms are reviewed.
