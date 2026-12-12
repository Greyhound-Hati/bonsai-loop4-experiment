# Code and UX audit — revision 2
Scope: inspected r1 HTML/JS/CSS, shell C#/XAML/csproj, bridge helpers, shortcut script, contracts, implementation plan, assets and acceptance documents. R2 rewrites the mock interaction model, adds tests and reusable C# domain logic, preserves design/architecture and backend boundaries. No changes to repository or live hardware.

| Finding | Severity | Revision 2 treatment / remaining gate |
|---|---|---|
| Profile selector shared layer variables across all profiles | High | Per-profile independent draft + protected reference; immutable previous snapshots; browser isolation test. |
| Form values lost on re-render/tab change; click after edit could be lost | High | Model-owned state, explicit typed field change, direct pointer-to-nav regression test; production binding not full-page re-render. |
| Configuration JSON showed only layer excerpt | High | Full requested config, exported snapshot, prior revisions; actual effective runtime still backend-only. |
| Hardcoded layer count/mode options might misrepresent runtime | High | Explicit 64-layer synthetic fixture; native schema/capabilities authoritative; unsupported options disabled. Do not copy fixture enum values into runtime. |
| Profile save, export, settings, diagnostics buttons were toast placeholders | High | In-session demo save, revisions, JSON file downloads, filters, notes, acknowledgement and real mock plan cloning. Actual disk persistence/bridge implementation still native work. |
| Start always disabled; no demonstrated validation/receipt lifecycle | High | Mock preflight, explicit approval, invalidation on draft changes/saved revisions, simulated execution with state-gated pause/resume/stop. Real worker never invoked. |
| Selection and incident reproduction did not carry exact inputs | High | Exact historical snapshots reconstructed into protected fixture profiles, selected suite carried, no auto-start. Native uses actual run manifest. |
| Baseline and disabled could share same config JSON but different runtime | High | Fixture dedup includes runtime identity; production uses canonical effective config+binary/model identity from backend. |
| Hardcoded chart point positions inconsistent with axes | High | Numeric scale and points generated from case fixture; paired deltas, frontier and matched coverage tested. |
| Quality ranking could hide technical failures and regressions | High | Coverage and paired wins/losses/ties; invalid has null not zero; independent confirmation; Pareto only same full cohort. |
| Heatmap could mix different layer widths/pass counts | High | Fixed 4-layer, 2-pass slices; untested explicit; other pass count excluded. |
| Uncertainty could be implied from small screening samples | High | No fabricated interval or confirmed winner; CHARTS.md predeclared method/holdout gates. |
| Severity dropdown/search did not filter, acknowledgement not stored | Medium | Actual synthetic filters and sidecar-style session notes, ack ≠ resolve. |
| No high-contrast resources when custom theme omitted | High | Complete alternative OS-color dictionary and dynamic switch; verify native UIA/high contrast after compilation. |
| Duplicate theme file risked drift | Low | One canonical theme under native project, high contrast separate. |
| Native bridge assumptions unsafe if used directly | High | Document preconditions, explicit IO usings, finite math, async flush; no launch in starter; backend validation/ACL/path/worker ownership still required. |
| Native shell had placeholders, not actual view implementation | High | Still deliberately shell-only; added independently testable native command/coverage/workload/Pareto core, full action matrix, mock fixture and tested UI reference. Do not ship placeholder shell as finished app. |
| Shortcut script can target arbitrary user-supplied exe/ico | Medium | Explicit local invocation + no overwrite; Hati must verify installed TEST path/hash and permissions first. No shortcut creation here. |
| Excessive UI redraw and unbounded result reads risk interference | High | Native virtualization AND paged data, bounded async reads, software mode, only visible summary refresh, benchmark interference acceptance. HTML demo not measurement. |
| Old verification only navigated pages/steps | High | Model assertions + automated browser journeys, chart filter/export checks, layout and keyboard samples; native gates remain pending. |

## Design code decisions
- `model.js`: pure fixture/validation/expansion/comparison; no DOM. `app.js`: UI state and actions; all button handlers explicit, no inline event interpolation of user strings, output escaping, local downloads via Blob. `template.html` CSS shell. `build-preview.py` generates standalone preview; no server or external requests. No runtime execution, no user data, no actual file import/persistence or polling. Prototype deliberately supports simple profile/layer sweeps only; native advanced strategies are capability-gated.
- `BonsaiLoopLab.Core` portable .NET code: state-gating, checked workload, planned unique case comparison, missing/duplicate outcomes, full-cohort Pareto. No WPF/CLI dependencies. `BonsaiLoopLab.Core.Checks`: console assertions without extra test framework. No .NET SDK in review container; static review only, compilation/tests are mandatory next step. It is not a second scheduler or scorer.
- `BonsaiLoopLab.Desktop`: native software-only shell, icon, palette, bridge helpers. Hati must build actual pages, adapter and accessibility, not port DOM code line-for-line. The actual UI must not embed WebView or Chromium. No GPU runtime is part of these tests.
