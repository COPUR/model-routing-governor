@quota
Feature: Quota snapshot and band computation
  Each quota pool is snapshotted on a fixed interval. Burn rate over the last 60 minutes
  is compared with the pace that would exhaust the remaining weekly quota exactly at reset.

  Background:
    Given pool "pool-a" is snapshotted every 5 minutes
    And snapshots are read from the last 90 minutes
    And the stale threshold is 20 minutes
    And the hysteresis window is 15 minutes

  Scenario: Usage output is parsed into normalized snapshots
    Given a usage source returns tab-separated rows "<pool>\t<window>\t<remaining%>\t<reset_at>"
    When the snapshot is collected
    Then one append-only snapshot row per pool and window is stored with remaining_pct clamped to [0, 100]
    And window names are normalized to "weekly" and "five_hour"

  Scenario: Pace target is remaining weekly quota divided by hours to reset
    Given the latest weekly remaining is 76% and reset is in 152 hours
    When burn and pace are computed
    Then the pace target is 0.50% per hour

  Scenario Outline: Raw band thresholds
    Given weekly remaining <weekly>%, five-hour remaining <five_hour>%, burn <burn>%/h and pace <pace>%/h
    And at least 3 weekly snapshots spanning at least 15 minutes exist in the last 60 minutes
    And the latest snapshot is fresh
    When the band is evaluated
    Then the raw band is "<band>"

    Examples:
      | weekly | five_hour | burn | pace | band  |
      | 80     | 80        | 0.30 | 0.50 | GREEN |
      | 80     | 80        | 0.70 | 0.50 | AMBER |
      | 45     | 80        | 0.10 | 0.30 | AMBER |
      | 80     | 35        | 0.10 | 0.50 | AMBER |
      | 80     | 80        | 1.20 | 0.50 | RED   |
      | 20     | 80        | 0.10 | 0.15 | RED   |
      | 80     | 10        | 0.10 | 0.50 | RED   |

  Scenario: Projected exhaustion before reset and within 24 hours is RED
    Given burn is above zero and projected hours to exhaustion are below min(hours_to_reset, 24)
    And burn is not above 2x pace
    When the band is evaluated
    Then the raw band is "RED" with reason "projected_exhaustion_imminent"

  Scenario: Moderate over-pace stays AMBER so AMBER remains reachable
    Given burn is above pace but not above 2x pace
    And projected exhaustion is not imminent
    And weekly remaining is at least 50% and five-hour remaining is at least 40%
    When the band is evaluated
    Then the raw band is "AMBER"

  Scenario: Stale snapshot is AMBER
    Given the latest weekly snapshot is older than 20 minutes
    When the band is evaluated
    Then the raw band is "AMBER" with reason "stale_snapshot"

  Scenario: Missing weekly snapshot is AMBER
    Given no weekly snapshot exists for the pool in the last 90 minutes
    When the band is evaluated
    Then the raw band is "AMBER"
    And insufficient_history is true

  Scenario Outline: Insufficient history is at least AMBER
    Given <count> weekly snapshots spanning <span> minutes exist in the last 60 minutes
    And thresholds alone would give raw band "GREEN"
    When the band is evaluated
    Then the raw band is "AMBER" with reason starting "insufficient_history"

    Examples:
      | count | span |
      | 1     | 0    |
      | 2     | 10   |
      | 4     | 12   |

  Scenario: Insufficient history never relaxes a RED band
    Given history is insufficient and thresholds give raw band "RED"
    When the band is evaluated
    Then the raw band stays "RED"

  Scenario: Relaxation is held by hysteresis
    Given the effective band "RED" was entered 10 minutes ago
    And the raw band is now "AMBER"
    When the band is evaluated
    Then the effective band stays "RED"
    And hysteresis_held is true

  Scenario: Relaxation applies after the hysteresis window
    Given the effective band "RED" was entered 16 minutes ago
    And the raw band is now "AMBER"
    When the band is evaluated
    Then the effective band becomes "AMBER"
    And a band transition is recorded

  Scenario: Tightening applies immediately
    Given the effective band "GREEN" was entered 2 minutes ago
    And the raw band is now "RED"
    When the band is evaluated
    Then the effective band becomes "RED" immediately

  Scenario: Entering RED raises an alert once
    Given the previous effective band was not "RED"
    When the effective band becomes "RED"
    Then a "QuotaBandChanged" event with to_band "RED" is written to the outbox
    And the band history row records alerted=true
    And repeated RED evaluations do not raise another alert
