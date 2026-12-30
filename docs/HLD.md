# High-Level Design (HLD): Quota-Aware Model Routing Governor

**Stage:** `v_sketch`
**Stack:** Java 25 (latest LTS), Spring Boot 4.2.1, Spring AI 2.1.1, PostgreSQL (Flyway 13.15.0), Micrometer 1.18.1 + OpenTelemetry 1.69.1. Exact pins and the version rule are in [VERSIONS.md](VERSIONS.md).
**Behavior spec:** [REFERENCE_BEHAVIOR.md](REFERENCE_BEHAVIOR.md).

---

## 1. Problem Statement

The quota-aware routing governor lives today inside the Python orchestrator. It works, but:

1. It is coupled to one runtime (Python, Temporal Python SDK, `docker exec psql`, process-table inspection), so other products cannot reuse it.
2. Provider, pool and tier knowledge is spread across modules and environment variables.
3. The owner wants the capability as a product on the Java / Spring Boot / Spring AI stack, reused by other products and later by the orchestrator family, with **no continuous dependency** on any assistant bot, training service or external runtime.

## 2. Design Principles

- **Hexagonal / DDD.** Pure domain core with no framework dependency; adapters for Spring AI, REST, Postgres, quota sources, ONNX and Temporal.
- **Fail closed on scoring, fail safe on quota.** Missing score or invalid attributes refuse the dispatch. Missing or stale quota data degrades to AMBER, never to GREEN.
- **Floors beat caps; caps never downgrade floored work.** Quota controls the *pace* of floored work (rate budget), not its tier.
- **Explainability.** Every decision carries its inputs, policy version and rationale.
- **Choreography through events.** State changes publish domain events through a transactional outbox; consumers react independently.
- **Configuration over code.** Providers, pools, tiers, thresholds, caps and budgets are policy configuration with versions.

## 3. Bounded Contexts

| Context | Responsibilities | Key aggregates / value objects |
| :--- | :--- | :--- |
| **Scoring** | Compute the quality floor from complexity band, role and risk flags; compute profile quality Q with confidence shrink; apply rework and severity-gated debt escalation; optional support-score input. | `ScoringRequest`, `EffortScore`, `QualityFloor`, `DebtSignal` |
| **Routing** | Select the cheapest profile clearing the floor; apply band caps and floors; scale thinking depth; decide admission (admit / wait / refuse); decide quota-error backoff. | `RoutingRequest`, `RoutingDecision`, `Tier`, `AdmissionVerdict`, `BackoffDecision` |
| **Quota** | Collect snapshots per pool, compute burn and pace, evaluate GREEN/AMBER/RED with one-sided hysteresis, maintain per-tier token buckets and concurrency leases. | `QuotaPool`, `QuotaSnapshot`, `BandState`, `TierBucket` |
| **Policy** | Versioned routing table, thresholds, caps, budgets, provider/pool definitions, model allow-list, fallback rules. Validates "no default effort" at startup. | `RoutingPolicy`, `PolicyVersion`, `TierProfile` |
| **Ledger** | Append-only routing records, refusals, waits, shadow comparisons, band history, transactional outbox, degraded-mode journal replay. | `RoutingRecord`, `ShadowComparison`, `OutboxEvent` |

Context relationships: Policy supplies rules to Scoring, Routing and Quota. Scoring feeds Routing. Quota feeds Routing (band, bucket state). Routing writes to Ledger. Ledger publishes events.

## 4. Integration Modes

### 4.1 Spring AI starter (`model-routing-governor-spring-ai-spring-boot-starter`)

- Auto-configures a `RoutingAdvisor` (Spring AI `CallAdvisor` / `StreamAdvisor`) for `ChatClient`, and a `RoutingChatModel` decorator for direct `ChatModel` users.
- Before the call, the advisor builds a `RoutingRequest` from advisor context / request metadata (`work_key`, `role`, complexity band or effort score, risk flags, debt signals, rework counters), asks the core for a decision, and applies the chosen model options (model, thinking budget, temperature, max tokens) to the prompt options.
- If the verdict is **wait**, the advisor either waits up to a configured bound or raises `RoutingWaitException` so the caller can reschedule. If **refused**, it raises `RoutingRefusedException` and never calls the model.
- After the call, it records outcome (success, quota error, failure), token usage (for token-accounting quota sources) and latency, and classifies quota errors for backoff.
- Embedded mode uses the core library in-process with the application's Postgres; remote mode calls the REST service.

### 4.2 Standalone REST service (`model-routing-governor-service`)

For non-Java callers such as the Python orchestrator:

| Method & path | Purpose |
| :--- | :--- |
| `POST /api/v1/routing/decisions` | Score, route and admit one dispatch. Returns decision, verdict (`admit`, `wait`, `refused`), rationale and `decision_id`. Header `Idempotency-Key` supported. |
| `POST /api/v1/routing/outcomes` | Report outcome of a dispatched run (success, quota error, failure) to release bucket leases and drive backoff. |
| `POST /api/v1/routing/backoff` | Ask for the backoff decision after a quota error. |
| `GET /api/v1/quota/pools/{pool}/band` | Current band state with metrics and reasons. |
| `POST /api/v1/quota/snapshots` | Push snapshots from an external collector (optional). |
| `GET /api/v1/ledger/summary?window=15m` | Per-window counts by tier, model, effort, thinking mode, band, and waiting floored items. |
| `GET /api/v1/shadow/parity` | Shadow agreement report. |
| `GET /actuator/health`, `GET /actuator/prometheus` | Health and metrics. |

The API is versioned in the path; request/response schemas are published as OpenAPI.

## 5. SPI Ports

| Port | Direction | Adapters |
| :--- | :--- | :--- |
| `QuotaSource` | outbound | `AgyUsageCliQuotaSource` (runs `agy usage`, parses tab-separated rows), `RateLimitHeaderQuotaSource` (provider response headers such as remaining requests/tokens and reset), `TokenAccountingQuotaSource` (local token counts against configured pool limits), `PushQuotaSource` (REST push). |
| `RoutingTable` | outbound | `YamlRoutingTable` / `PropertiesRoutingTable` (config-driven, versioned, validated at startup). |
| `Scorer` | outbound | `RuleTableScorer` (default, deterministic), `OnnxSupportScoreScorer` (optional local ONNX model producing a support score and confidence per tier; used only when the artifact is present, approved and its locked eval passed; otherwise falls back to the rule table). |
| `LedgerStore`, `QuotaStore`, `OutboxStore` | outbound | PostgreSQL via JDBC. |
| `RunningDispatchCounter` | outbound | Ledger leases (default), optional process/runtime counters. |
| `EventPublisher` | outbound | Outbox relay to Postgres `LISTEN/NOTIFY` hint + polling consumers, or optional Temporal adapter. |
| `Clock` | outbound | Injectable clock for deterministic tests and replay. |

## 6. Quota and Band Model

Per pool, every 5 minutes (internal scheduler by default, or the optional Temporal schedule):

1. Collect snapshots from all configured `QuotaSource`s for the pool; store append-only with `source`.
2. Read the last 90 minutes; compute burn over the last 60 minutes of the primary window and pace = remaining / hours_to_reset.
3. Evaluate raw band with the thresholds in the reference behavior; stale (> 20 min) → AMBER; insufficient history (< 3 snapshots or < 15 min span) → at least AMBER.
4. Apply one-sided hysteresis: relaxation held 15 minutes, tightening immediate.
5. Persist band transitions; emit `QuotaBandChanged`; entering RED emits an alert event for the notification consumer.

Per-tier token buckets (per pool): capacity = concurrency limit for the band and tier; refill = hourly unit budget / 3600 per second, expressed in tier cost units. Only floored T3/T4 work in AMBER/RED consumes the bucket. Concurrency is tracked with leases that expire if an outcome is never reported.

## 7. Storage

PostgreSQL schema `mrg` managed by Flyway:

- `mrg.quota_snapshots` (append-only), `mrg.quota_band_history` (append-only)
- `mrg.routing_records` (append-only), `mrg.routing_refusals`, `mrg.floor_waits`
- `mrg.tier_bucket_state`, `mrg.dispatch_leases`
- `mrg.shadow_comparisons`
- `mrg.policy_versions`
- `mrg.outbox_events`, `mrg.consumer_checkpoints`

No Redis. No broker. Postgres is the only required stateful dependency; embedded mode may share an existing Postgres.

## 8. Events (EDA / choreography)

| Event | Emitted when |
| :--- | :--- |
| `QuotaSnapshotRecorded` | A snapshot batch is stored |
| `QuotaBandChanged` | Effective band changes for a pool (includes entering RED) |
| `RoutingDecided` | A decision is admitted |
| `RoutingRefused` | A dispatch is refused (missing score, invalid attributes, ledger unavailable) |
| `FlooredWorkWaited` | Floored work is held by its tier budget |
| `QuotaBackoffScheduled` / `QuotaBackoffExhausted` | Quota-error backoff decisions |
| `ShadowDecisionCompared` | A shadow comparison is stored |
| `PolicyVersionActivated` | A new policy version becomes active |

Events are written in the same transaction as the state change (transactional outbox) and relayed at least once; consumers are idempotent by `event_id`.

## 9. Observability

- Micrometer metrics: `mrg_routing_decision_seconds` (timer with percentiles), `mrg_routing_decisions_total{tier,band,verdict,mode}`, `mrg_quota_band{pool}`, `mrg_quota_burn_pct_per_hour{pool}`, `mrg_quota_pace_pct_per_hour{pool}`, `mrg_quota_snapshot_age_seconds{pool}`, `mrg_floored_waiting{pool,tier}`, `mrg_quota_backoff_total`, `mrg_shadow_agreement_ratio{field}`, `mrg_outbox_pending`, `mrg_degraded_mode`.
- OpenTelemetry traces across advisor → core → store, with `decision_id` as correlation id.
- Structured logs with masked values; no prompt bodies.

## 10. Optional Temporal Adapter

`model-routing-governor-temporal` provides a Temporal Java SDK activity and schedule definition for snapshot collection and band evaluation, and workflow helpers for wait/backoff timers. It is optional: without Temporal the service uses its internal scheduler, and the core never depends on Temporal.

## 11. No Continuous External Dependency

- Runs with Postgres only. Snapshot collection uses local CLI or local accounting.
- The optional ONNX model is a local file; absence falls back to the rule table.
- Offline training of that model is not part of the runtime; dispatch never waits for it.
- No assistant bot participates in runtime decisions.
- Shadow mode callers use short timeouts and continue with their own decision if the service is unavailable.
