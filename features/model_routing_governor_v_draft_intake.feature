@PLT-793 @UC-PLT-793 @PLT-FS-793 @PLT-F-793 @idea-intake @v-draft
Feature: Enrich the model-routing-governor idea (v_sketch) into v_draft
  As the platform owner
  I want the orchestrator to take COPUR/model-routing-governor at tag v_sketch as an idea
  and enrich it into a v_draft design package in the same repository
  so that the quota-aware model and effort routing governor can be built as a standalone
  Java 25, Spring Boot and Spring AI product and later drive MVP v0.1.

  Background:
    Given the idea repository "COPUR/model-routing-governor" is tagged "v_sketch" at commit "c622a78"
    And the target repository of this order is "COPUR/model-routing-governor"
    And the reference behavior is the in-process Python governor in "COPUR/chief-orchestrator"

  # ---------- Happy path ----------

  Scenario: Sketch artifacts are validated and enriched into v_draft
    When the orchestrator evaluates the sketch against "quota_governor.py", "quota_budget.py", "model_routing.py" and PRs #221, #222 and #224
    Then a v_draft design package is committed to "COPUR/model-routing-governor" on branch "feat/plt-793-model-routing-governor-v-draft"
    And the package contains README, HLD, implementation design, exception catalog, recovery, CoE thresholds, migration path and reference behavior
    And every threshold in "docs/REFERENCE_BEHAVIOR.md" is traced to its Python source or listed as a deliberate difference

  Scenario: Each sketch feature file is carried into v_draft with concrete rules
    When the v_draft Gherkin is produced
    Then each of the 8 sketch feature files has at least one v_draft scenario that names its concrete thresholds
      | sketch feature                              | concrete rule carried into v_draft                                                        |
      | effort_scoring_and_tier_selection.feature   | unscored dispatch is refused; no default effort, tier or model exists                     |
      | quota_bands.feature                         | snapshot every 5 min, stale over 20 min is AMBER, insufficient history is at least AMBER  |
      | quota_bands.feature                         | RED when weekly below 25, five-hour below 15, burn over 2x pace, or exhaustion projected   |
      | quota_bands.feature                         | one-sided hysteresis of 15 min: relaxation held, tightening immediate                     |
      | band_caps_floors_and_budgets.feature        | gate-debt and rework floors beat band caps; floored work waits, never downgraded           |
      | band_caps_floors_and_budgets.feature        | debt escalates only for major, critical, blocker or blocking severity                     |
      | quota_error_backoff.feature                 | quota error waits 5 min, no same-tier retry, at most 3 backoffs then exhausted            |
      | routing_record.feature                      | record stores original tier, band, capped tier, final tier, bucket state, waited seconds  |
      | multi_provider_pools.feature                | bands, budgets and concurrency are computed per quota pool and provider                   |
      | shadow_mode.feature                         | shadow decisions are non-binding and compared field by field with the caller decision     |
      | resilience_and_recovery.feature             | restart restores band and hysteresis; Postgres outage uses degraded mode and journal      |

  Scenario: Open design choices are resolved or explicitly deferred
    When the v_draft is produced
    Then each open design choice listed in the order has a recorded decision with rationale, or is marked deferred to MVP v0.1 with the owner of the decision
    And the Postgres-outage behavior is one of those recorded decisions

  Scenario: Parity fixture format and shadow comparison contract are defined
    When the v_draft is produced
    Then it defines the golden parity fixture format with fixture id, source commit, clock, quota snapshots, routing request, expected Python output and deliberate-difference marker
    And it defines the shadow comparison contract with compared fields, agreement metrics and the parity gate thresholds

  # ---------- Negative, boundary and failure scenarios ----------

  Scenario: Missing sketch tag blocks enrichment
    Given the tag "v_sketch" cannot be resolved in "COPUR/model-routing-governor"
    When the orchestrator starts the idea intake
    Then no v_draft is produced
    And the failure is recorded with reason "idea_source_missing" and routed to rework instead of waiting

  Scenario: Sketch commit differs from the pinned commit
    Given the tag "v_sketch" resolves to a commit other than "c622a78"
    When the orchestrator starts the idea intake
    Then the mismatch is recorded with both commit ids
    And the v_draft states which commit it enriched

  Scenario: Unscored or default effort in the design is rejected
    Given the v_draft describes any path that assigns an effort, tier or model without a score
    When the design-repo acceptance checks run
    Then the check fails with reason "default_effort_present"

  Scenario: Required design document missing
    Given one of the required v_draft documents is absent or empty
    When the design-repo acceptance checks run
    Then the check fails and names the missing document

  Scenario: Gherkin that does not parse
    Given a v_draft feature file has a syntax error
    When the Gherkin parse check runs
    Then the check fails and names the file and line

  Scenario: Target repository unavailable to the delivery App
    Given the delivery GitHub App cannot push to "COPUR/model-routing-governor"
    When the orchestrator tries to publish the v_draft branch
    Then the failure is recorded as "target_repo_not_writable" and reported for an owner decision
    And no change is pushed to "COPUR/chief-orchestrator" instead

  Scenario: Anonymity violation
    Given the v_draft contains a personal name, a personal location or a host path
    When the design-repo acceptance checks run
    Then the check fails with reason "anonymity_violation"

  Scenario: New runtime dependency or assistant-bot dependency introduced
    Given the v_draft requires Redis, a message broker, an external service, or an assistant bot at runtime
    When the design-repo acceptance checks run
    Then the check fails with reason "new_runtime_dependency"

  Scenario: Version pins drift from the version rule
    Given the v_draft names a Java version other than 25 or an unpinned dependency version
    When the design-repo acceptance checks run
    Then the check fails with reason "version_rule_violation"

  # ---------- Idempotency ----------

  Scenario: Re-running intake for the same card does not create a second v_draft
    Given a v_draft pull request for PLT-793 already exists in "COPUR/model-routing-governor"
    When the idea intake for PLT-793 runs again with the same order
    Then the existing branch and pull request are reused
    And no second pull request, branch or tag "v_draft" is created

  Scenario: Re-dispatch after a failed attempt keeps one delivery
    Given an earlier PLT-793 dispatch failed before publishing
    When PLT-793 is dispatched again
    Then at most one v_draft pull request exists for PLT-793
    And the routing record of each attempt is kept separately

  Scenario: Tag v_draft is created once
    Given the v_draft pull request is merged
    When tagging is attempted more than once
    Then the tag "v_draft" points to one commit and is not moved
