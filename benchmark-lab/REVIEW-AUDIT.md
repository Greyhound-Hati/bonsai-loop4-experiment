# Bonsai Benchmark Lab v0.1.1 — review audit

## Scope and verdict

Reviewed the actual v0.1.0 source archive, including the 828-question bank, generator, scoring, profile resolver integration, benchmark engine, campaign controller, Windows watchdog/HTTP code and web interface. Retained all 828 case IDs and all 48 profile templates. No extra model benchmark cases were added. Software validation tests are separate from model evaluation. This revision corrects material benchmark-design and implementation issues; it is not a certified Windows release.

## Does each existing suite measure what it claims?

| Suite | Finding / improvement | Remaining limitation |
|---|---|---|
| Mathematics | Removed invalid inventory/group edge cases; independently derive answers from presented facts; stratify four template families. | Short arithmetic and multi-step arithmetic, not broad mathematics. |
| Logic | Label actual chain depth and balance variants; independent ordering oracle. | Small controlled deduction, not open-ended reasoning. |
| Evidence | Verify every mapping and source answer; select reproducible fixtures. | Two-hop synthetic integration, not Gaberil decipherment. |
| Uncertainty | Distinguish sufficient from insufficient evidence; ensure genuinely ambiguous cases have multiple possibilities. | Tests abstention in explicit synthetic cases, not calibrated confidence across all tasks. |
| Convergence | Correct scripted conclusions supported by verifiable records; distinguish baseless challenge from spontaneous reasoning. | Retention is resistance to external doubt; it does not prove internal self-doubt has disappeared. |
| Correction | Script a plausible wrong conclusion and introduce actual evidence of an omitted adjustment. | Measures evidence-based correction, not detection of every real-world bug. |
| Code | Verify short trusted Python snippets using an independent answer oracle; balance families. | Predicting output is code comprehension, not software engineering or generation. No model-generated code executed. |
| Instructions | Explicit typed JSON values and shape; avoid accidentally making instruction compliance a maths task; keep strict score. | Narrow structural constraints, not all forms of instruction-following. |
| Tools | Clear simulated descriptions and required arguments; 18 cases for each of four functions instead of skewed selection. | Simulated selection, not live MCP execution, stateful tool recovery or actual Power BI access. |
| Data/BI | Independent SQLite reference for SQL fixtures; explicit empty-filter semantics, less accidental answer skew (28/72 zero answers reduced to 6 intentional zero cases). | Simple SQL/filter aggregation and DAX-style reasoning; not an actual DAX engine or Power BI model. |
| Planning | Check valid topological orders, not one arbitrary sequence; distinguish actual DAG complexity. | Dependency ordering, not full project planning or work-order quality. |
| Context | Unique records and anchors at approximate early/middle/late positions, varied distractors, actual tokenized input checked against target. | Synthetic retrieval/integration; requested context allocation is not exact input depth. Capacity failures are reported, not wrong answers. |
| Fixed speed | Exact token workloads and measured counts; require matched prompt hashes and counts; separate raw from speculative speed. | API benchmark includes server/sampling effects, not isolated CUDA kernel performance. |
| Speculation | Compare speed only on matching prompts and correct same-length outputs; retain draft acceptance counters. | Acceptance alone is not proof of speedup; workloads differ from complete agent tasks. |
| Cache | Cold/warm pair stays adjacent, actual `cache_n` required before warm improvement is reported. | A controlled repeated-prefix probe, not full multi-turn agent cache behavior. |

## Scientific validity

- Balanced seeded sampling across template families replaces unstratified selection. Overlapping suites request the larger coverage; variants do not silently duplicate cases. The original, diagnostic and holdout sets remain disjoint. They share template families, so held-out cases establish robustness to new instances, not independent task-family generalization. Calibrate difficulty with the original model and do not tune on the held-out split.
- Strict scoring stays primary; only conservatively recognizable complete-answer wrappers or equivalent integer formatting receive secondary format-only credit. Do not mine an answer out of free-form reasoning. Exact copying remains exact. The strict result and formatting-only indicator are retained separately.
- Paired comparisons report wins/losses, paired requests, distinct cases, planned/recorded/scored coverage and failed/skipped/missing cases. Partial results remain visible but are excluded from full-coverage leaders and quality heatmap cells. No significance claim from tiny screening sets; repeats of the same item are not independent samples.
- General quality excludes speed/cache/speculation workloads. Both-correct token differences compare matched correct responses. Reasoning characters are a text proxy; not a token-level semantic self-doubt classifier. Forced caps, a short answer or absent reasoning are not evidence of improved convergence. For deep review, inspect both transcripts for first supported conclusion, unjustified reversals, necessary correction and truncation, then confirm on fresh fixtures.
- Report correct answers per measured inference hour separately from full campaign wall time; do not extrapolate to completed Power BI projects. Baseline drift and disabled control comparisons guard against treating implementation changes as intelligence improvements.
- The revised bank is a new revision. Same IDs do not imply interchangeable data. Start new campaigns with a fresh reference, and preserve old results separately.

## Code and workflow changes

| Area | Revised behavior |
|---|---|
| Planning | Effective configuration deduplication (resolved command/environment and active request settings); balanced question selection; clearer queue differences; estimates account for fixed workload sizes and approximate prefill. |
| Recorder | Shared-reader file access; bounded retry on atomic checkpoint replacement; append records at completion boundaries; quota reservation and bounded emergency metrics; no per-token disk writes. |
| JSON | Anchored primitive parser avoids repeated remaining-document substring allocation; ambiguity/duplicate-key checks retained. No claim of measured speedup. |
| Execution | Reuse exact raw input token IDs per worker; validate returned timing/count fields; keep per-case prompt hashes; preserve cache adjacency; distinguish raw/effective/speculative throughput. |
| Recovery | Version/hash pinned campaign snapshot, unique attempts, explicit clean pause/pending resume only. Unknown worker exit is review-required; safety stops never resume. Throttle ephemeral progress updates and generate CSV at finalization rather than repeatedly rewriting it during inference. |
| Review | Quality, performance and coverage views; partial results visible without leader promotion; per-workload and context-depth comparisons; reference transcript drill-down; export with provenance. |
| Local UI | Guided performance toggles, explicit resolved variations, mock-browser-tested setup and review. No new production dependencies. Bounded HTTP read deadline; actual transport still needs Windows testing. |
| Validation | Independent answer oracle for all existing cases, added software regression assertions, optional in-page mock-browser check; CI runs independent bank audit. Windows watchdog logic retained; acceptance tests not bypassed. |

## Acceptance gates

Executed: six Python tests, independent 828-case audit, original ID comparison, JavaScript parser, mocked Chromium UI interaction, unchanged runtime fixture comparison. See TEST-RESULTS.md. Remaining: real Windows PowerShell host and integration tests, mock API and watchdog fault injection, installed v0.2 API/manifest compatibility, supervised GPU inference/thermal checks, logger overhead and baseline difficulty calibration, then monitored stability before overnight use. A hosted CI pass alone cannot establish GPU safety or quality gains. Hati must fix any failures rather than weaken guards. No runtime/model binaries or new dependencies are distributed in this package. No remote repository changes were made.
