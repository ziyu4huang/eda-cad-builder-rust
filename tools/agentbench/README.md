# tools/agentbench — self-development loop (mirror of eda-cad-builder Phase 10/11)

Two loops, same policy as the sibling repo:

- **A) toolchain loop**: gates/regression expose a defect → fix `tools/` or the
  vendored-flow wiring → `tools/verify.sh` green again → score row recovers.
- **B) agent loop**: agent gets a taskpack brief, edits **only** `solution/`,
  verifier re-runs the flow from scratch in an isolated workdir; verdict is
  receipt-driven, never the agent's own report.

## Taskpack contract

```
taskpacks/<name>/
  task.yaml      # name, brief, workdir contract, verdict policy
  verifier.sh    # "$1"=workdir; exit 0 = PASS; writes $RESULT (json) with metrics
```

Workdir: `.work/agentbench/<name>/` — `solution/` (agent-writable), `out/`
(fresh verifier run dir each attempt), `feedback.md` (whitelist-filtered).

## Verdict policy (validity gate before score)

- A score counts only if the **negative control** (`skip-lec-negctl`) still
  rejects a coverage-less run in the same sweep.
- Receipt fields are accepted only when `ok=true`, `partial=0`,
  `skipped=0`, `failed_or_blocked=0`, `total=17, passed=17`.

## Commands

```bash
tools/agentbench/agentbench.sh selfcheck            # pos/neg controls + judge-tamper checks
tools/agentbench/agentbench.sh verify first-chip-counter
tools/agentbench/agentbench.sh feedback first-chip-counter   # whitelist-filtered feedback.md
tools/agentbench/agentbench.sh report               # ledger tail + score-vs-commit table
```

Feedback whitelist (what may reach the agent): gate verdict lines from
`output/verify/gates.tsv`, receipt metric counts, typed error ids
(`PDK_UNAVAILABLE`, `TOOL_UNAVAILABLE`, …), and file-existence facts.
Raw logs never leave the workdir.
