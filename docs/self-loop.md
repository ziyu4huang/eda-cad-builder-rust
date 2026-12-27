# Self-Development Loop (eda-cad-builder-rust)

Mirrors `../eda-cad-builder` Phase 10/11 with the same invariants, scaled to this
suite: receipt-driven verdicts, validity gate before score, scores bound to commits.

## Loop A — toolchain loop
`tools/verify.sh` (17 gates) + `tools/agentbench/agentbench.sh selfcheck` (25 controls)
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
- one judge for every flow pack: `run-flow.sh` → `judge.py` + the pack's `expect.json`
  (coverage, stage sequence, corners met, DRC clean with rules, LVS 0 mismatches, LEC
  equivalent, GDS bound, **SDC period actually used == expected and == design.json**
  — the F1 guard). `tools/agentbench/README.md` has the full table.
- packs: `first-chip-counter`, `timing-7ns` (seed FAILS until the clock really is 7 ns),
  `sky130-counter`, `rtl-equiv` (RTL change proven equivalent to a hidden golden by
  `rustsys lec`), plus the negative controls `skip-lec-negctl` and `sky130-rtl-mutation`
  (upstream's own `+ 24'd3` arm: ss violated ×4).
- ledger `tools/agentbench/ledger.tsv`: `ts, pack, commit, os-arch, verdict, score, notes`
  with `wl=<routed wirelength µm>` (ranking among passing solutions, lower is better) and
  `norm=<outcome digest>` (timings/paths removed, stable across reruns) — the score↔commit
  binding that makes toolchain↔score changes measurable.
- **code-level packs (Loop B v2)** — `run-code.sh`: the agent edits Rust in a mirror of one
  crate; hidden tests + the crate's existing tests run `--locked --offline`; when the pack names
  a companion it is rebuilt from the agent's tree and the first-chip flow must stay 17/17 with
  `tools.<companion>` pointing at it. `norm` = sha256 of the solution sources (code↔verdict
  binding). Packs (seed FAILS, reference PASSES — both asserted by selfcheck):
  `lvs-erc-welltap` (RustLVS/rustlvs-erc: new `IssueKind::FloatingWellTap`; companion rustlvs),
  `drc-rule-import` (RustDRC/rustdrc-rules: two-value enclosure form; companion rustdrc),
  `rcx-openrcx-width` (RustRCX/rustrcx-profile: WIDTH Table hardening; library only, no flow).
  Cold ≈ 90–150 s, warm ≈ 40–80 s per verify on 18 cores.

Round-2 plan and the iteration-1 retrospective: [self-loop-plan-r2.md](self-loop-plan-r2.md).

## Round protocol (as run today)
1. `agentbench.sh verify <pack>` — seeded baseline row (PASS for positive packs; the
   documented typed FAIL for `seed_outcome: FAIL` packs).
2. `agentbench.sh feedback <pack>` after a FAIL.
3. Dispatch an agent (name `round<N>-…`) with brief + whitelist feedback; agent
   edits `solution/` only.
4. Re-verify; ledger row; repeat.
5. `agentbench.sh selfcheck` must be green (25 controls) before any score is counted.

## Round log
| Round | Agent | Pack | Verdict | Finding |
|---|---|---|---|---|
| r1 (2026-12-26) | round1-tight-clock (glm-5.4) | first-chip-counter @ 7 ns | PASS 17/17 | **Toolchain insight**: the flow's `prepare_inputs` consumes the fixed SDC fixture as-is; `clock_period_ns` in design.json is not propagated into `create_clock -period` — STA ran at the fixture's 10 ns. A true constraint tightening needs the SDC fixture to change or the flow to derive the period from config (upstream design-contract gap; recorded, not patched — vendored tree stays at pin). |

r1 verdict was a false PASS: the judge at the time only checked `ok && 17/17 && gds>0`. The
pack was rebuilt as `timing-7ns` with an SDC-period oracle (the seed now FAILS with
`SDC_PERIOD_MISMATCH`); upstream issue [lab-emi/RustEDA#7](https://github.com/lab-emi/RustEDA/issues/7).

## Shared data
PDK fixtures live in sibling repos consumed as git submodules by this repo and by
`eda-cad-builder` — contract, pins and rules: [offline.md §1b](offline.md#1b-shared-pdk-repos-git-submodules)
(`tools/submodules.sh init`, audit A6). Integrity: `pdk.sha256` == the 11 hashes in
`expected.json` per PDK (gates G6 IHP, G7 SKY130A).
