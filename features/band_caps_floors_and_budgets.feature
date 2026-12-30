@routing @quota
Feature: Band caps, gate-debt floors, per-tier rate budgets and severity-gated debt escalation
  The band caps the scored tier. A gate-debt or rework floor always beats a cap.
  Under AMBER or RED, floored T3/T4 work that does not fit its tier budget waits at its
  floor tier; it is never downgraded. While it waits, cheaper unfloored work keeps agents busy.

  Scenario Outline: Band caps on unfloored work
    Given a scored tier "<scored>", quota band "<band>", role "<role>" and risk flags "<flags>"
    And the work has no floor
    When the quota cap is applied
    Then the capped tier is "<capped>"

    Examples:
      | scored | band  | role        | flags    | capped |
      | T4     | GREEN | implementer |          | T4     |
      | T4     | AMBER | implementer |          | T3     |
      | T3     | AMBER | docs        |          | T1     |
      | T2     | AMBER | sync        |          | T1     |
      | T4     | AMBER | implementer | security | T4     |
      | T4     | RED   | implementer | security | T2     |
      | T1     | RED   | implementer |          | T1     |

  Scenario: A floor beats the cap
    Given a scored tier "T4" that carries a gate-debt floor, and quota band "RED"
    When the quota cap is applied
    Then the capped tier is "T4"
    And floor_applied is true
    And the reason ends with "floor_preserved(T4)"

  Scenario Outline: Thinking depth and output scale with the band
    Given thinking budget <budget> and max output tokens <max_out>
    When the quota band is "<band>"
    Then the thinking budget becomes <scaled_budget>
    And max output tokens becomes <scaled_max_out>, never below 1024

    Examples:
      | band  | budget | max_out | scaled_budget | scaled_max_out |
      | GREEN | 8192   | 8192    | 8192          | 8192           |
      | AMBER | 8192   | 8192    | 6144          | 6144           |
      | RED   | 16384  | 16384   | 8192          | 8192           |
      | RED   | 0      | 2048    | 0             | 1024           |

  Scenario Outline: Only major, critical or blocking debt escalates
    Given debt "<debt>" is attached with severity "<severity>" and finding "<finding>"
    When the routing step evaluates the request
    Then debt escalation is <escalates>
    And the attached debt is passed as context to the dispatch regardless of escalation

    Examples:
      | debt  | severity | finding              | escalates |
      | D-1   | minor    | naming inconsistency | false     |
      | D-2   | major    | missing retry        | true      |
      | D-3   | critical | data loss risk       | true      |
      | D-4   | blocker  | gate failure         | true      |
      | D-5   | low      | blocking regression  | true      |

  Scenario: Debt severity lookup unavailable keeps the floor
    Given debt "D-9" is attached and its severity cannot be looked up
    When the routing step evaluates the request
    Then debt escalation is true
    And the rationale records "D-9:unknown"

  Scenario: Debt escalation uses a complex-reasoning tier with thinking on
    Given debt escalation is true
    When the escalated tier would have thinking off or effort "low"
    Then the lowest available profile at or above the escalated tier with thinking on and effort above "low" is chosen

  Scenario Outline: Floored work waits when its tier concurrency is full
    Given quota band "<band>", floored work at tier "<tier>", and <running> running dispatches at "<tier>"
    When admission is evaluated
    Then the verdict is "<verdict>"

    Examples:
      | band  | tier | running | verdict |
      | RED   | T4   | 1       | wait    |
      | RED   | T3   | 1       | admit   |
      | RED   | T3   | 2       | wait    |
      | AMBER | T4   | 1       | admit   |
      | AMBER | T4   | 2       | wait    |
      | AMBER | T3   | 4       | wait    |
      | GREEN | T4   | 9       | admit   |
      | RED   | T2   | 9       | admit   |

  Scenario: Floored work waits when its hourly unit budget is exhausted
    Given quota band "RED" and floored work at tier "T4" with tier cost 0.045
    And units used by "T4" in the last hour plus 0.045 exceed the hourly unit budget of "T4"
    When admission is evaluated
    Then the verdict is wait with reason starting "hourly_units"
    And the tier stays "T4"

  Scenario: Hourly unit budget follows the pace
    Given quota band "RED", burn 2.0%/h and pace 0.5%/h
    And tier "T4" used 0.18 units in the last hour
    When the hourly unit budget of "T4" is computed
    Then the budget is max(0.18 * 0.25, 0.045) = 0.045
    And in band "AMBER" the same budget is doubled

  Scenario: Waiting floored work is re-evaluated, not downgraded
    Given floored work received verdict wait
    When 5 minutes pass
    Then admission is evaluated again at the same floor tier
    And quota_waited_seconds increases by 300
    And a "FlooredWorkWaited" event is recorded with the bucket state

  Scenario: Waiting order prefers stalled backlog, then the oldest debt
    Given several floored items are waiting for the same tier budget
    When budget becomes available
    Then stalled backlog items are admitted first, then items with the oldest debt

  Scenario: Unfloored cheap work keeps agents busy while floored work waits
    Given floored T4 work is waiting under band "RED"
    And unfloored work scored at "T1" or "T2" is queued for the same agent pool
    When the feed selects the next dispatch
    Then the unfloored "T1" or "T2" work is dispatched

  Scenario: New feature sets pause in RED
    Given quota band "RED"
    And a new feature-set order without debt and without priority, scored above "T2"
    When the feed selects the next dispatch
    Then the order is skipped with reason "paused_quota_red"
    And stalled backlog, priority and debt-carrying orders are still eligible
