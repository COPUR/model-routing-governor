@routing
Feature: Quota-error backoff without same-tier retry
  A quota or rate-limit error is not a quality failure. It must not be retried
  immediately on the same tier and must not count as a rework round.

  Scenario Outline: Quota errors are recognized
    Given a dispatch fails with error text containing "<text>"
    When the outcome is classified
    Then the outcome status is "quota_backoff"

    Examples:
      | text                  |
      | 429                   |
      | RESOURCE_EXHAUSTED    |
      | quota exceeded        |
      | rate limit            |
      | too many requests     |
      | usage limit reached   |
      | capacity exhausted    |

  Scenario: Backoff waits for band re-evaluation and re-routes
    Given a dispatch at tier "T3" ended with "quota_backoff"
    And the quota backoff count is 0
    When recovery handles the outcome
    Then the dispatch waits 5 minutes for the next band evaluation
    And the previous routing decision is discarded
    And the request is re-scored and re-routed with a new attempt key suffixed ":qbo-1"
    And the rework round counter is unchanged

  Scenario: No immediate retry on the same tier
    Given a dispatch at tier "T3" ended with "quota_backoff"
    When recovery handles the outcome
    Then no retry is issued on tier "T3" before the backoff elapses
    And if the re-evaluated band still caps the tier, the re-routed tier is not higher than the cap

  Scenario: Backoff budget is bounded
    Given a dispatch has already used 3 quota backoffs
    When it ends with "quota_backoff" again
    Then the outcome is "quota_backoff_exhausted"
    And a "QuotaBackoffExhausted" event is written to the outbox
    And the work is returned to its queue for later re-evaluation instead of being dropped

  Scenario: Non-quota failures follow normal recovery
    Given a dispatch fails with an error that is not a quota error
    When the outcome is classified
    Then quota backoff is not applied
