# T5-D execution completion - 30 November 2026

Status: IMPLEMENTATION / VALIDATION IN PROGRESS. Issue #111 stays OPEN until production and real-device evidence exists.

## Baseline and source evidence

Secondary main: `9e70729335e8398490c2694df2a083dd429532a1`.
Primary main: `eb7bc4053e07b6a16d678c3b2f28dab3bf3a3f55`.
Both reported tree `b028f4edda3e906ab88f86880dde64a646e6f482`.
Existing execution migration is 0030; current tip is 0031. This change adds 0032 and never edits an applied migration.

Read-only legacy: `binhnxwjfjxm/NPP-Platform@f0a2cd20893f4a3dc912bfbe0d020ff6b251bd0e`,
`docs/operations/phase-6e4-delivery-attempt-decisions.md` and
`docs/operations/phase-6f0-receivable-payment-cod-decisions.md`.
The latter remains PROPOSED, not blanket owner approval.

Provider observation before implementation: Vercel ERP production was READY at
`dpl_5P3pQ9iq5538gLz9UguE4cf7TEXh`, recorded source
`6fa6e4515d732fcdb7af32b147b688c1cc47ec88`.
Prisma returned deployment `cpv_hr9tse7fmzf79nwmzfi1t4nz`, created
`2026-11-30T00:42:46.539Z`, for existing app `cps_gh30k50bvsc0o9298w9leivf`.
These metadata reads are NOT authenticated business smoke or a database migration-history attestation.
Read-only public health verification at `2026-11-30T01:58:21Z`, Actions run `46338028595`,
job `141582806048`: `/health/release` HTTP 200, releaseSha
`5774b51ca980181d817061fb07f5efbb7e9d691f0`; `/health/ready` HTTP 200 `ready`.
This proves the existing runtime is reachable, not that this T5-D completion change is deployed.

## Findings and reproduction

| Severity | Baseline finding | Reproduction / affected paths | Acceptance |
|---|---|---|---|
| P1 | Assigned driver could not start using only driver permissions | `delivery_execution_http.ts:permitted` required dispatcher update/orders rights for start | driver accept/start work without dispatch rights; another driver gets denied |
| P1 | No acceptance or reconciled completion | existing five execution actions had neither fact/API | append-only acceptance and completion; exact snapshot hash, trip/order serialization |
| P1 | Completion would be unsafe without dispatch/line serialization | warehouse dispatch and execution used different lock entry points | common trip-before-order lock; DB denies late sources or lines into completed execution |
| P1 | Full-only COD UI used platform integers | `_handover` in `trip_execution_panel.dart` parsed/folded `int` amounts | explicit actual partial receipt, BigInt math, no custody write-off |
| P2 | Dispatch list only showed plan LOCKED; attempt result was raw enum | `delivery_trip.ts`, planning/driver/panel widgets | derived execution status and Vietnamese labels, read-only print |

No production corruption is asserted. These are source findings and regression targets; test PASS needs actual logs.

## KEEP / ADAPT / MISSING decisions

- KEEP canonical Sales Order, dispatch/preparation, immutable inventory/AR ledgers, receipts and allocations from ERP 0030.
- KEEP actual delivered quantity as AR basis. Physical unsold return restores only actual stock; no fictitious AR credit.
- ADAPT legacy assigned-employee ownership and exact issue-line facts to ERP's account/session/branch/warehouse RBAC. Do not copy legacy gateway tokens, schema, deployment, customer assets or data.
- KEEP ERP repeated append-only delivery attempts with optimistic order revision, cumulative source quantities and price rounding. Legacy 6E.4's single terminal attempt is not copied as a new parallel engine; ERP retries remain new immutable facts, never edits.
- ADD acceptance and completion as facts alongside immutable trip planning. Existing historical departures are not backfilled with fabricated acceptance. New departures require assigned active driver acceptance.
- ADD logistics reconciliation without requiring all credit AR to be paid. Completion never creates stock, receipt, refund or debt write-off. The signed-off snapshot stays unchanged after subsequent canonical office payments.
- ADD branch-scoped `settle` for authorized office receipt after trip close, using the SAME receipt/allocation/AR engine and NO driver COD collection. Driver `collect` remains unavailable after close. Current balances and historical close balances are explicitly distinguished.
- PROPOSED legacy advances, overpayments, refunds/write-offs, automated bank verification, COD discrepancy forgiveness and mandatory deferred-payment policy are NOT silently adopted. Current payment policy and exact actual receipt are preserved; exceptions need separate owner decisions and correction/reversal work.
- This slice does not fabricate a new trip or reassign immutable dispatch lineage. Outstanding physical goods must be actually delivered or returned before close; no automatic inventory correction.

## Codex P1 follow-up: finance is not warehouse staff

Post-close office collection requires branch `finance.payments.record` plus `orders.read`,
not `inventory.read` or a warehouse assignment. Canonical installation/branch/warehouse/trip/order
validation still applies on the server. Finance-only read projection omits inventory lines,
COD custody and the close snapshot. The sales-order detail has a `Thu tiep` entrypoint that resolves
its canonical closed trip server-side, so accountants do not need access to the dispatch workspace.
Local pending commands stay isolated by origin/installation/actor/branch/canonical warehouse/trip;
this namespace fallback does not grant general inventory access. Driver collection, stock returns,
departure and custody handover retain their original permissions.
Regressions cover a genuinely branch-only accountant, foreign scope/stop rejection, no driver COD,
exact receipt replay/recovery and Flutter lost-ACK/account-switch behavior.

## API / invariants

New POST actions under `/v1/delivery/execution/`: `accept`, `complete`, `settle`.
All use existing `If-Match`, `Idempotency-Key`, mutation receipt/audit and recovery.
`complete` additionally requires `reconciliationToken` from a consistent read snapshot.
`delivery.reconcile` is deny-by-default; only owner roles receive the additive grant automatically.
Driver-owned mutations derive account binding server-side; body never selects a driver identity.
Cash handover remains an actual receiver action with partial quantities, not a second customer payment.
Completion serializes all execution and outbound dispatch paths; immutable lines cannot be appended to historical execution headers.
Offline commands persist original actor/scope/key/body/revision. No client-only success. Receipt read-before-retry remains mandatory.

## Validation to run on exact final PR SHA

- Full seven existing quality jobs, no skipped required gate accepted as PASS.
- PostgreSQL fresh/replay, PG17 restore compatibility, canonical migration checksum.
- Acceptance before departure, driver-only grant and wrong-driver isolation.
- Quantity/AR/return reconciliation, partial COD handover, unsettled/stale completion rejection.
- Concurrent two-key close: one commit; lost ACK replay; immutable completion and post-close write denial.
- Post-close office payment: current debt changes; historical snapshot and driver custody do not.
- Flutter mobile action transitions, close-disabled/cancelled dialog, exact large-number printing and escaping.
- Existing reschedule retry/account-switch/stock/sales tests remain enabled.

## Production and release gates

No Preview. No migration/deploy/release is authorized merely by a passing CI.
0032 must run only via `backend/scripts/t5d-0032-codespaces-migration.mjs` on exact approved primary main.
Read-only command: `npm run db:migrate:t5d-close:codespaces -- --check`.
Apply requires separate owner approval `OWNER_APPROVED_T5D_CLOSE_0032_ERP_DB`, actual maintenance,
encrypted durable backup/read-back, isolated PG17 restore+migration rehearsal, precommit reconciliation and after checks.
Do not invent a checksum or reuse 0031's backup as 0032 evidence. Never use direct SQL or CI to migrate production.
New backend requires 0032 before exposing new execution routes; rebuild Compute from exact synced SHA, deploy from Codespaces, verify `/health/release` and `/health/ready` before frontend.
Vercel is manual Production after backend readiness. Android follows `ANDROID_RELEASE_SOP.md`: signed new version, immutable R2 read-back, compatible backend/Worker, approved device canary, latest.json LAST, in-app update for owner and ordinary valid employee.

Remaining release blockers until evidenced: exact-head CI/Codex; owner migration approval + Codespaces run;
backend release read-back; Vercel Production; signed Android/R2/latest gates; authenticated smoke and real-device UAT.
