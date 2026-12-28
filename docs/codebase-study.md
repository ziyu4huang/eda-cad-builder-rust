# Codebase study — eda-cad-builder-rust (2026-12-27)

Full read of the wrapper (`tools/`, `docs/`, agentbench) and the vendored RustEDA suite
(`vendor/src/rusteda`, pin `95662d04` = upstream `main` HEAD at time of writing; no re-vendor
pending). Paths below are relative to `vendor/src/rusteda/` unless prefixed `R:` (repo root).
Line refs verified against the pinned tree. Two read-only subagent reports (flow core, 13
modules + benchmarks) were consolidated here.

## 1. Scale

| Workspace | LOC (*.rs) | tests (files) | binary | built here |
|---|---|---|---|---|
| apps (CLI + flow engine) | 67,563 | — | `rusteda` | ✅ |
| RustROAD | 175,058 | 711 (39) | `rustroad` | ✅ |
| RustSTA | 133,283 | 483 (78) | `ruststa` | ✅ |
| RustSys | 106,578 | 536 (86) | `rustsys` | ✅ |
| RustEDA-Common | 105,951 | 473 (57) | library only (git dep `f971fb6a` of apps + every companion) | via apps |
| RustSpice | 90,313 | 504 (18) | `rustspice` | ✗ source-only |
| RustSchem | 86,694 | 317 (39) | `rustschem` | ✗ GUI, 426 pkgs |
| RustLayout | 72,929 | 181 (31) | `rustlayout` | ✅ |
| RustEMS | 61,485 | 98 (2) | `rustems` | ✗ RF/PCB EM, no flow step |
| RustSRAM | 40,621 | 124 (18) | `rustsram` | ✗ needs `infer_sram` + SRAM tech data |
| RustRCX | 32,966 | 108 (4) | `rustrcx` | ✅ (library inside `extract`) |
| RustDRC | 18,353 | 55 (6) | `rustdrc` | ✅ |
| RustSim | 12,904 | 20 (6) | `rustsim` | ✗ opt-in `sim`, 43 pkgs, cheap to add |
| RustLVS | 9,345 | 18 (5) | `rustlvs` | ✅ |

≈1.01 M LOC, zero `todo!()`/`unimplemented!()`: a curated release (REUSE/typos/clippy/deny
configs, `facts/`, `SECURITY.md`). Vendored disk: 2.9 GB registries (1.39 GB of it
Windows-only crates that cannot be slimmed — F4), 438 MB pdk-sky130 (44 MB used).

## 2. Flow architecture (what `tools/verify.sh` exercises)

`rusteda flow run --config X --output Y --verify native`
(`apps/crates/apps/rusteda-flow/src/cli.rs:726-734` → `run_design` `cli.rs:563-606` →
`design_flow::run` `design_flow.rs:189-203`):

1. **Config** `rusteda.design.v1` (`design.rs:396-409`, `deny_unknown_fields`, ≤1 MiB). Required
   `schema, design_name, rtl_files[1..128], pdk`; optional `top_module, scl, pdk_root, cell_cdl,
   sdc, clock_port, clock_period_ns, reset_port(s), die_area, core_area, core_utilization,
   macros[≤256], provisional, verify_mode, threads(1..1024, default 2), device, tools.*, limits.*,
   resize, close_antenna, layout_render, infer_sram, lint, lec, simulation{…}, macro_place{…},
   pdn{…}` (`design.rs:74-392`). Paths resolve relative to the config file (`graph.rs:461-495`).
2. **PDK discovery** (`design.rs:712-774`): explicit `pdk_root` → `$PDK_ROOT` → `~/pdks`; BFS
   depth ≤10; a match is a dir named `ihp-sg13g2 | sky130A | gf180mcuD` (`design.rs:33-39`) that
   contains `libs.ref/<scl>`. Exactly 11 assets are pinned per PDK (`design_flow/profiles.rs:31-96`):
   tech LEF, cell LEF, 3 Liberty corners, cell GDS, cell CDL/SPICE, KLayout map, OpenRCX rules,
   magic `.tech` (+optional `-extract.tech`) — the same 11 files our fixtures carry and gates
   G6/G7 hash against `examples/first-chip/expected.json:48-58`.
3. **Tool resolution** (`graph.rs:756-889`): `tools.<name>` override → sibling of the running exe
   → `$PATH` → checkout `.work/target/<Module>/…`; each tool is **hash-pinned** (SHA-256 +
   `FileStamp`) and re-verified before/after every spawn (`design_flow.rs:938,968`).
4. **Step graph** (`design_flow/graph/steps.rs:15-108`, `…/steps/verify.rs:16-428`), in order
   (conditional *): `prepare_inputs → lint* → synth → compile_srams* → lec_models* → lec* →
   check_netlist_assigns → floorplan → macro_place* → import_pdk → place → cts → resize* → route →
   close_antenna* → lec_routed* → sim* → check_disconnected_pins, report_wirelength,
   report_cell_frequency → extract → sta → power → ir_drop → check_power_grid → pdn* → drc →
   check_density → gds_bundle* → export_gds → drc_main, drc_antenna → lvs → check_latchup →
   layout_render* → referee* → report_manufacturability`.
5. **Companion CLI contracts**: `rustsys lint|synth|lec`; `rustroad gds-layer-map, rc-profile,
   macro-place, import-pdk, place, clock-tree, resize, route, close-antenna, export-verilog,
   extract, ir-drop, pdn, verify-workspace, check-density, bundle-cell-gds, export-gds` (resource
   bounds `--threads --max-cells --max-input-mib --max-rows …` prepended, `graph.rs:269-294`);
   `ruststa run --require-wire-model spef_rc --concurrent-corners --scenario tt=tt:tt ss=ss:tt
   ff=ff:tt` + per-corner `report`/`power`; `rustdrc check --suite main|antenna|latchup|all
   --json --out-rdb --out-overlay` (fused `--suite all` in `runner_steps.rs:163-206`); `rustlvs
   compare …` run with an **empty environment** (`design_flow.rs:949-956`); `rustlayout
   info|render`. Parallelism: one worker thread per ready step, `max_concurrent = threads`
   (`design_flow.rs:231-244`).
6. **Receipts**: per-step `steps/<id>.receipt.json` `{schema rusteda.v1, kind
   design-step-receipt, step, status, recipe_key, cache_key, elapsed_seconds, inputs/outputs:
   path→{sha256,bytes}, processes[…], evidence{verdict,metrics,error}}` (`design_flow.rs:66-141`);
   aggregate `flow-receipt.json` (`design_flow.rs:429-442`); strict schema
   `docs/contracts/rusteda.v1.schema.json`. Step status `completed|partial|failed|blocked|cached|
   skipped`; aggregate `ok=false` + `DESIGN_FLOW_FAILED` if any selected verdict ≠ passed.

### 2.1 The 17 checks and how a run is judged

`REQUIRED_REPORTS` (14) `drc, drc_main, drc_antenna, lvs, check_latchup, check_density,
check_disconnected_pins, check_netlist_assigns, report_wirelength, report_cell_frequency, sta,
power, ir_drop, check_power_grid` + `LOGIC_REPORTS` (3) `lint, lec, lec_routed`
(`checks.rs:860-877`). Verdict **partial** iff `partial+skipped > 0` (`checks.rs:958-976`).
`--skip lec` ⇒ `lec` skipped, coverage partial, `ok=false`, exit 1, banner `[PARTIAL]`
(`cli.rs:197-199`, `graph.rs:932-966`).

Upstream's `examples/first-chip/check.py` is a full invalidation matrix (cold / warm / skip-lec /
recovered / **rtl mutation** `count + 24'd1 → + 24'd3` / rtl-restored / constraint / launcher-a,b;
`check.py:189-214`). Its recorded results in `benchmarks/first-chip.json` are reproduced by our
build **bit-for-bit** (sky130A `ss worst_setup_slack_ns = 4.294884371149916` on macOS-arm64 and
Linux-arm64), and the rtl mutation yields exactly the recorded `ss: violated,
max_transition_violating = 4`, exit 1 — a ready-made oracle for a negative control. (Finding F2 in
`offline.md` §5 was a misread of that arm; closed.)

Upstream's strict judge `scripts/score_candidate.py` demands more than our verifier: coverage
`FULL` (17/17) **and** the exact stage sequence (`expected.json:9-39`), `lec/lec_routed
status=equivalent`, DRC suites `clean` with `rules_evaluated>0`, LVS `pass, mismatches 0`, all
three corners `drv_status=met`, zero violations, `constrained_endpoints>0`, wirelength>0; a
*score* (routed wirelength µm, minimize) is issued only with four trusted reference proofs bound
to the same `gds_sha256` (`score_candidate.py:30-172`, `docs/agents/scoring.md:23-28`).

### 2.2 F1 — `clock_period_ns` never reaches STA (exact mechanism)

`clock_period_ns` is consumed only by the generated SDC templates (`evidence.rs:52-69`) at
`design_flow.rs:686-689` (`prepare_inputs/cts.sdc`) and `:696` (`prepare_inputs/design.sdc`).
But `design_flow.rs:693-703` prefers a config-supplied `sdc` **verbatim**; `generated_sdc` is used
only when `sdc` is absent. STA imports `prepare_inputs/design.sdc` (`verify.rs:555-577`), and
`examples/first-chip/counter.sdc:2` hardcodes `-period 10` ⇒ the config field is dead for the
fixture, and **`cts.sdc` is still generated from `clock_period_ns`**, so CTS and STA can run at
different periods. `Design::validate` (`design.rs:475-609`) never cross-checks the two;
`clock_port_from_sdc` (`checks.rs:832-857`) parses only the port. Fix site (upstream):
`design_flow.rs:693-703` (reconcile or fail `DESIGN_CLOCK` on mismatch) + a period parser next to
`checks.rs:832` and/or a guard in `design.rs:504-508`.

## 3. Engine status (what upstream admits)

There is no maturity matrix; `docs/engine-status.md` is a per-module "what to check" list.
Statements that exist: IHP SG13G2 = 148 standard / 668 maximal native checks, the standard flow
runs the standard profile (`docs/verification.md:12`); SKY130A = 97 rules, "limited native rule
set, equivalent reference coverage unmeasured" (`:13`); GF180MCU D = preview (`:14`,
`docs/pdks.md:79`); "the end-to-end flow is a preview" (`:102`). Simplifications: RustROAD — no
skew optimization, no signal wire geometry in CTS, no GDS contact inference from LEF labels
(`modules/RustROAD/docs/architecture.md:31-50`); RustSys — bit-level core only
(`docs/adr/0001-bit-level-core.md:23`); RustSTA — NLDM only, no ECSM/CCS
(`docs/development-status.md:50-52`); RustDRC coverage is a deck subset. `docs/errata.md`
records withdrawn claims (frequency comparison, all-24-corners `drv_status=partial`, PULPissimo
SoC measurements over a width-cast bug, RustDRC name-match ≠ semantics, RustLayout 1-px render
tolerance, …).

## 4. Benchmarks & integration: offline feasibility

Available offline: 8 binaries, the two 11-file PDK fixtures, python3.11, no network.

| Item | Class | Reason |
|---|---|---|
| `examples/first-chip` (IHP + SKY130A) | **READY** | the only scored benchmark runnable here (G4/G8) |
| `benchmarks/loop` native arm, `benchmarks/history`, `integration/library-catalog.json` | **READY** (data / protocol) | no extra tools |
| `integration/sram.py` | NEEDS-SMALL-DATA | SRAM macro views absent from the fixture; `rustsram` unbuilt |
| `benchmarks/drc`, `integration/ibex_*`, `pulpissimo_soc` | NEEDS-HEAVY-DATA | private tapeout GDS / full PDK trees / Ibex+macros |
| `benchmarks/{ems,fair,mixed_signal,pilot}`, `integration/paired_bench` | NOT-FEASIBLE | OpenROAD/OpenSTA/Verilator/KLayout/Magic/Netgen, Palace, HF models, LibreLane |

## 5. Our harness today — assessment

- 16 gates (G1×8, G2×2, G3, G6, G4, G5-neg, G7, G8) + audit A1–A6 + agentbench selfcheck 7/7.
  Positive *and* negative controls exist (G5, S3 tamper). This part is sound.
- **The agent loop cannot discriminate.** `tools/agentbench/taskpacks/first-chip-counter` lets the
  agent edit only `design.json`; RTL/SDC are copied from the sample repo; the verdict is
  `ok && 17/17 && gds>0`. The ledger shows PASS 17/17 on **every** attempt, including round r1
  "tight-clock @ 7 ns" which F1 proves was a no-op (STA ran at 10 ns). A pack whose seed already
  passes measures nothing.
- The verifier ignores everything that makes a design *good*: no check of the clock period
  actually used, WNS per corner, wirelength, area, DRV count, `rules_evaluated`, LVS mismatch
  count, stage sequence. `score_candidate.py` upstream already encodes most of this.
- Receipts are non-reproducible by design (`elapsed_seconds` `design_flow.rs:666,438`,
  `peak_rss_kib` `process.rs:37`, absolute canonical paths `graph.rs:485-490`), so the ledger
  has no comparable per-run digest to bind a score to a commit beyond `verdict`.
- Code-level tasks (agent edits Rust in a module) are not supported at all: no module taskpack
  contract, no hidden-test runner, no per-workspace `cargo test --offline` path in the harness.

## 6. Other code-observable gaps (for Loop A)

| # | Gap | Where | Impact |
|---|---|---|---|
| 1 | Liberty corner fallback = first sorted glob match, no digest pin | `profiles.rs:225-263` | a renamed `.lib` silently changes corners |
| 2 | `threads` (default 2) enters cache keys and tool argv | `graph.rs:393-408,482` | different `-j` ⇒ different keys, possibly different placement |
| 3 | Env-dependent discovery `$PDK_ROOT`→`~/pdks`, `$PATH` tool lookup | `design.rs:715-719`, `engine.rs:37-52` | harness must pin `pdk_root` + `tools.*` |
| 4 | Tolerated non-zero exits with non-empty report | `design_flow.rs:957-966`, fused DRC `:145-180` | can mask tool crashes if a stale-shaped report exists |
| 5 | Hard defaults: 180 s step timeout, 85 % density, `--max-paths 10` | `design.rs:309`, `verify.rs:195`, `verify.rs:613` | long/strict packs need explicit `limits` |
| 6 | Receipt/plan/cache keys embed absolute host paths | `config.rs:535-548`, `design.rs:661-681` | moving a tree invalidates caches; ledgers cannot compare across hosts |

## 7. Agent-task candidates from the code (offline-judged)

| # | Workspace | Task | Judge | Tier | cold build (est.) |
|---|---|---|---|---|---|
| 1 | RustLVS | add one ERC issue class (e.g. floating well tap) in `crates/rustlvs-erc/src/lib.rs:12,66` | unit tests + `rustlvs erc` on a shipped netlist | T0 | <5 min |
| 2 | RustDRC | extend one literal-rule translation in `src/importer.rs:552` against embedded decks `fixtures/pdk/*.json` | unit tests + `rustdrc check` on the flow's counter GDS | T1 | <5 min |
| 3 | RustRCX | OpenRCX `WIDTH Table`/`DIAGUNDER` parser edge case `crates/rustrcx-profile/src/openrcx_rules.rs:103-136` | profile JSON roundtrip + `extract` receipt | T1 | <5 min |
| 4 | RustSys | new structural-defect class `crates/verify/rustsys-defects/src/lib.rs:4,236` that `lint`/`lec` must catch | hidden tests plant it; first-chip `lint` still 17/17 | T1 | ~10 min |
| 5 | ~~RustSTA~~ | ~~documented-clamp bug-fix class~~ **withdrawn 2026-12-28**: both documented items (STA-REQ-0109 slew clamp, REQ-0123 port-net exclusion) are already implemented upstream (`engine/delay/lut.rs:192`, `TableKind::Slew => raw.max(0.0)`); the unmodified crate passed every hidden test — there is no bug to fix | — | — | — |
| 6 | apps | new opt-in step / receipt field exposed in `flow schema`+`steps` | `check.py` required-step set + G3 | T2 | ~15 min |

Avoid RustROAD / RustSchem / RustSpice as first targets (175k/87k/90k LOC, 493/426/182 lock
pkgs). Build times are estimates — measure before committing.

## 8. Next iteration (approved 2026-12-27: W1–W4 yes, CI no; F1 = verifier guard only, no vendored patch)

Order of value: make the benchmark **discriminate** before making it broader.

- **W1 Benchmark validity (must).** **Done 2026-12-27** — `tools/agentbench/judge.py` (one receipt-driven
  judge; typed reasons; `sdc_period_ns` oracle + `config_period_consistent` F1 guard; corners, DRC
  rules, LVS, LEC, stage sequence, GDS binding; `score_value` = routed wirelength µm; `norm_sha256`
  outcome digest), `run-flow.sh`, writable set = `design.json + *.sdc + *.sv`, new packs
  `timing-7ns`, `rtl-equiv` (hidden golden + `rustsys lec`), `sky130-counter`, `sky130-rtl-mutation`
  (upstream's own negative arm), selfcheck 7 → **17 controls**, ledger notes carry `wl=`/`norm=`.
  Measured: the old `first-chip-counter` pack cannot fail on clock changes (seed PASS = r1 PASS);
  `timing-7ns` seed now FAILS with `SDC_PERIOD_MISMATCH`.
- **W2 F1 upstream.** **Done:** [lab-emi/RustEDA#7](https://github.com/lab-emi/RustEDA/issues/7)
  with the §2.2 analysis. F2 was a misread of `check.py`'s rtl-mutation arm (§2.1) — closed, no
  issue. Vendored tree stays at pin; owner decision: **no local patch**, the verifier guards.
- **W3 Loop B v2 — code-level taskpacks.** **Done 2026-12-27** — measured cold `cargo test --no-run`
  of a small workspace ≈ 9 s; `tools/agentbench/run-code.sh` stages the workspace (sibling modules
  symlinked for cross-module path deps), overlays `solution/` restricted to the task's crate dirs,
  injects hidden tests, runs hidden + existing tests `--locked --offline`, rebuilds the companion and
  re-runs the flow with `tools.<companion>` overridden; `norm` = solution source sha256. Packs:
  `lvs-erc-welltap` (3/5→5/5 hidden, flow 17/17), `drc-rule-import` (1/3→3/3, flow 17/17),
  `rcx-openrcx-width` (1/3→3/3, library only). Selfcheck 23 controls.
- **W4 Hygiene.** Sparse-checkout `pdk-sky130` to `rusteda-e7a6777d/` (438 MB → ~50 MB) in the
  init path + audit; fix `docs/self-loop.md` §Shared data (stale commit, missing sky130, defer to
  `offline.md §1b`); optional GitHub Actions CI = `audit-offline.sh` + `verify-gates.sh count`
  (mirrors the docker proof, hosted).
- **W5 Later (T2).** Build RustSim (43 pkgs) to enable `sim` with an authored testbench; SRAM
  track (`rustsram` + `sg13g2_sram` views in `pdk-ihp`); RustSys/RustSTA code tasks.
