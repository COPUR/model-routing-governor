# Exception Catalog

**Stage:** `v_sketch`

Every exception has a stable code, owning context, detection and deterministic handling. Recovery playbooks are in [RECOVERY.md](RECOVERY.md).

| Code | Failure mode | Context | Severity | Detection | Handling |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `EX-001` | **Missing effort score / complexity band / role** | Scoring | High | Request validation | **Refuse** the dispatch; write `routing_refusals` with null effort/model/thinking; emit `RoutingRefused`. Never substitute a default. |
| `EX-002` | **Invalid routing table or profile** (missing file, missing pillars, invalid confidence shrink, unsupported effort, model outside allow-list) | Policy | High | Startup and load-time validation | Startup fails for invalid active policy; a request hitting an invalid profile is refused with invalid-routing-attribute. Previous valid policy version stays active if a reload fails. |
| `EX-003` | **Default effort configured anywhere** | Policy | High | Startup scan of configuration and environment | Startup fails with a clear message naming the key. |
| `EX-004` | **Quota source failure** (CLI non-zero exit, timeout, unparsable output) | Quota | Medium | Source adapter error | No snapshot is written; the last snapshot ages; after 20 minutes the band becomes AMBER (`stale_snapshot`). Source failure is counted and alerted after 3 consecutive failures. |
| `EX-005` | **Stale snapshot** (> 20 min) | Quota | Medium | Snapshot age | Raw band AMBER. |
| `EX-006` | **Insufficient history** (< 3 weekly snapshots or span < 15 min in 60 min) | Quota | Medium | Burn computation | Raw band at least AMBER. |
| `EX-007` | **Clock skew or future-dated snapshot** | Quota | Low | Snapshot timestamp > now + 1 min | Ignore the future-dated row; count it; never compute negative ages. |
| `EX-008` | **Quota reset detected inside burn window** (remaining jumps up) | Quota | Low | Remaining increases between consecutive snapshots | Split the burn window at the reset; burn uses only post-reset rows; history counts restart (insufficient history → at least AMBER). |
| `EX-009` | **PostgreSQL unavailable** | Ledger, Quota | High | JDBC connection/timeout errors | Degraded mode: band = stricter of AMBER and cached last band; decisions journaled locally and replayed later; journal full → refuse (see RECOVERY §3). |
| `EX-010` | **Ledger write failure in active mode** | Ledger | High | Insert error | Decision not released; refusal `ledger_unavailable`. |
| `EX-011` | **Ledger write failure in shadow mode** | Ledger | Low | Insert error | Shadow decision still returned; dropped-record counter incremented. |
| `EX-012` | **Quota / 429 error from provider** | Routing | Medium | Outcome classification by quota-error patterns | `quota_backoff`: wait 5 min, discard decision, re-score and re-route with new attempt key; max 3 backoffs, then `quota_backoff_exhausted` and return to queue. Never an immediate same-tier retry; never counted as rework. |
| `EX-013` | **Outcome never reported** (caller crash) | Quota | Medium | Lease `expires_at` passed | Lease released automatically; concurrency slot freed; metric incremented. |
| `EX-014` | **Debt severity lookup unavailable** | Scoring | Medium | Lookup error or missing severity | Treat as escalating (keep the floor) and record `<debt>:unknown`. |
| `EX-015` | **Floored work waiting too long** | Routing | Medium | `waited_seconds` above configured threshold (default 2 h) | Emit `FlooredWorkWaited` alert event for the decision consumer; tier unchanged. |
| `EX-016` | **ONNX support-score model missing, corrupt or unapproved** | Scoring | Low | Artifact load / hash check | Fall back to rule table; `scorer_version=rule-table`; no dispatch delay. |
| `EX-017` | **Outbox relay failure** | Ledger | Medium | Publish error | Retry with capped exponential backoff; events stay durable in `outbox_events`; consumers idempotent by `event_id`. |
| `EX-018` | **Duplicate request** (retry with same `Idempotency-Key`) | Routing | Low | Unique idempotency key | Return the stored decision; no second record, lease or event. |
| `EX-019` | **Shadow caller timeout / service unavailable** | Shadow | Low | Caller-side timeout | Caller proceeds with its own decision; shadow error counted. |
| `EX-020` | **Optional Temporal unavailable** | Adapter | Low | Temporal client errors | Snapshot scheduling falls back to the internal scheduler if configured; otherwise snapshots age into AMBER. Core routing unaffected. |
