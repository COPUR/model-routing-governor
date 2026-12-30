# Implementation Design

**Stage:** `v_sketch`

---

## 1. Module Layout (Maven multi-module, Java 25)

Pinned dependency versions and the version rule are in [VERSIONS.md](VERSIONS.md); the parent pom.xml and governor-bom/pom.xml carry the pins.

```
model-routing-governor/
├── governor-core/                         # pure Java domain + application services; no Spring dependency
│   ├── scoring/  routing/  quota/  policy/  ledger/   (bounded contexts)
│   └── port/                              # SPI interfaces
├── governor-spring-ai-spring-boot-starter/ # RoutingAdvisor, RoutingChatModel, auto-configuration
├── governor-service/                      # Spring Boot REST service, internal scheduler, outbox relay, actuator
├── governor-adapter-postgres/             # JDBC stores, Flyway migrations
├── governor-adapter-quota-agy/            # agy usage CLI QuotaSource
├── governor-adapter-quota-headers/        # provider rate-limit header QuotaSource
├── governor-adapter-quota-tokens/         # token accounting QuotaSource
├── governor-adapter-onnx/                 # optional local ONNX support-score Scorer
├── governor-adapter-routing-table-config/ # YAML/properties RoutingTable
├── governor-temporal/                     # optional Temporal Java SDK adapter
├── governor-shadow-client-spec/           # OpenAPI contract + shadow comparison schema for non-Java callers
└── governor-bom/                          # dependency versions
```

Dependency rule: adapters → core; starter and service → core + selected adapters. Core depends only on the JDK.

## 2. Key Interfaces

```java
public interface RoutingGovernor {
    RoutingResult decide(RoutingRequest request);          // admit | wait | refused
    BackoffDecision onQuotaError(QuotaErrorReport report);
    void recordOutcome(DispatchOutcome outcome);
}

public record RoutingRequest(
    String requestId, String workKey, String tenant,
    String role, String complexityBand,          // band required unless effortScore present
    Double effortScore,                          // optional explicit score in [0,1]
    List<String> riskFlags,
    List<DebtSignal> debts,
    int failedRounds, int requestChanges, boolean graderHashMismatch, boolean inputSpecSound,
    String preferredPool, Mode mode,             // ACTIVE | SHADOW
    CallerDecision callerDecision,               // shadow mode only
    long waitedSeconds, int quotaBackoffCount,
    String promptSha256) {}

public record RoutingDecision(
    String decisionId, Tier originalTier, Band quotaBand, Tier cappedTier, Tier finalTier,
    String provider, String pool, String model, String effort,
    String thinkingMode, int thinkingBudget, double temperature, int maxOutputTokens,
    double qualityFloor, double quality, boolean floorApplied, boolean quotaCapped,
    List<String> debtIds, BucketState bucketState, long waitedSeconds,
    String policyVersion, String scorerVersion, Mode mode, String rationale) {}

public interface Scorer {
    EffortScore score(ScoringRequest request, RoutingPolicy policy);
    String version();
}

public interface QuotaSource {
    String name();
    List<QuotaSnapshot> collect(QuotaPool pool, Instant now);
}

public interface BandEvaluator {
    BandState evaluate(PoolMetrics metrics, Optional<BandState> previous, Instant now, QuotaPolicy policy);
}

public interface TierBudget {
    AdmissionVerdict admit(TierBucket bucket, RoutingDecision decision, boolean floored);
}

public interface RoutingTable {
    RoutingPolicy load();                        // validated; rejects any default effort
    String version();
}

public interface LedgerStore {
    void appendDecision(RoutingRecord record, List<OutboxEvent> events);   // one transaction
    void appendRefusal(RoutingRefusal refusal, List<OutboxEvent> events);
}
```

Domain services: `ScoringService`, `TierSelectionService`, `CapAndFloorService`, `DepthScalingService`, `AdmissionService`, `BackoffService`, `BurnAndPaceCalculator`, `BandEvaluationService`, `ShadowComparisonService`.

## 3. Decision Flow

1. Validate request: role and (complexity band or effort score) required → otherwise refuse (`RoutingRefused`).
2. Load active `RoutingPolicy`; score with `Scorer` (ONNX if available and approved, else rule table).
3. Select cheapest profile with Q ≥ floor among available profiles; if none, highest Q.
4. Apply rework escalation and severity-gated debt escalation; mark floored.
5. Resolve the pool of the chosen profile; read current `BandState` (or degraded band).
6. Apply band cap; restore floor if floor > capped tier; scale thinking budget and max output.
7. Evaluate admission for floored T3/T4 in AMBER/RED against concurrency leases and token bucket → admit or wait.
8. In RED, mark new non-priority feature-set work above T2 as paused for the feed.
9. Write record + outbox event in one transaction (or journal in degraded mode); return result.

## 4. Data Model (PostgreSQL, schema `mrg`)

```sql
create table mrg.quota_snapshots (
  id bigserial primary key,
  ts timestamptz not null default now(),
  provider text not null,
  pool text not null,
  window_name text not null,          -- weekly | five_hour | monthly_tokens | ...
  remaining_pct double precision not null,
  reset_at timestamptz,
  source text not null default 'live' -- live | backfill | headers | tokens | push
);

create table mrg.quota_band_history (
  id bigserial primary key,
  ts timestamptz not null default now(),
  pool text not null,
  band text not null check (band in ('GREEN','AMBER','RED')),
  prev_band text, raw_band text,
  weekly_remaining_pct double precision, five_hour_remaining_pct double precision,
  burn_rate_pct_per_hr double precision not null default 0,
  pace_target_pct_per_hr double precision not null default 0,
  hours_to_reset double precision,
  snapshot_count int, burn_span_minutes double precision,
  reason text, alerted boolean not null default false,
  policy_version text not null
);

create table mrg.routing_records (
  decision_id uuid primary key,
  recorded_at timestamptz not null default now(),
  request_id text not null,
  idempotency_key text unique,
  work_key text not null,
  tenant text,
  provider text, pool text, role text not null, complexity_band text,
  quality_floor double precision, quality double precision,
  original_tier text not null, quota_band text not null, capped_tier text not null, final_tier text not null,
  effort text not null, model text not null,
  thinking_mode text not null, thinking_budget int not null, max_output_tokens int not null,
  floor_applied boolean not null, quota_capped boolean not null,
  debt_ids text[] not null default '{}', debt_escalation boolean not null default false,
  verdict text not null check (verdict in ('admit','wait','paused')),
  bucket_state jsonb not null,
  waited_seconds int not null default 0,
  quota_backoff_count int not null default 0,
  policy_version text not null, scorer_version text not null,
  mode text not null check (mode in ('active','shadow')),
  rationale text not null,
  prompt_sha256 text
);

create table mrg.routing_refusals (
  id bigserial primary key, ts timestamptz not null default now(),
  request_id text, work_key text, reason text not null, mode text not null
);

create table mrg.floor_waits (
  id bigserial primary key, ts timestamptz not null default now(),
  decision_id uuid, pool text not null, work_key text not null, tier text not null,
  band text not null, reason text not null, bucket_state jsonb not null
);

create table mrg.dispatch_leases (
  decision_id uuid primary key, pool text not null, tier text not null,
  acquired_at timestamptz not null default now(), expires_at timestamptz not null,
  released_at timestamptz
);

create table mrg.tier_bucket_state (
  pool text not null, tier text not null,
  tokens double precision not null, last_refill_at timestamptz not null,
  hourly_budget double precision, band text not null,
  primary key (pool, tier)
);

create table mrg.shadow_comparisons (
  id bigserial primary key, ts timestamptz not null default now(),
  decision_id uuid not null, caller text not null,
  caller_decision jsonb not null, governor_decision jsonb not null,
  tier_agree boolean, band_agree boolean, cap_agree boolean, admission_agree boolean
);

create table mrg.policy_versions (
  version text primary key, sha256 text not null, activated_at timestamptz not null default now(),
  document jsonb not null
);

create table mrg.outbox_events (
  event_id uuid primary key, occurred_at timestamptz not null default now(),
  aggregate_type text not null, aggregate_id text not null, event_type text not null,
  payload jsonb not null, published_at timestamptz, attempts int not null default 0
);
```

Append-only tables (`quota_snapshots`, `quota_band_history`, `routing_records`, `routing_refusals`, `floor_waits`) reject `UPDATE`, `DELETE` and `TRUNCATE` through triggers, as in the reference ledger.

## 5. Configuration Schema (`model-routing-governor.*`)

```yaml
model-routing-governor:
  mode: active                 # active | shadow
  policy:
    routing-table: classpath:routing-table.yaml
    allow-list: ["gemini-4-neon-*", "gemini-4-carbon-*"]
    bands:
      stale-minutes: 20
      hysteresis-minutes: 15
      burn-window-minutes: 60
      history-window-minutes: 90
      min-snapshots: 3
      min-span-minutes: 15
      red:   { weekly-below: 25, five-hour-below: 15, burn-over-pace-factor: 2.0, projected-exhaustion-hours: 24 }
      amber: { weekly-below: 50, five-hour-below: 40, burn-over-pace: true }
      depth-scale: { GREEN: 1.0, AMBER: 0.75, RED: 0.5 }
      min-max-output-tokens: 1024
    caps:
      amber-t1-roles: [docs, triage, labelling, labeling, sync, polling, summary]
      amber-t4-risk-flags: [security, data-loss, data_loss]
      amber-default-cap: T3
      red-default-cap: T2
    budgets:
      tier-cost: { T1: 0.002, T2: 0.008, T3: 0.020, T4: 0.045 }
      concurrency: { RED: { T4: 1, T3: 2 }, AMBER: { T4: 2, T3: 4 } }
      amber-budget-multiplier: 2.0
      budgeted-tiers: [T3, T4]
      lease-minutes: 60
    debt:
      escalating-severities: [major, critical, blocker, blocking]
      escalating-text: block
      unknown-severity-escalates: true
    backoff:
      wait-minutes: 5
      max-backoffs: 3
  pools:
    - id: pool-a
      provider: provider-a
      primary-window: weekly
      secondary-window: five_hour
      sources: [agy-cli]
  snapshot:
    interval-seconds: 300
    scheduler: internal        # internal | temporal | external
  degraded:
    journal-path: ./var/mrg-journal
    journal-max-records: 100000
  onnx:
    enabled: false
    artifact: ""
    approved-sha256: ""
```

Startup validation fails if: any default effort/tier/model/thinking value is configured; a profile lacks pillars or supported efforts; a concrete model is outside the allow-list; a pool references an unknown source; thresholds are inconsistent (for example AMBER weekly threshold below RED weekly threshold).

## 6. Token Bucket Semantics

- Each (pool, tier) bucket holds `tokens` in tier-cost units.
- Hourly budget (reference formula): GREEN → unlimited. Otherwise if burn ≤ 0 or pace ≤ 0: `base = max(tier_cost, tier_units_last_hour)`; else `scale = burn > pace ? min(1, pace / burn) : 1`, `share = tier_units_last_hour > 0 ? tier_units_last_hour : tier_cost`, `base = max(share * scale, tier_cost)`; AMBER: `base *= 2`.
- Refill rate = hourly budget / 3600 per second; capacity = hourly budget (burst of at most one hour).
- Admission of floored T3/T4 work requires `running_same_tier < concurrency_limit` and `tokens ≥ tier_cost`; on admit, `tokens -= tier_cost` and a lease is created.
- Equivalence: with a full bucket the first admissions in an hour match the reference "units used + cost ≤ budget" check; the bucket additionally smooths bursts. Parity tests compare both in shadow mode.

## 7. Versioning

- **Product:** semantic versioning; `v0.1` is the MVP.
- **Dependencies:** latest stable, pinned, auto-bumped by Dependabot (see [VERSIONS.md](VERSIONS.md)).
- **API:** path version `/api/v1`; additive changes only within a major version.
- **Policy:** every routing table / threshold set has a `policy_version` and SHA-256, stored in `mrg.policy_versions` and on every record.
- **Scorer:** `scorer_version` (`rule-table` or ONNX artifact id + hash).
- **Events:** each event type carries `schema_version`.
- **Database:** Flyway migrations, forward-only.

## 8. Testing Strategy

- Red-first TDD from the Gherkin features (Cucumber JVM).
- Golden parity suite: fixtures exported from the Python governor (inputs → outputs) for band evaluation, caps, depth scaling, budgets and debt severity; the Java core must match exactly.
- Property tests: floors never lower a tier; tightening never delayed; stale/insufficient never GREEN; no decision without a score.
- Performance test for p99 decision latency (see CoE thresholds).
- CI on free public-repository runners; local-first.
