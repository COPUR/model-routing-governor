# Reference Behavior: Python Quota-Aware Routing Governor

**Stage:** `v_sketch`
**Source:** `COPUR/chief-orchestrator` at `63d0fed` — `src/orchestrator/quota_governor.py`, `src/orchestrator/quota_budget.py`, `src/orchestrator/quota_governor_wf.py`, `src/orchestrator/model_routing.py`, `config/routing-table.yaml`, quota handling in `vm_dispatch.py`, `chief_feed.py`, `workflows.py`; PRs **#221** (quota-aware governor), **#222** (insufficient history at least AMBER, backfill), **#224** (floored-tier budgets, severity-gated debt escalation).

The Java product ports this behavior faithfully. Where this sketch deliberately differs, the difference is listed in §9.

## 1. Scoring and Tier Selection

- Complexity band floors: S1 0.60, S2 0.70, S3 0.80, S4 0.88. Capability tiers map: low/standard → S1, medium/elevated → S2, high → S3, xhigh/max → S4.
- Role deltas: polling −0.10, summary −0.10, docs −0.05, implementer +0.06, reviewer +0.05, architect +0.06.
- Risk flag deltas: saga +0.05, idempotency +0.03, security +0.06.
- Quality floor = clamp(band floor + role delta + Σ flag deltas, 0.40, 0.97).
- Profile quality Q = mean over pillars of `c * norm + (1 − c) * baseline`, `c ∈ {1.0, 0.75, 0.25}`.
- Candidates: available profiles with `rate_limit_remaining > 0` and Q ≥ floor; choose max Q / estimated_cost_per_step. If none clears the floor, choose the available profile with highest Q.
- Band and role are required; missing → refusal. Missing attributes → refusal. No default effort.
- Concrete model must be in the allowed model families; effort must be in the profile's `supported_efforts`.
- Tiers: T1 (effort low, thinking off, budget 0), T2 (medium, on, 4096), T3 (high, on, 8192), T4 (xhigh, on, 16384).

## 2. Escalation

- Rework escalation when input is sound and (failed rounds ≥ 2 or grader hash mismatch or change requests ≥ 2): tier +1 up to T4. Unsound input → refine scope instead.
- Debt escalation only for severity major, critical, blocker, blocking, or when severity or finding contains "block". Minor debt is attached as context only.
- Debt severity lookup unavailable → keep escalation (fail safe toward the floor).
- Debt escalation ensures thinking on and effort above low, choosing the lowest such profile at or above the escalated tier.
- Floored = debt escalation or rework escalation or rework round > 0.

## 3. Snapshots and Burn

- Snapshot every 5 minutes from `agy usage` (tab-separated: pool, window, remaining %, reset time). Pools observed: "Gemini Models" (governed) and "Claude and GPT models" (recorded only).
- Read last 90 minutes. Stale if latest weekly snapshot older than 20 minutes.
- Pace = weekly remaining / hours to reset (hours to reset at least 0.01).
- Burn = (first − latest weekly remaining) / elapsed hours over weekly rows in the last 60 minutes before the latest, only if elapsed ≥ 60 s and delta > 0.
- Insufficient history: fewer than 3 weekly snapshots or span < 15 minutes in that window. Backfilled rows (`source=backfill`) count.

## 4. Bands

- Stale or no weekly value → AMBER.
- RED if weekly < 25, or five-hour < 15 (missing five-hour treated as 100), or burn > 0 with known reset and (burn > 2 × pace, or projected hours to exhaustion < min(hours to reset, 24)).
- Else AMBER if burn > pace, or weekly < 50, or five-hour < 40.
- Else GREEN; insufficient history raises GREEN to AMBER.
- Hysteresis 15 minutes, one-sided: only relaxation is held; tightening applies immediately.
- Band transitions recorded in `quota_band_history`; entering RED sends an alert once.

## 5. Caps and Depth

| Band | Unfloored cap | Floored |
| :--- | :--- | :--- |
| GREEN | T4 (no cap) | unchanged |
| AMBER | T1 for roles docs, triage, labelling, labeling, sync, polling, summary; T4 if risk flag security / data-loss; otherwise T3 | floor preserved |
| RED | T2 (risk flags do not lift RED) | T4 allowed, floor preserved |

- Capped tier = min(scored, cap), then raised to the floor tier if the floor is higher.
- Depth scale: GREEN 1.0, AMBER 0.75, RED 0.5. Thinking budget scaled (0 stays 0); max output scaled, minimum 1024.

## 6. Floored-Tier Budgets

- Tier cost units: T1 0.002, T2 0.008, T3 0.020, T4 0.045.
- Concurrency limits: RED T4 1, T3 2; AMBER T4 2, T3 4; GREEN unlimited; T1/T2 unlimited.
- Only floored T3/T4 work in AMBER/RED is budgeted.
- Hourly budget: GREEN unlimited; if burn ≤ 0 or pace ≤ 0 → max(cost, tier units last hour); else scale = min(1, pace/burn) if burn > pace else 1, share = tier units last hour if > 0 else cost, base = max(share × scale, cost); AMBER × 2.
- Wait if running same tier ≥ limit, or units used by tier in last hour + cost > hourly budget. Waiting keeps the tier.
- Waits recorded in `quota_floor_waits`; workflow waits 5 minutes and adds 300 to `quota_waited_seconds`.
- Feed skips waiting floored cards and continues with other cards.
- RED: new feature-set orders (`ba-mvp-`) without debt and without priority, scored above T2, are paused; stalled backlog, priority and debt orders continue.

## 7. Quota-Error Backoff

- Quota error patterns: `429`, `resource_exhausted`, quota exceeded/exhausted/limit, rate limit, too many requests, usage limit reached, capacity exhausted.
- Outcome `quota_backoff`; wait 5 minutes for band re-evaluation; previous routing decision dropped; requeued with attempt key suffix `:qbo-N`; at most 3 backoffs, then `quota_backoff_exhausted`.

## 8. Records

- Routing decision stores original_tier, quota_band, capped_tier, quota_capped, tier, model, effort, thinking settings, Q, floor, debt ids, tier uplift, rationale (`... quota_band=… orig_tier=… capped_tier=… cap_reason=…`), prompt_sha256.
- Refusals stored as `routing_refused` with null effort/model/thinking.
- Quota state read errors evaluate as stale → AMBER.

## 9. Deliberate Differences in This Sketch

1. **Unresolved band.** The Python routing step treats an unresolved quota band as GREEN (for example when the governor is inactive). This product treats an unresolved band as AMBER, consistent with the stale and insufficient-history rules.
2. **Running counts.** Python counts running dispatches from the process table. The product uses dispatch leases recorded through the outcome API, with expiry.
3. **Token bucket.** Python checks "units used in the last hour + cost ≤ hourly budget". The product expresses the same hourly budget as a token bucket (capacity = hourly budget) to smooth bursts; parity is checked in shadow mode.
4. **Multi-pool.** Python governs one pool. The product generalizes pools, windows and providers through configuration.
5. **Postgres outage.** Python returns AMBER on store errors. The product uses the stricter of AMBER and the cached band, and journals records.
