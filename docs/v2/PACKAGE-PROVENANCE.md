# V2 source integration provenance

V1 parent: `6169ec3d4ce084c64236063d80c6d0cf9c26a8fb`. Branch: `development/v2`. V1 remains unchanged. Phase 2 is development/source verification only: no V2 CUDA run, release ZIP, merge to main, or GPU/overnight execution.

| Input archive | SHA-256 |
| --- | --- |
| Bonsai-Loop-Lab-v0.2.0-buildkit.zip | 71bb19e6d4403f2488f409ff8ed69f77db9f950d21cefa4dcce202ab132d0371 |
| Bonsai-Benchmark-Lab-v0.1.1-reviewed-buildkit.zip | 33e366ad4ae20f297c58ed03853e2ff142c33f006073c4d713355fa00e9e77b9 |
| Bonsai-Loop-Lab-D1-R2-Hardened-Diagnostics.zip | b2c39d0a017f74259ca2a1aa4aa6590bcc3e552e7a1f496ff8e8561a8180d827 |
| Bonsai-Loop-Lab-UI-Work-Package-r2.zip | c91666ef4874f459b86bf4480de2c3e9053aae8107edf6ed0016bd85c17bf446 |
| Bonsai-Loop-Lab-R2-Research-Work-Package.zip | a71ddd60b5e7c13dfc73b8989182ce461c24a7b980f7e63ae012092e62a14c1f |

- Runtime: exact original Prism pin and non-MTP Bonsai model hash retained; parameterized shared-weight visit plan, profiles and direct developer tools. Structurally checked pair-build logic is gated and has no enabled release workflow.
- Scheduler: reviewed 828-case bank and existing Windows process/worker ownership. One canonical runtime profile directory and resolver. Direct tools are not a competing campaign scheduler, and the duplicate fixture resolver has been removed.
- Diagnostics: the existing worker owns campaign quota, aggregate diagnostic storage cap and durable correlated failure records. The review interface uses those actual records, not synthetic fixtures. D1 native hooks mark model load, graph construction and failed physical aliases on the patched path; none of those markers are treated as proof of GPU execution. Device-specific execution probes, integrated auto-retry, all-writer quota audit and clean-up semantics still require qualification.
- UI: existing single test bench and backend remain authoritative. R2 branding/icon and review surfaces feed that UI. The WPF development client uses the same fixed loopback API for preview, explicit start/stop/resume, paired results and correlated diagnostics. The browser client remains a host preview/fallback, not a second worker. The full R2 UX spec and Windows WPF acceptance are outstanding.
- Research: source and unit tests carried forward; all 30 candidates are visible with their prerequisites but disabled and explicitly unverified in both clients. Optional selective CUDA and calibration build switches are wired, without altering the stock baseline. Until runtime capabilities are verified, new backend operations must not be presented as working. The request-exchange adapter now host-tests sampler overlays, public JSON schema, one format-only repair, evidence reordering and bounded exact-integer consensus. It does not activate them from a repository or UI profile. See [R2 capability gates](R2-CAPABILITY-GATES.md). No performance/accuracy claims from fixtures.
