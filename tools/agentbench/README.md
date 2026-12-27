# tools/agentbench — self-development loop (mirror of eda-cad-builder Phase 10/11)

Two loops, same policy as the sibling repo:

- **A) toolchain loop**: gates/regression expose a defect → fix `tools/` or the
  vendored-flow wiring → `tools/verify.sh` green again → score row recovers.
- **B) agent loop**: agent gets a taskpack brief, edits **only** `solution/`,
  verifier re-runs the flow from scratch in an isolated workdir; verdict is
  receipt-driven, never the agent's own report.

## Judge (one for every flow pack)

`run-flow.sh <workdir> <ihp|sky130> <expect.json>` copies the solution (`design.json` required;
`counter.sdc` / `counter.sv` optional, else the shared sample), runs `rusteda flow run --verify
native` into a fresh `out/run`, then `judge.py` reads `flow-receipt.json`, `steps/*.receipt.json`
and `artifacts/prepare_inputs/{design,cts}.sdc` and checks them against the pack's `expect.json`:

| expect key | default | typed reason when violated |
|---|---|---|
| `pdk` (`ihp`/`sky130`) → suite `expected.json` `disabled_endpoints` | ihp | |
| `coverage` exact | 17/17 clean | `COVERAGE_INCOMPLETE` |
| `expect_failure` / `error_code` | false / null | `FLOW_FAILED`, `UNEXPECTED_PASS`, `ERROR_CODE` |
| `stages_exact` (order == suite `expected.json` steps) | true | `STAGE_SEQUENCE` |
| `sdc_period_ns` — every `create_clock -period` in the SDC STA consumed | — | `SDC_PERIOD_MISMATCH` |
| `config_period_consistent` — `design.json clock_period_ns` == SDC period (F1 guard, [lab-emi/RustEDA#7](https://github.com/lab-emi/RustEDA/issues/7)) | true | `SDC_PERIOD_MISMATCH` |
| `corners_met` (tt/ss/ff `drv_status=met`) | true (off for negative packs) | `STA_DRV_VIOLATED` |
| `unconstrained_endpoints` | per-PDK expected (IHP 24, SKY130A 0) | `STA_UNCONSTRAINED` |
| `corner_metrics` exact (`{"ss": {"max_transition_violating": 4}}`) | — | `CORNER_METRIC` |
| `drc_clean` / `drc_min_rules` | true / 1 | `DRC_NOT_CLEAN`, `DRC_NO_RULES` |
| `lvs_pass` | true | `LVS_MISMATCH` |
| `lec_equivalent` (lec + lec_routed) | true | `LEC_NOT_EQUIVALENT` |
| `gds_nonempty` + sha256 bound to the `export_gds` receipt | true | `GDS_MISSING`, `GDS_UNBOUND` |

`result.json`: `verdict, score ("passed/total"), score_metric, score_value` (total routed
wirelength µm — **lower is better**, the ranking among passing solutions), `reasons` (typed ids
only), `metrics`, `norm_sha256` (outcome digest: stage order + per-step status/evidence + coverage
+ GDS sha256, with timings, rss, cache keys and host paths removed — stable across reruns and
workdirs, measured; the companions' intermediate reports are *not* byte-stable and are excluded).
The ledger notes column carries `wl=` and `norm=` for every row.

## Packs

| pack | PDK | agent edits | seed outcome | what makes it pass |
|---|---|---|---|---|
| `first-chip-counter` | IHP | design.json, counter.sdc, counter.sv | PASS 17/17 | default contract |
| `timing-7ns` | IHP | same | **FAIL** `SDC_PERIOD_MISMATCH` (seed is the 10 ns baseline) | clock *actually* 7 ns in the SDC STA used, config in agreement, 17/17 closed; ranked by wirelength |
| `sky130-counter` | SKY130A | same | PASS 17/17 | default contract on the second PDK |
| `rtl-equiv` | IHP | counter.sv (add `enable`) | **FAIL** `LEC_GOLDEN_NOT_EQUIVALENT` | flow 17/17 **and** `rustsys lec` proves the synthesized RTL equivalent to `hidden/counter_golden.sv` |
| `skip-lec-negctl` | IHP | — (negative control) | PASS | the flow must report `[PARTIAL]`/exit 1 for `--skip lec` |
| `sky130-rtl-mutation` | SKY130A | — (negative control) | PASS | upstream's own mutation (`check.py:193`, `+ 24'd1 → + 24'd3`) must fail exactly: ss `violated`, `max_transition_violating == 4` |

`reference/` (where present) is a known-good solution used by selfcheck only — never copied into
the agent workdir. `hidden/` is never copied either.

## Workdir

`.work/agentbench/<name>/` — `solution/` (agent-writable), `out/` (fresh verifier run each
attempt), `feedback.md` (whitelist-filtered).

## Verdict policy (validity gate before score)

- A score counts only if the negative controls (`skip-lec-negctl`, `sky130-rtl-mutation`) still
  produce their documented failures in the same sweep.
- Receipt fields are accepted only through `judge.py` with the pack's `expect.json`.
- `seed_outcome: FAIL` packs are meant to fail until the agent does the work; the ledger keeps
  the seeded baseline row so the flip is measurable.

## Commands

```bash
tools/agentbench/agentbench.sh selfcheck            # 17 controls (pos/neg, tamper, F1 guard, digest stability)
tools/agentbench/agentbench.sh verify <pack>        # seed (first use) + verify + ledger row
tools/agentbench/agentbench.sh feedback <pack>      # whitelist-filtered feedback.md
tools/agentbench/agentbench.sh report               # ledger tail + score-vs-commit table
```

Feedback whitelist (what may reach the agent): judge verdict/reason lines from `verifier.log`,
`result.json` metrics (`corners`, `sdc_period_ns`, `wirelength_um`, `drc_main`, `lvs`, `lec`,
`coverage`, `norm_sha256`), gate verdict lines, typed error ids (`PDK_UNAVAILABLE`,
`TOOL_UNAVAILABLE`, `SDC_PERIOD_MISMATCH`, …). Raw logs never leave the workdir.
