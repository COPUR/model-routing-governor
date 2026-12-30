# model-routing-governor

Standalone, quota-aware model and effort routing governor for LLM agent dispatch, built on **Java 25** (latest LTS), **Spring Boot 4.2.1** and **Spring AI 2.1.1**. Version rule: *latest stable, pinned, auto-bumped* (see [docs/VERSIONS.md](docs/VERSIONS.md)).

It decides, for every agent dispatch, **which capability tier, model, effort and thinking depth** to use, and **whether the dispatch may run now**, given the remaining quota of each provider pool. Every decision is scored (never defaulted), recorded with its rationale, and published as a domain event.

The behavior specification is the quota-aware routing governor that runs today inside the Python orchestrator (`COPUR/chief-orchestrator`: `src/orchestrator/quota_governor.py`, `src/orchestrator/quota_budget.py`, the routing step in `src/orchestrator/model_routing.py`, PRs #221, #222 and #224). This product ports that behavior and its thresholds faithfully and makes it reusable by other products and, later, by the orchestrator family on the same Java stack. See [docs/REFERENCE_BEHAVIOR.md](docs/REFERENCE_BEHAVIOR.md).

## Lifecycle

This repository follows the three-stage autonomous solution lifecycle:

1. **`v_sketch` (this tag):** Initial architectural sketch with Gherkin scenarios, High-Level Design (HLD), implementation design, exception catalog, recovery design, Center of Excellence (CoE) thresholds, migration path and reference behavior.
2. **`v_draft`:** The orchestrator ingests this repository as an *idea*, evaluates it through its autonomous planning and review flow, and enriches the design into `v_draft`.
3. **`v0.1`:** MVP implementation with measurable goals, driven autonomously by the orchestrator.

## Goals

- **Scored routing, fail closed.** Every dispatch gets an effort score from the routing step; the score selects tier, model, effort and thinking depth. A dispatch without a score is refused. There is no default effort anywhere (configuration, code, environment, adapters).
- **Quota-aware bands.** Snapshot each quota pool, compute burn rate against the pace needed to last until reset, and classify GREEN / AMBER / RED with one-sided hysteresis, stale data treated as AMBER, and insufficient history at least AMBER.
- **Caps that never break floors.** Bands cap tiers; gate-debt and rework floors always beat caps. Floored work that does not fit the per-tier rate budget **waits**; it is never downgraded. Only major, critical or blocking debt raises the floor.
- **Quota-error backoff without same-tier retry.** A quota or 429 error backs off and is re-routed after band re-evaluation; it is never retried immediately on the same tier.
- **Explainable records.** Each routing record stores the original tier, band, capped tier, bucket state, waited seconds, model attributes and rationale.
- **Multi-provider, multi-pool.** Providers, pools, windows and tiers are configuration; the core is vendor-agnostic.
- **Two integration modes.** A Spring Boot starter that applies routing transparently to Spring AI `ChatClient`/`ChatModel` calls, and a standalone REST service for non-Java callers such as the Python orchestrator.
- **Shadow mode.** Run in parallel with an existing governor and compare decisions before any switch-over.
- **No continuous external dependency.** No Redis, no broker, no required external service, no assistant bot in the runtime loop. Postgres is the only stateful dependency; an optional local ONNX support-score model falls back to the rule table; an optional Temporal adapter is never required.
- **Event-driven.** Domain events leave through a transactional outbox (EDA/DDD choreography).

## Non-goals

- Not an LLM gateway or proxy that holds provider credentials for arbitrary traffic; it decides and records, and the caller (or the Spring AI starter) executes the call.
- Not a replacement for provider billing or quota dashboards.
- Not a workflow engine. Scheduling of snapshots can be internal (Spring scheduler) or delegated to the optional Temporal adapter.
- Not a training pipeline. A future support-score model is trained offline elsewhere and consumed here only as a local, versioned ONNX artifact.
- Does not change the Python orchestrator's runtime before the orchestrator moves to Java (see [docs/MIGRATION.md](docs/MIGRATION.md)).
- Does not route to model families outside the configured allow-list.

## Artifact Index

| Artifact | Path | Purpose |
| :--- | :--- | :--- |
| Idea Manifest | `.orchestrator.yaml` | Machine-readable intake metadata for GitHub-repo intake |
| High-Level Design | [docs/HLD.md](docs/HLD.md) | Bounded contexts, integrations, SPI ports, storage, events, observability |
| Implementation Design | [docs/IMPLEMENTATION_DESIGN.md](docs/IMPLEMENTATION_DESIGN.md) | Module layout, key interfaces, data model, config schema, API, versioning |
| Exception Catalog | [docs/EXCEPTIONS.md](docs/EXCEPTIONS.md) | Failure modes (`EX-001`–`EX-020`) and deterministic handling |
| Recovery Design | [docs/RECOVERY.md](docs/RECOVERY.md) | Restart, stale snapshots, Postgres outage decision, replay |
| CoE Thresholds | [docs/COE_THRESHOLDS.md](docs/COE_THRESHOLDS.md) | Operational excellence, resilience, performance, DORA and BCP targets |
| Migration Path | [docs/MIGRATION.md](docs/MIGRATION.md) | Shadow mode beside the Python governor and later switch-over |
| Reference Behavior | [docs/REFERENCE_BEHAVIOR.md](docs/REFERENCE_BEHAVIOR.md) | Ported rules and thresholds from the Python governor |
| Versions | [docs/VERSIONS.md](docs/VERSIONS.md) | Version rule and exact pinned versions (Java 25, Spring Boot 4.2.1, Spring AI 2.1.1, ...) |
| Build skeleton | [pom.xml](pom.xml), [governor-bom/pom.xml](governor-bom/pom.xml), [.github/dependabot.yml](.github/dependabot.yml), [.github/workflows/ci.yml](.github/workflows/ci.yml) | Pinned parent and BOM, Dependabot policy, CI validation |
| Gherkin Specifications | [features/](features/) | Executable BDD source of truth |

## Bounded Contexts

1. **Scoring (`ctx-scoring`)** — effort/quality scoring of a dispatch request from band, role, risk flags, rework and debt signals; pluggable `Scorer`.
2. **Routing (`ctx-routing`)** — tier, model, effort and thinking-depth selection; cap and floor application; admission against per-tier budgets; quota-error backoff decisions.
3. **Quota (`ctx-quota`)** — quota snapshots from `QuotaSource` adapters, burn/pace computation, band evaluation with hysteresis, per-tier token buckets.
4. **Policy (`ctx-policy`)** — versioned routing table, band thresholds, caps, floors, budgets, provider/pool definitions and allow-lists.
5. **Ledger (`ctx-ledger`)** — append-only routing records, refusals, waits, shadow comparisons, band history and the transactional outbox.
