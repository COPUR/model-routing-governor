# Migration Path

**Stage:** `v_sketch`

---

## 1. Current State

The Python orchestrator (`COPUR/chief-orchestrator`) routes with its in-process governor: `quota_governor.py`, `quota_budget.py`, the routing step in `model_routing.py`, and the 5-minute `quota-snapshot` Temporal schedule. The owner's rule forbids adding a new runtime dependency to the orchestrator.

## 2. Phases

| Phase | Python orchestrator | Java governor | Exit criteria |
| :--- | :--- | :--- | :--- |
| **P0 `v_sketch` → `v_draft`** | unchanged | design only | `v_draft` tagged by the orchestrator |
| **P1 `v0.1` MVP** | unchanged, authoritative | implemented; golden parity suite against exported Python fixtures passes | Parity suite 100% on fixtures |
| **P2 Shadow** | unchanged, authoritative | deployed beside it; the orchestrator (or a read-only mirror of its routing inputs) sends each routing request plus its own decision to `POST /api/v1/routing/decisions` with `mode=shadow`; comparisons stored | Shadow parity gate (CoE §6) met for 7 days |
| **P3 Java orchestrator** | being replaced | embedded via the Spring AI starter or called in-process | Java orchestrator decisions match shadow history |
| **P4 Switch-over** | retired governor | authoritative (`mode=active`) | One full day without parity regressions; rollback = switch mode back |

## 3. Rules

- Until P4 the Python orchestrator keeps its own governor; the Java service never changes a Python dispatch.
- Shadow calls use a short client timeout (≤ 200 ms) and never block or fail a dispatch.
- Shadow integration on the Python side, if any, is optional and must not become a runtime dependency: if the Java service is down, Python routing is unaffected.
- Ledger data: the Java service owns schema `mrg`. For parity analysis it may read the Python ledger (`agent_economics`) read-only; it never writes there.
- Quota snapshots: in shadow mode the Java service collects its own snapshots, or reads the Python snapshots read-only, so both governors see the same inputs.
