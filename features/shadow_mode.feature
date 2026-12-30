@shadow
Feature: Shadow mode
  The governor can compute decisions in parallel with an existing governor, such as the
  current Python governor, without affecting dispatch. Comparisons are recorded and
  evaluated before any switch-over.

  Scenario: Shadow decisions never change dispatch
    Given the governor runs in mode "shadow"
    When a routing request is evaluated
    Then the decision is recorded with mode "shadow"
    And the response is marked non-binding
    And the caller's own governor decision remains authoritative

  Scenario: Shadow comparison is recorded
    Given the caller submits its own decision together with the request
    When the shadow decision is computed
    Then a shadow comparison stores both decisions, tier agreement, band agreement, cap agreement and admission agreement
    And a "ShadowDecisionCompared" event is written to the outbox

  Scenario: Shadow failure is invisible to dispatch
    Given the governor is unavailable or times out in shadow mode
    When the caller requests a shadow decision
    Then the caller continues with its own decision without delay beyond its own short timeout
    And a shadow error counter is incremented

  Scenario: Shadow ledger failure does not refuse
    Given the ledger cannot be written in mode "shadow"
    When a shadow decision is computed
    Then the shadow decision is still returned
    And the dropped record is counted

  Scenario: Parity report
    Given shadow comparisons over a 7-day window
    When the parity report is requested
    Then it returns agreement rates per field and lists every disagreement with both rationales
