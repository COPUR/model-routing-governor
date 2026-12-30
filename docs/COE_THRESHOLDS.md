# Center of Excellence (CoE) Thresholds

**Stage:** `v_sketch`

Thresholds for operational excellence, resilience, performance, exception handling, EU DORA and business continuity. In line with the owner's CoE approach, per-PR CoE review is non-blocking: findings become debt attached to the next work item of the family.

---

## 1. Operational Excellence

| Metric | Threshold |
| :--- | :--- |
| Routing decisions with a recorded score, policy version and rationale | **100%** |
| Decisions made with a default effort, tier or model | **0** (hard invariant) |
| Refusals recorded for unscored dispatches | **100%** |
| Records containing prompt bodies, personal names, locations, host paths or secrets | **0** |
| Configuration changes versioned in `policy_versions` | **100%** |
| Documentation and Gherkin updated in the same PR as behavior changes | **100%** |

## 2. Resilience & Reliability

| Metric | Threshold |
| :--- | :--- |
| Stale or insufficient quota data evaluated as GREEN | **0** |
| Floored work downgraded by a quota cap or budget | **0** |
| Immediate same-tier retries after a quota error | **0** |
| Band relaxation earlier than the 15-minute hysteresis | **0** |
| Snapshot collection success | **≥ 99%** per day |
| Outbox delivery success | **≥ 99.9%** |
| Duplicate records or events on retry/replay | **0** |
| Degraded-mode journal replay completeness after Postgres recovery | **100%** |
| Availability of the decision API (active mode) | **≥ 99.5%** monthly |

## 3. Performance

| Metric | Target | Notes |
| :--- | :--- | :--- |
| Routing decision latency, embedded core (score → decision, no I/O) | **p99 ≤ 5 ms** | Pure computation |
| Routing decision latency, service API including ledger write | **p50 ≤ 10 ms**, **p95 ≤ 25 ms**, **p99 ≤ 50 ms** | Excludes network beyond the local host |
| Spring AI advisor overhead per call | **p99 ≤ 10 ms** embedded | Negligible against model latency |
| Band evaluation per pool | **p99 ≤ 100 ms** | Reads 90 minutes of snapshots |
| Snapshot collection (`agy usage` CLI) | **≤ 20 s** timeout | Every 5 minutes |
| Sustained decision throughput | **≥ 200 decisions/s** per instance | ≥ 10× expected peak |
| Service memory footprint | **≤ 512 MB** heap | Single-VM deployment |

## 4. Exception Handling

- Every external I/O (quota source, Postgres, ONNX load, outbox publish) maps to an `EX-*` code with a bounded timeout.
- No exception path substitutes a default effort or relaxes a band to GREEN.
- Quota errors are separated from quality failures in metrics and recovery.

## 5. DORA & BCP

| Category | Metric | Target |
| :--- | :--- | :--- |
| DORA | Change lead time (PR opened → merged, excl. holds) | Median ≤ 1 day |
| DORA | Change failure rate | ≤ 15% (ratchet ≤ 10%) |
| DORA | MTTR for a governor defect | ≤ 30 min (rollback to previous artifact or policy version) |
| BCP | RPO — process crash | 0 committed records (Postgres WAL) |
| BCP | RPO — disk loss | ≤ 15 min with Postgres backups |
| BCP | RTO — service restart | ≤ 2 min |
| BCP | RTO — Postgres outage | 0 for decisions (degraded mode continues) until journal limit |
| BCP | Degraded operation without any external service | Unlimited, with AMBER-or-stricter band |

## 6. Shadow-Mode Parity Gate (before switch-over)

| Metric | Threshold |
| :--- | :--- |
| Tier agreement with the Python governor | **≥ 99%** over 7 days |
| Band agreement | **≥ 99.5%** |
| Admission (admit/wait) agreement | **≥ 98%** |
| Unexplained disagreements | **0** (each explained or fixed) |

## 7. Per-PR CoE Review (non-blocking)

1. Red-first tests for each changed behavior.
2. No new required runtime dependency (no Redis, broker, external service).
3. No default effort introduced.
4. Anonymity and secret hygiene.
5. Findings recorded as debt on the next work item, not blocking.
