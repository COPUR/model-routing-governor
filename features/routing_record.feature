@ledger
Feature: Routing record with rationale
  Every decision, refusal and wait is recorded append-only with the inputs and the
  reasons, so reports can list each agent run with its model, effort and thinking settings.

  Scenario: An admitted decision is recorded with full rationale
    Given a dispatch is routed under quota band "RED" from scored tier "T4" to capped tier "T2"
    When the decision is recorded
    Then the routing record contains:
      | field                  |
      | decision_id            |
      | request_id             |
      | work_key               |
      | family_or_tenant       |
      | provider               |
      | pool                   |
      | role                   |
      | complexity_band        |
      | quality_floor          |
      | Q                      |
      | original_tier          |
      | quota_band             |
      | capped_tier            |
      | effort                 |
      | model                  |
      | thinking_mode          |
      | thinking_budget        |
      | max_output_tokens      |
      | floor_applied          |
      | debt_ids               |
      | bucket_state           |
      | waited_seconds         |
      | policy_version         |
      | scorer_version         |
      | mode                   |
      | rationale              |
      | prompt_sha256          |
    And original_tier is "T4", quota_band is "RED" and capped_tier is "T2"
    And the rationale contains "quota_band=RED orig_tier=T4 capped_tier=T2"
    And no prompt body or personal data is stored

  Scenario: Bucket state is captured
    Given floored work at "T4" is admitted under band "RED"
    When the decision is recorded
    Then bucket_state contains running_same_tier, concurrency_limit, units_used_hour and hourly_budget

  Scenario: Waited seconds accumulate across waits
    Given floored work waited twice for 300 seconds each
    When it is finally admitted
    Then waited_seconds is 600

  Scenario: Records are append-only
    Given a routing record exists
    When an update or delete is attempted on the ledger table
    Then the database rejects the mutation

  Scenario: Recording failure fails closed in active mode
    Given the ledger cannot be written
    And the governor runs in mode "active"
    When a decision is produced
    Then the decision is not released to the caller
    And the caller receives a refusal with reason "ledger_unavailable"

  Scenario: Decision and event commit atomically
    When a decision is recorded
    Then the routing record and its "RoutingDecided" outbox row are committed in the same transaction

  Scenario: Reports aggregate by window
    Given routing records in the last 15 minutes
    When a usage summary is requested for that window
    Then it returns counts per tier, model, effort and thinking mode, per pool band, and the number of waiting floored items
