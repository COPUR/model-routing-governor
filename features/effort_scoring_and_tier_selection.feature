@scoring @routing
Feature: Effort scoring, tier and thinking-depth selection, fail-closed refusal
  Every dispatch is scored by the routing step before a model is chosen. The score
  determines the quality floor, the cheapest profile clearing the floor is chosen,
  and its effort and thinking settings become the dispatch settings. Nothing is defaulted.

  Background:
    Given the routing table "routing-table.yaml" version 1 is loaded with tiers "T1,T2,T3,T4"
    And band floors S1=0.60, S2=0.70, S3=0.80, S4=0.88
    And role deltas polling=-0.10, summary=-0.10, docs=-0.05, implementer=0.06, reviewer=0.05, architect=0.06
    And risk flag deltas saga=0.05, idempotency=0.03, security=0.06
    And the quota band of pool "pool-a" is "GREEN"

  Scenario: Quality floor is computed from band, role and risk flags
    When a dispatch is requested with complexity band "S2", role "implementer" and risk flags "security"
    Then the quality floor is 0.82
    And the floor is clamped between 0.40 and 0.97

  Scenario: Cheapest profile clearing the floor wins
    Given profiles whose confidence-shrunk quality Q is at least the floor
    When the routing step selects a profile
    Then the profile maximizing Q / estimated_cost_per_step is selected
    And the selected profile's effort, thinking_mode, thinking_budget, temperature and max_output_tokens are used

  Scenario: No profile clears the floor
    Given no available profile has Q at least the floor
    When the routing step selects a profile
    Then the available profile with the highest Q is selected
    And the rationale records "no_profile_clears_floor"

  Scenario: Unavailable providers and exhausted rate limits are skipped
    Given profile "T3" has provider_available=false or rate_limit_remaining=0
    When the routing step selects a profile
    Then profile "T3" is not a candidate

  Scenario Outline: A dispatch without a score is refused
    Given a dispatch request with <missing>
    When the routing step evaluates the request
    Then the dispatch is refused with reason "<reason>"
    And a "routing_refused" ledger record is written with effort=null, model=null and thinking_mode=null
    And no model call is made

    Examples:
      | missing                          | reason                          |
      | no complexity band               | band is required (no default band) |
      | no role                          | role is required (no default role) |
      | no effort score and no band      | missing_effort_score            |
      | an unknown complexity band       | unknown_band                    |

  Scenario: Missing routing table or invalid profile fails closed
    Given the routing table is missing, or a profile lacks cited benchmark pillars, or its confidence shrink c is not in {1.0, 0.75, 0.25}
    When the routing step evaluates any request
    Then the dispatch is refused with an invalid-routing-attribute error
    And no fallback tier, effort or model is substituted

  Scenario: Effort must be supported by the chosen model profile
    Given the chosen logical profile supports only effort "high"
    When the resolved effort is "medium"
    Then the dispatch is refused because the effort is not supported by the profile

  Scenario: No default effort exists anywhere
    When the configuration, environment variables and adapter defaults are scanned
    Then no key supplies a default effort, tier, model or thinking budget
    And startup fails if any such default is configured

  Scenario: Model allow-list is enforced
    Given the policy allow-list permits only the configured model families
    When a profile resolves to a concrete model outside the allow-list
    Then the dispatch is refused with an invalid-routing-attribute error

  Scenario: Rework escalation raises the tier by one on sound input
    Given a dispatch with sound input and 2 failed rounds, or a grader hash mismatch, or 2 change requests
    When the routing step evaluates the request
    Then the tier is raised by one, up to "T4"
    And the work is marked floored

  Scenario: Unsound input is refined instead of escalated
    Given a dispatch whose failures come from an unsound input specification
    When the routing step evaluates the request
    Then the tier is not raised for rework
    And the decision recommends refining the order
