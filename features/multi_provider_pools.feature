@quota @policy
Feature: Multi-provider and multi-pool support
  Providers expose one or more quota pools. Each pool has its own windows, snapshots,
  band and budgets. A dispatch is governed by the pool of the model it would use.

  Background:
    Given provider "provider-a" has pool "pool-a" with windows "weekly" and "five_hour"
    And provider "provider-b" has pool "pool-b" with window "monthly_tokens"

  Scenario: Bands are computed independently per pool
    Given pool "pool-a" is "RED" and pool "pool-b" is "GREEN"
    When a dispatch is routed to a model in pool "pool-b"
    Then the band applied is "GREEN"
    And the caps of pool "pool-a" are not applied

  Scenario: Pool-specific windows map to normalized metrics
    Given pool "pool-b" reports a monthly token window
    When burn and pace are computed for pool "pool-b"
    Then the configured primary window is used as the burn window
    And the configured secondary window, if any, is used for the short-window thresholds

  Scenario: A new quota source is added without core changes
    Given a QuotaSource adapter for provider rate-limit response headers is configured
    When snapshots are collected
    Then the adapter's snapshots are stored with its source name
    And band evaluation is unchanged

  Scenario: Token accounting as a quota source
    Given no provider usage API is available for pool "pool-b"
    And token usage is recorded per dispatch
    When snapshots are collected
    Then remaining percentage is computed from the configured pool limit and recorded usage

  Scenario: Failing over to another pool is a policy decision
    Given the selected model's pool is "RED"
    And policy allows fallback to an equivalent tier in another pool
    When the routing step evaluates the request
    Then fallback happens only if the policy explicitly allows it for that pool pair
    And the rationale records the fallback and both pool bands

  Scenario: Per-pool budgets and concurrency
    Given pool "pool-a" and pool "pool-b" have different tier budgets
    When admission is evaluated for floored work
    Then the budget and running counts of the work's own pool are used
