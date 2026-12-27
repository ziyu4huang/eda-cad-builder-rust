# Self-Development Loop (eda-cad-builder-rust)

Mirrors `../eda-cad-builder` Phase 10/11 with the same invariants, scaled to this
suite: receipt-driven verdicts, validity gate before score, scores bound to commits.

## Loop A — toolchain loop
`tools/verify.sh` (16 gates) + `tools/agentbench/agentbench.sh selfcheck` (7 assertions)
are the regression three-piece. A failure → fix `tools/` or flow wiring → rerun.
Every gate claims a positive control (G4: IHP counter 17/17 + GDS) and a negative
control (G5: `--skip lec` must produce `[PARTIAL]`/exit 1; S3 selfcheck: a tampered
design must be REJECTED by the taskpack judge).

## Loop B — agent loop
```
brief (task.yaml) → agent edits ONLY taskpack solution/ → verifier re-runs flow
from scratch → receipt metrics → feedback.md (whitelist) → next round
```
- workdir `.work/agentbench/<pack>/` (gitignored): `solution/` agent-writable,
  `out/` fresh per attempt, `feedback.md` whitelist-filtered.
- packs: `first-chip-counter` (17/17 native checks + GDS), `skip-lec-negctl`
  (judge validity gate).
- ledger `tools/agentbench/ledger.tsv`: `ts, pack, commit, os-arch, verdict, score, notes`
  — the score↔commit binding that makes toolchain↔score changes measurable.

## Round protocol (as run today)
1. `agentbench.sh verify <pack>` — seeded baseline row (PASS 17/17).
2. `agentbench.sh feedback <pack>` after a FAIL.
3. Dispatch an agent (name `round<N>-…`) with brief + whitelist feedback; agent
   edits `solution/` only.
4. Re-verify; ledger row; repeat.

## Round log
| Round | Agent | Pack | Verdict | Finding |
|---|---|---|---|---|
| r1 (2026-12-26) | round1-tight-clock (glm-5.4) | first-chip-counter @ 7 ns | PASS 17/17 | **Toolchain insight**: the flow's `prepare_inputs` consumes the fixed SDC fixture as-is; `clock_period_ns` in design.json is not propagated into `create_clock -period` — STA ran at the fixture's 10 ns. A true constraint tightening needs the SDC fixture to change or the flow to derive the period from config (upstream design-contract gap; recorded, not patched — vendored tree stays at pin). |

## Shared data
PDK fixture + first-chip sample live in sibling repo **`eda-cad-builder-pdk-ihp`**
(submodule at `vendor/external/pdk-ihp`, commit `13545b9`), consumed here and available to
`eda-cad-builder` (same split rule as its docs/external-repos.md §1). Integrity:
`pdk/pdk.sha256` == 11 hashes in `samples/first-chip/expected.json` (gate G6).
