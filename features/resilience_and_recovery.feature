@recovery
Feature: Resilience, restart and recovery
  Scenario: Restart restores band and hysteresis state
    Given the service restarts
    When it starts
    Then the previous effective band and its entry time are read from band history
    And hysteresis continues from that entry time
    And in-flight bucket reservations older than their lease are released

  Scenario: Postgres outage uses the stricter of AMBER and the cached band
    Given Postgres is unavailable
    And the last known effective band cached in memory is "<cached>"
    When a routing request is evaluated in mode "active"
    Then the band used is "<used>"
    And the rationale records "degraded_postgres"

    Examples:
      | cached | used  |
      | GREEN  | AMBER |
      | AMBER  | AMBER |
      | RED    | RED   |
      | none   | AMBER |

  Scenario: Decisions during a Postgres outage are journaled and replayed
    Given Postgres is unavailable
    When decisions are made in degraded mode
    Then each record is appended to the local write-ahead journal
    And when Postgres returns, journaled records are replayed idempotently by decision_id

  Scenario: Journal full fails closed
    Given Postgres is unavailable and the local journal has reached its configured limit
    When a routing request is evaluated in mode "active"
    Then the request is refused with reason "ledger_unavailable"

  Scenario: Replay recomputes band history deterministically
    Given stored snapshots for a pool and time range
    When band history is replayed for that range with a policy version
    Then the recomputed bands equal the recorded bands for the same policy version

  Scenario: Optional support-score model missing falls back to the rule table
    Given the ONNX support-score model artifact is absent or fails to load
    When a request is scored
    Then the rule-table scorer is used
    And the record stores scorer_version "rule-table"
    And dispatch does not wait for any training or external service
