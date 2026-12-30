# Recovery Design

**Stage:** `v_sketch`

---

## 1. Principles

1. PostgreSQL is the source of truth for snapshots, band history, routing records and events.
2. Scoring problems fail closed (refuse). Quota-information problems fail safe (AMBER or stricter).
3. Recovery never introduces a default effort, tier or model.
4. Every replay is deterministic for a given policy version.

## 2. Restart

- On startup the service loads the active policy, validates it, and reads the latest `quota_band_history` row per pool: previous effective band and its entry time. Hysteresis continues from that entry time, so a restart cannot relax a band early.
- Bucket state is read from `tier_bucket_state`; tokens are refilled for the elapsed time, capped at capacity.
- Expired dispatch leases are released; unexpired leases keep counting toward concurrency.
- The degraded-mode journal, if non-empty, is replayed before the service reports ready for active decisions.
- Target: ready within 30 seconds.

## 3. PostgreSQL Outage — Decision: **stricter of AMBER and cached last band** (fail safe, not hard fail closed)

Options considered:

| Option | Behavior | Risk |
| :--- | :--- | :--- |
| Hard fail closed | Refuse every dispatch while Postgres is down | Stops all agent work, including cheap T1/T2 work; turns a storage incident into a delivery outage |
| Use cached last band | Keep the last band | If the cached band is GREEN, caps disappear exactly when quota cannot be observed |
| **Stricter of AMBER and cached last band (chosen)** | GREEN → AMBER; AMBER stays; RED stays RED | Slightly conservative; keeps work flowing at capped tiers |

Justification: the reference governor already treats unreadable quota state as stale, hence AMBER. Choosing the stricter of AMBER and the cached band preserves that behavior and additionally keeps RED if RED was known. Floored work keeps its floor. Records are appended to a local append-only journal (fsynced) with their `decision_id`; when Postgres returns they are replayed idempotently (`ON CONFLICT (decision_id) DO NOTHING`) together with their outbox events. If the journal reaches its configured limit, active decisions are refused with `ledger_unavailable`, because an unrecorded decision would break the audit trail. Shadow mode never refuses.

Quota snapshots cannot be stored during the outage; after recovery the first evaluations may have insufficient history and therefore stay at least AMBER until 3 snapshots spanning 15 minutes exist.

## 4. Stale Snapshots

- Snapshot age > 20 minutes → AMBER, reason `stale_snapshot`.
- Source failures are retried on the next interval; after 3 consecutive failures an alert event is emitted.
- Backfilled snapshots (`source=backfill`) count as history for burn computation, as in the reference.

## 5. Replay

- **Band replay:** recompute band history for a pool and time range from stored snapshots with a chosen policy version; compare with recorded history (regression check after policy changes).
- **Decision replay:** re-evaluate stored routing requests with a chosen policy version to measure the effect of policy changes before activation.
- **Journal replay:** after Postgres recovery, replay degraded-mode records in order.
- **Outbox replay:** re-publish events for a consumer from its checkpoint; consumers deduplicate by `event_id`.
- **Shadow replay:** rebuild parity reports from `shadow_comparisons`.

## 6. Quota Error Recovery

1. Outcome classified as quota error → `quota_backoff`.
2. Wait 5 minutes (caller timer, or Temporal timer via optional adapter).
3. Discard the previous routing decision; re-score with the re-evaluated band; new attempt key suffix `:qbo-N`.
4. After 3 backoffs → `quota_backoff_exhausted`; work returns to its queue for later re-evaluation.

## 7. Policy Rollback

Activating a previous `policy_version` is a configuration change recorded by `PolicyVersionActivated`. Records keep the version they were decided with.
