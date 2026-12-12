# Native UI action contract — mandatory before shipping
Map these semantic actions to existing adapter/scheduler contracts. Stable `AutomationId` / command names below; don't invent endpoints. Every command has an enabled predicate, outcome and feedback. Mock HTML uses in-session state and synthetic file downloads only. Real app must not call JavaScript from WPF or embed it. `BonsaiLoopLab.Core` gives independent command gating and comparison math (compile/test in Windows CI). Source of truth is backend; a disabled control is not a security boundary.

| Action / view | Enabled when | Effect / success feedback | Failure and recovery |
|---|---|---|---|
| nav / inspect | page or entity exists | route to exact entity ID/revision; focus page title, maintain return link | missing entity shows unavailable, not guessed |
| profile filter / select | library readable | filter stable IDs; preserve other drafts and selected revision | no match empty state, no reset |
| profile edit / loop add/remove | compatible schema, editable draft | update draft, validate typed field and whole profile, mark dirty | preserve raw invalid text; show path/remedy |
| duplicate profile | source readable | new draft based on exact snapshot, editable, separate ID | no mutation of source; conflict if duplicate ID |
| save revision | valid draft, non-protected, expected base hash | immutable revision + authoritative hash, keep previous version | write conflict leaves draft intact, revalidate |
| discard draft | dirty | explicit confirmation then revert to last saved revision | cancel is no-op |
| use candidate / set baseline | saved exact revision, compatible, not same as other role | opens current plan with chosen role; invalidates preflight | incompatible revision flagged, no silent replacement |
| profile JSON/export | readable | export selected exact snapshot/draft with explicit label | file dialog cancel no-op; write error show path/action |
| test search/filter/select | readable manifest | selection IDs persist; count dedup case IDs; split checks | unsupported test shows reason; unknown inventory no fake count |
| suite save/clone/import | valid schema/permissions | versioned suite, source preserved | validation errors; no arbitrary executable test code |
| new/reset/clone plan | workspace available; dirty plan confirmation | new independent draft; clone exact run/repro inputs; invalidate receipt | cancel leaves existing plan |
| plan wizard/tab | draft exists | retain fields, show invalid steps; summary updates | permit navigation to fix errors; start remains disabled |
| expand preview / dry run | plan parse valid | actual scheduler plan receipt, count/duplicates/blockers/estimates | unknown estimate explicit; no truncation; stale receipt invalidated |
| preflight | actual expanded draft valid | validated hash, exact inventory, expiry/freshness, blockers/warnings, acceptance flags | blocker routes to relevant field; approval unavailable |
| approve | current receipt, no blockers | explicit owner acknowledgement incl warnings and unattended scope; frozen hash | any edit/revision/inventory drift invalidates; no inherited approval |
| save/export plan | draft or receipt valid for intended export | save with validity/approval state labelled; export is never start | do not imply approved if draft-only |
| Start | fresh compatible scheduler, no active conflicting GPU owner, frozen current approved plan, acceptance | persist unique command_id once, pending, await durable ack, observe state | timeout UNKNOWN; reconcile existing ID and state; retry same ID only; no spawn storm |
| Pause | Running, fresh, owned, no pending incompatible command | request boundary, show pending until Paused | stale/rejected -> read actual state; not paused until observed |
| Resume | Paused, fresh owned state + guard | pending, worker resumes checkpoint without duplicated attempt | blocked if resource policy fails; never assume running |
| Stop safely | active eligible state + explicit confirmation | pending StopRequested then Stopping then terminal; flush evidence | unknown ack reconciliation; no UI PID kill; escalate only worker-supported path with separate explicit owner authorization |
| Retry/quarantine | supported recoverable error + policy | new attempt ID, original failure retained, no settings changed | unsupported -> explain, repro clone only |
| close UI | always, ordinary close independent worker | stop UI subscriptions/queries, keep scheduler running, show clear detach notice when active | optional save draft prompt; never kill worker as a UI child |
| result filter / baseline | compatible provenance or explicit comparison group | update table, charts, matched counts, export scope; preserve selected IDs | incompatible result shown separately; unavailable metrics null+reason |
| select point/row/case | evidence ID exists | exact config/revision, metric/case, highlight linked view; raw if retained | missing evidence explicitly labelled; no fake transcript |
| follow-up / save candidate | exact historical snapshot, valid eligibility | new draft only, validation split for confirm; explicit new revision | no promotion; unavailable revision blocks or reconstruct from verified evidence |
| export review | selected evidence readable | validated JSON/CSV/HTML per existing generator, provenance/filters/coverage, atomic local write | cancel/partial handled, no upload, no secrets |
| incident search/filter/select | collector evidence readable | preserve event ID; grouped signature, severity/affected run, raw offset | corrupt/missing evidence warning, not silent discard |
| acknowledge/note/resolve | annotation store available | sidecar status/note with author/time; ack ≠ resolve; require evidence for resolve | conflict preserves edit; raw immutable |
| clone reproduction | exact historical inputs/evidence available | new plan with exact failing config/test/seed/conditions + required limitations; never start | missing evidence blocker; no automatic reduction or substitution |
| export incident | explicit scope + redaction preview | local bundle with hashes, known omission/redaction list | no external upload; fail safely on disk/permission |
| settings save | typed values valid, permissions | UI-only prefs, future defaults; running plan unaffected | reject unknown or invalid; never rewrite active config |
| discover/change workspace | no unsafe conflicting context, verified path | register root + inventory, clear stale subscriptions; no model copy | invalid/missing schema, permissions, unknown runtime -> read-only |
| storage preview/archive/delete | explicitly selected owned evidence under validated root | preview exact scope/bytes, confirmation; validate archive before deletion; never model/source | cancel/no delete, record partial outcome, do not traverse symlinks/reparse paths |
| repair TEST shortcut | verified versioned executable/icon, explicit owner action | `-WhatIf`, then create if absent; safe collision refusal | never overwrite production/current shortcut |

## Binding and state machine checklist
- Central observable `WorkspaceViewModel`; page-specific VM scoped to route; `ICommand.CanExecute` and explicit invalidation on draft/validation/worker state changes. Async commands serialize mutations; cancel read work on navigation, not worker. UI never renders fake success before response. `INotifyDataErrorInfo` for per-field errors. Model JSON passthrough preserve unknowns; do not bind raw unknown enums as first option. Use immutable snapshots + generation/version to discard stale async responses. No synchronous HTTP/file enumeration on Dispatcher. Keep domain model independent of WPF and unit-testable.
- Worker bridge use fixed verified executable/script args, no shell interpolation; run non-elevated, bounded async stdout/stderr draining when redirected (avoid deadlock). Detach worker correctly: inherited handles/job lifetime must not tie scheduler to UI. Existing scheduler bootstrap/lock and durable receipt protocol only. `PublishNewJsonAsync` only for validated UI-owned destination with trusted root; validate Windows reserved names, reparse/UNC/path escapes, ACL, TOCTOU policy, file size, schema. Do not treat helper as full security boundary. Existing backend independently validates commands. Never execute arbitrary profile path/args or render logs as executable HTML.
- No polling when not needed, no data duplication, no uncontrolled memory cache. Use existing manifests and incremental index, rebuild on corruption. `GetSnapshot` read-only; active worker sole state mutator. Freshness and pending command independent. No blocking confirmation during overnight run. Native sidecar draft/annotation atomic writes, no raw mutation.
