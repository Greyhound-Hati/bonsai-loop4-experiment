# Upstream credits and redistribution status

**Independent experimental project by Greyhound-Hati. Not an official PrismML, ggml, llama.cpp or AtomicChat release.**

- [llama.cpp and ggml](https://github.com/ggml-org/llama.cpp) supply the underlying inference engine and tensor library. [Pinned original upstream license](https://github.com/PrismML-Eng/llama.cpp/blob/cefef7c9d1415814ef2d00ca721ee1b8a6984d55/LICENSE); verbatim notice in `UPSTREAM-LICENSE.txt`. Build copies the actual LICENSE from the pinned checkout.
- [PrismML's pinned fork](https://github.com/PrismML-Eng/llama.cpp/tree/cefef7c9d1415814ef2d00ca721ee1b8a6984d55) and [original Bonsai 2.5 27B checkpoint](https://huggingface.co/prism-ml/Ternary-Bonsai-2.5-27B-GGUF/tree/28a7093cc25bc151cc2b284c5570f12ce343fdcf) supply the runtime and separately downloaded model. No model weights distributed.
- [AtomicChat's Loop4 experiment](https://huggingface.co/AtomicChat/Ternary-Bonsai-2.5-27B-Loop4-GGUF) supplies the fixed physical order 0–31, 28–31, 32–63 and 0.125 repeat scale. This project uses shared descriptors and residual output scaling, not AtomicChat's expanded GGUF; numerical equivalence remains unverified.
- [Repeat Your Self II](https://dnhkng.github.io/posts/rys-ii/), [Training-Free Looped Transformers](https://arxiv.org/abs/2605.23872), [Jieqiang Wei's Qwen3.8 experiments](https://jq-wei.github.io/blog/2026/can-repeating-transformer-layers-help/), [LoopCD](https://arxiv.org/abs/2610.02185), [Geiping et al.](https://arxiv.org/abs/2502.05171), and [self-doubt research](https://arxiv.org/abs/2505.23480) inform candidate profiles, Euler blend/hidden contrast and evidence-first prompt. No claim of reproduction or proven benefit on this checkpoint. The original implementation and experimental contributions are distinguished in `IMPLEMENTATION-PLAN.md`.
- [Jimver/cuda-toolkit](https://github.com/Jimver/cuda-toolkit/tree/b8bf9c6c28f8a92fbb04dcfcaee872e60c57462d) and [GitHub Actions](https://github.com/actions) supply build infrastructure, not runtime files.

## Binary distribution not cleared

The default workflow uploads only the source patch, manifest, build information and notice inventory. **Do not upload executables, DLLs, model weights, CUDA package, or Microsoft installers.** Compilation does not constitute licensing clearance or GPU validation. The project inherits the repository's existing project license; this source kit does not change it. Preserve all original copyright and license notices and source obligations.

Before any binary distribution, review exact staged PE imports, link inputs, statically linked components, embedded UI assets, actual dependency versions and applicable terms. Copy verbatim required notices alongside the binary archive. A root MIT license and a filename inventory alone do not establish compliance. Native dependencies include cpp-httplib, nlohmann/json, miniaudio and stb; web assets and UI dependencies need independent exact review.

- [CUDA 13.3 EULA](https://docs.nvidia.com/cuda/archive/13.3.0/eula/index.html). NVIDIA libraries are acquired separately via the [official pinned release](https://github.com/PrismML-Eng/llama.cpp/releases/tag/prism-b12368-cefef7c); verify exclusions and link inputs.
- [Microsoft VS2022 distributable code](https://learn.microsoft.com/en-us/visualstudio/releases/2022/redistribution). Arbitrary Microsoft runtime DLL redistribution is not authorized by compiler use; review actual staged files/imports.
- UI is built from pinned source and lockfile. Resolve the actual bundled modules, fonts/icons and static assets, preserve applicable notices and any required source offers.

Unresolved terms keep binaries on hold. Hati must reconcile this document with the existing branch notices and exact package, not treat it as a distribution approval.
