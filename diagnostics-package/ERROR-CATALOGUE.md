# Error catalogue and instrumentation coverage

**68 stable codes.** Codes are an extensible taxonomy, not proof every native source hook is installed. `errors.py` contains the executable catalogue. The finite-worker reference handles structured errors and selected native text hints; the real Windows/Prism adapter must emit the detailed evidence for each applicable condition. Do not mark an unimplemented probe as verified.

| Code | Category | Automatic retry candidate* | Investigation |
|---|---|---|---|
| `CFG_INVALID` | configuration | No | Validate parameter range, type and required combinations. |
| `CFG_MISMATCH` | configuration | No | Inspect expected/observed field differences and runtime configuration source. |
| `CFG_UNSUPPORTED` | configuration | No | Check model architecture, quantization and backend capability. |
| `FEATURE_NOT_EXECUTED` | configuration | No | Check actual execution counters, not graph construction. |
| `FEATURE_UNEXPECTED` | configuration | No | Check disabled feature and baseline execution path. |
| `MODEL_HASH_MISMATCH` | configuration | No | Verify checkpoint fingerprint and source manifest. |
| `MODEL_LOAD_FAILED` | configuration | No | Inspect model header, tensor name, format and loader error. |
| `MODEL_IO_FAILED` | configuration | No | Check file path, permissions and storage read errors. |
| `BUILD_INCOMPATIBLE` | configuration | No | Verify runtime build, ABI, CUDA and model compatibility. |
| `TOKENIZER_MISMATCH` | configuration | No | Compare tokenizer and chat template fingerprints. |
| `MEM_VRAM_OOM` | memory | Yes | Compare allocation size, backend, free VRAM and cache/compute buffer sizes. |
| `MEM_RAM_OOM` | memory | Yes | Compare available system RAM, process commit and requested allocation. |
| `MEM_ALLOC_FAILED` | memory | Yes | Inspect native allocator and memory type; do not assume VRAM. |
| `CACHE_ALLOC_FAILED` | memory | Yes | Inspect requested cache type, size and logical slot count. |
| `GPU_DEVICE_LOST` | gpu | No | Stop campaign; inspect device/driver status before manual restart. |
| `GPU_DRIVER_RESET` | gpu | No | Stop campaign; inspect Windows event logs and device health. |
| `GPU_ILLEGAL_ACCESS` | gpu | No | Stop worker; inspect synchronized diagnostic stage and tensor indices. |
| `GPU_LAUNCH_FAILED` | gpu | No | Check kernel launch parameters, native status and backend. |
| `GPU_BACKEND_UNAVAILABLE` | gpu | No | Check selected backend, driver and build support. |
| `GPU_CUDA_ERROR` | gpu | No | Inspect CUDA error name, numeric code and operation. |
| `GPU_THERMAL_LIMIT` | gpu | No | Check temperatures, clock throttling and cooling; do not reset driver. |
| `NUM_NON_FINITE` | feature | Yes | Find first affected layer/pass/token and compare pre/post finite counts. |
| `TENSOR_SHAPE_MISMATCH` | feature | Yes | Compare expected and observed shapes/types and graph operation. |
| `TENSOR_ALIAS_INVALID` | feature | Yes | Check physical/logical tensor ownership and alias mapping. |
| `LOOP_COUNT_MISMATCH` | feature | Yes | Compare planned vs executed visits, including prefill and decode. |
| `LOOP_ORDER_MISMATCH` | feature | Yes | Inspect physical/logical visit order and execution trace. |
| `COEFFICIENT_MISMATCH` | feature | Yes | Compare requested/effective coefficient, branch and pass. |
| `CACHE_INCONSISTENT` | feature | Yes | Check cache logical positions, recurrent states and commit/rollback. |
| `CACHE_ROLLBACK_FAILED` | feature | Yes | Inspect speculative transaction and sequence positions. |
| `SPEC_INVARIANT_FAILED` | feature | Yes | Compare proposed, accepted, rejected and committed tokens. |
| `LOGITS_INVALID` | feature | Yes | Inspect logits and sampling probabilities before token selection. |
| `TOKEN_INVALID` | feature | Yes | Inspect token ID, vocabulary size and sampler output. |
| `BUDGET_MISMATCH` | feature | Yes | Check effective reasoning/token budget and termination reason. |
| `GRAPH_BUILD_FAILED` | feature | Yes | Inspect graph node, dimensions and backend allocation. |
| `GRAPH_EXEC_FAILED` | feature | Yes | Inspect actual graph execution operation and backend status. |
| `CTX_OVERFLOW` | generation | Yes | Compare context capacity, prompt tokens, reserved generation and occupancy. |
| `GEN_STALLED` | generation | Yes | Inspect last meaningful progress, stage, counters and telemetry. |
| `ATTEMPT_TIMEOUT` | generation | Yes | Compare stage durations and configured deadline. |
| `GEN_PREMATURE_END` | generation | Yes | Inspect stop reason, EOS and requested output budget. |
| `GEN_EMPTY` | generation | Yes | Inspect generation termination reason and response. |
| `OUTPUT_LIMIT` | generation | No | Increase response capture limit or shorten test explicitly; result cannot be validated. |
| `PROC_CRASH` | process | Yes | Inspect native exit status, last stage, stderr and optional crash dump. |
| `PROC_EXIT_NONZERO` | process | No | Inspect exit code and native error; not necessarily a crash. |
| `START_FAILED` | process | No | Inspect executable, arguments, dependency and OS error. |
| `HTTP_TIMEOUT` | process | Yes | Inspect request ID, stage, deadline and server status. |
| `HTTP_CONNECTION_FAILED` | process | Yes | Check owned runtime process and endpoint readiness. |
| `HTTP_BAD_RESPONSE` | process | Yes | Inspect status, response schema and request ID. |
| `REQUEST_ID_MISMATCH` | process | Yes | Check resident server request routing and stale messages. |
| `SERVER_NOT_READY` | process | Yes | Inspect startup stage, health endpoint and native logs. |
| `TEST_ASSERT_FAILED` | test | No | Compare expected and observed assertion; do not restart healthy runtime. |
| `TEST_VALIDATOR_FAILED` | test | No | Fix validator or fixture; result is not a model-quality failure. |
| `TEST_FIXTURE_INVALID` | test | No | Verify test schema, input hash and expected result. |
| `TEST_UNSUPPORTED` | test | No | Record missing capability and exclude from passing results. |
| `PERF_REGRESSION` | test | No | Compare matched baseline, repeats and hardware conditions. |
| `LOG_WRITE_FAILED` | infrastructure | No | Stop campaign; check disk, permissions and collector exceptions. |
| `DISK_BUDGET_EXCEEDED` | infrastructure | No | Stop before next attempt; archive/export or increase limit explicitly. |
| `DISK_SPACE_LOW` | infrastructure | No | Stop safely; free disk space or change diagnostic root. |
| `DIAG_PROTOCOL_ERROR` | infrastructure | No | Check native schema, line integrity and logger version. |
| `DIAG_CRITICAL_LIMIT` | infrastructure | No | Stop safely; mandatory evidence exceeded its budget. |
| `PROCESS_CLEANUP_FAILED` | infrastructure | No | Stop campaign; verify owned process tree is gone. |
| `INTERRUPTED` | infrastructure | No | Preserve incomplete evidence and resume only under the run lock. |
| `UNKNOWN_FAILURE` | infrastructure | No | Inspect primary and secondary evidence; do not assume root cause. |
| `NUM_INSTABILITY` | warning | No | Compare sampled norms against matched baseline. |
| `GEN_REPETITION` | warning | No | Inspect repetition heuristic and task expectations. |
| `TELEMETRY_UNAVAILABLE` | warning | No | Check monitoring tool, sensors and permissions. |
| `TRACE_TRUNCATED` | warning | No | Optional trace exceeded cap; inspect retained head and tail. |
| `VRAM_RESERVE_LOW` | warning | No | Check free VRAM; warning only, not a clamp. |
| `PROGRESS_INVALID` | warning | No | Inspect malformed/non-monotonic progress reports. |

*Candidate only: complete mandatory evidence, no unsafe secondary failure, matching requested configuration, healthy owned runtime/GPU and remaining retry/time/storage budget are required. No retries for unknown future error codes. A matching signature is evidence of recurrence, not proof of root cause.

## Required native / host integration probes

| Boundary | Evidence required to pinpoint failures | Acceptance fixture |
|---|---|---|
| Launch and initialization | Executable hash, build commit, model fingerprint, architecture, quantization, tokenizer/template identity, driver/backend, exit/OS error, dependency | Missing binary, dependency failure, incompatible GGUF, truncated/corrupt model, unreadable file |
| Configuration resolution | Requested/effective values and field diffs, source of override, unsupported combinations, model capabilities | Unknown field, invalid coefficient, disabled feature unexpectedly active, silent clamp |
| Physical/logical layer mapping | Actual logical/physical IDs, loop pass and branch, operation, weight alias identity (opaque IDs), expected/observed visits, sequence digest, prefill/decode split | Off-by-one, wrong order, wrong alias, skipped or duplicate loop |
| Tensor and numerical execution | Source file/line, graph node/op, backend/native status, expected/observed shapes and dtypes, finite counts, min/max/norm, pre/post values summary, sample coverage | Shape mismatch, NaN, Inf, invalid coefficient, zero-norm contrast, overflow/underflow |
| Attention/FFN and blend | Actual residual branch, coefficient, pass, Euler step, contrast projection/normalization, before/after norms, precision | Coefficient applied to wrong branch, no-op zero semantics, unstable blending |
| Cache and state | Logical positions, capacity/used, physical slots, per-visit recurrent state, sequence identity, reset/rollback transaction and committed lengths | Stale cache after config switch, aliasing state, wrong position, partial rollback, cache reuse contamination |
| Speculative decoding | Proposed/accepted/rejected/committed counts, bonus tokens separately, acceptance ratio, rollback state, method and effective enablement | MTP mismatch, off-by-one commit, rejection rollback, disabled speculation still active |
| Generation and sampler | Vocabulary size/token ID, finite logits/probability summary, configured/effective context and reasoning budget, prompt/generated/thinking counts, stop reason, seed, sampler | Invalid logits/token, premature EOS, context overflow, empty generation, pathological repetition, hidden reasoning budget breach |
| CUDA and device | Actual CUDA status/name, native API/op, stream/backend, allocation requested bytes, free/total/peak memory, async detection point vs suspected launch point | Simulated OOM, illegal access, launch failure, lost device, driver reset, thermal throttle; no unsafe hardware fault injection |
| Request/server | Request ID, slot/sequence ID, generation attempt, request stage, timeout type, HTTP status, response schema, native PID/build, last meaningful progress | Port collision, readiness failure, connection reset, malformed/truncated response, stale/cross-request event, response after cancel |
| Benchmark validation | Fixture/input hashes, assertion ID, expected/observed, deterministic evaluator version, tolerance and baseline IDs, warmup/repeat stage, timing scope | Incorrect output, fixture error, evaluator exception, invalid sample, incomparable baseline, throughput/quality regression |
| Storage and scheduler | Root/run/attempt budgets, logical bytes, free disk, reserved worst-case bytes, failed path/op/OS error, queue ID, resume identity, owned process cleanup result | Full quota, disk reserve, permissions, partial JSONL, collector crash, duplicate launch, orphan process, interrupted run, failed export |

## Required incident data for error hooks

Every applicable native hook must fill: `stage`, `feature`, `operation`, `backend`, `native_code`, `source` (relative file and line/build), `request_id`, `logical_layer`, `physical_layer`, `loop_pass`, `token_index`, `message`, `expected`, `observed`. Omit unknown values or use explicit null; the reference C++ helper uses empty/-1 sentinel values. For resource errors include allocation type/bytes and sensor timing; for numeric errors include finite counts and sampling coverage; for assertions include invariant ID and actual observation. Never dump a whole tensor, full prompt, or arbitrary memory by default. Use real backend observations, not graph-build visits. `validation.py` provides a generic invariant validator. Runtime-specific expectation generation and actual probes remain integration work.

## Observability limits

CUDA is asynchronous; an error detected at layer X may have originated earlier. Record detection location and synchronization state, not a fictional causal location. Forensic retries may add selected synchronization and must never be scored as ordinary performance results. A raw upstream text match is a suspected classification, not a confirmed allocator/device root cause. Missing instrumentation must produce UNVERIFIED/UNSUPPORTED or a failed verification as appropriate, never an invented success. No taxonomy can enumerate all future failures; unknown error, unparsed native messages, OS status, and bounded tail remain available.
