# Self-development loop — round 3 plan (eda-cad-builder-rust)

_Date 2026-12-28. Inputs: round-2 acceptance record ([self-loop-plan-r2.md](self-loop-plan-r2.md) §5)
and the core session's hand-off brief `../eda-cad-builder/docs/handoff-rust-iteration2.md` (read
2026-12-28, nothing applied to this tree yet). Round-2 Linux proof ended `RESULT: GREEN`,
`EXIT=0` for both chains._

## 1. What round 2 taught

- The loop turns: 7/7 packs PASS on the first agent round, two models, 0 a2 rounds. The packs
  discriminate (every seed FAILS its oracle) but none is *hard* for glm-5.4.
- The a2 feedback path has never been exercised with a real FAIL.
- Timing can only be tightened to ~3 ns on the counter (measured: ss slack +0.3 ns at 3 ns,
  −0.2 ns at 2.5 ns; the 24-bit incrementer is the path). Below that needs an RTL change, which is
  only legitimate when behaviour is observable through the ports — i.e. a *design* task with a
  hidden simulation oracle, not the counter.
- Harness assumptions about git metadata only surfaced in the offline container; the hand-off
  brief adds one more (sparse-checkout must be asserted, not assumed).

## 2. Goal (paste into `/goal`)

> Run self-development loop round 3 on eda-cad-builder-rust per docs/self-loop-plan-r3.md §3:
> (W1) land the hand-off items — Apache-2.0 LICENSE byte-identical to core, vendor/LICENSES.tsv +
> tools/license-lint.sh (selftest 8/8, hooked into audit), offline.md §1b rule 3 relaxed wording,
> audit assertion that the pdk-sky130 sparse set is exactly rusteda-e7a6777d/; (W2) add three
> T2 taskpacks — uart-tx (new RTL design judged by a hidden RustSim testbench + the flow),
> rustsys-defects and ruststa-clamp (code packs with hidden tests) — each with seed FAIL /
> reference PASS selfcheck controls; (W3) run agent rounds on every new pack and rehearse the a2
> feedback path with at least one real FAIL → feedback.md → round-2 attempt, recording wl/norm for
> every attempt; (W4) keep verify, audit and selfcheck green at every commit; re-run the Linux
> --network none proof once on the final tree; commit and push everything. Complete when the
> acceptance table in §5 is filled.

## 3. Workstreams

### W1 — hand-off items (core brief §1–§4)

| Item | Where | Acceptance |
|---|---|---|
| LICENSE Apache-2.0 for own code | repo root | byte-identical to core's LICENSE (sha256 `cfc7749b…`) |
| `vendor/LICENSES.tsv` + `tools/license-lint.sh` | new | one row per MANIFEST source **and** per vendored crate (registries: rows generated from cargo metadata `license` fields, evidence = the crate's LICENSE file or `upstream`); `--selftest` 8/8; audit runs it (rc counts) |
| rule 3 relaxed wording | `docs/offline.md` §1b | core's text; "cross-core pin equality is not audited" sentence added |
| sparse assertion | `tools/audit-offline.sh` A6 | when `core.sparseCheckout` is set on pdk-sky130 the list is exactly `rusteda-e7a6777d/`; G7 still proves content |
| README license paragraph | `README.md` | core's wording, adapted to this layout |

Not in scope: CI for rust (owner declined on 2026-12-27; core's brief lists it as a one-liner for
later), RustSim/RustSRAM/Schem breadth beyond uart-tx.

### W2 — three T2 packs

1. **`uart-tx`** — a *design* pack: the agent writes `uart_tx.sv` from a written spec
   (8N1, 16-bit baud divisor from `design.json`-independent parameter, `start/tx` handshake,
   `busy`), the pack's `design.json` names it as `rtl_files`; hidden RustSim testbench at top
   `tb` drives bytes through and checks every bit period of `txd` (zero-delay, post-route);
   the flow must still close 17/17 and `sim` must pass with 0 failed assertions. Seed = an
   empty/stub module → fails at lint or sim. Ranking: wirelength.
2. **`rustsys-defects`** — code pack (RustSys, `crates/verify/rustsys-defects`): a new planted-defect
   class `AsyncStuckAsserted`; hidden tests plant it; the companion `rustsys` is rebuilt and the
   first-chip flow stays green. Measured: cold test build 37 s, release 20 s.
3. ~~**`ruststa-clamp`**~~ — **withdrawn 2026-12-28**: the unmodified crate passed all hidden tests;
   both documented items are already implemented upstream (`lut.rs:192`). Candidate #5 of the
   codebase study was wrong; no bug was invented to fill the slot. The T2 code coverage stays at
   `rustsys-defects`; RustSTA gets a task only when a real gap is found.

All three: `seed/` FAILS, `reference/` PASSES, both asserted by selfcheck (S17–S19).

### W3 — agent rounds + a2 rehearsal

- Round 1 on each new pack with glm-5.4; **deliberately** route `ruststa-clamp` round 1 to local
  qwen4 to produce a real FAIL for the a2 path (if it passes, record that — the T1 routing claim
  strengthens instead).
- a2: `agentbench.sh feedback <pack>` → round-2 agent (glm-5.4) sees only `feedback.md`; ledger
  rows for every attempt; `agent=roundN-<pack>/<model>` tags; flip rate recorded in §5.
- SDL5 gate: two max-tokens deaths on a pack → stop, escalate tier, never redispatch same model.

### W4 — guardrails

verify 17/17 · audit rc=0 (A1–A6 + license lint) · selfcheck green · every commit pushed ·
one Linux `--network none` proof on the final tree (`_builds/linux-offline-r3.log`, both chains,
selfcheck inside) · acceptance table filled.

## 4. Retro (round 3)

| # | Symptom | Root cause | Measure |
|---|---|---|---|
| 1 | `ruststa-clamp` pack shipped with hidden tests the unmodified seed already passes | study candidate #5 assumed a bug from the docs' wording; both items are implemented upstream (`lut.rs:192`); the author could not validate because of a runner bug (crate discovery depth 2) | withdrawn, not patched into a fake task; every new pack must show seed FAIL through the runner **before** it is committed (now the rule) |
| 2 | `run-code.sh` found no crate dir for RustSys/RustSTA (`no crate dir found`) | discovery searched two levels; those workspaces nest crates at `crates/<group>/<crate>` | depth 4, excluding `target/`/`.work/`; found by a subagent, fixed by lead |
| 3 | Author mirrored crate dirs at flat paths (`crates/<crate>`) → `SOLUTION_PATH_FORBIDDEN` on its own seed | brief did not pin the mirror paths to the discovered dirs | lead moved the mirrors; brief template now says "mirror the real crate dir path" |
| 4 | 10/10 agent attempts PASS (glm-5.4 ×7, qwen4 ×3 incl. a T2 code pack); no model FAIL to drive an a2 round | packs discriminate but are not hard for either model | a2 **mechanics** rehearsed with the seed's real FAIL (feedback.md → round 2 PASS); round 4 needs harder packs (F1 flow patch in `apps`, multi-byte uart with error cases, a 2–3 kLOC design) and, per K0106, Glimmer as the default dispatch model with glm-5.4 reserved for a2 |
| 5 | T2 author died of context exhaustion mid-fix | a 30-minute fix loop inside one subagent | split authoring (pack author ≠ validator); the lead validates through the runner |

## 5. Acceptance record

| Item | Status | Evidence |
|---|---|---|
| W1 LICENSE byte-identical | ✅ | sha256 `cfc7749b96f63bd3…`, 11358 B, `cmp` with core (747dc54d) |
| W1 LICENSES.tsv + license-lint 8/8, audit rc 0 | ✅ | 14 sources + 835 crate rows (826 names), 0 unclassified, `--generate` idempotent, A7 PASS |
| W1 rule 3 wording + sparse assertion | ✅ | 3f9338b4; A6 FAILs on a wrong/empty sparse set (tested) |
| W2 uart-tx / rustsys-defects (seed FAIL, ref PASS) | ✅ | uart-tx seed FAIL at sim, reference PASS 5026.075 µm (4e411cd1); rustsys-defects seed 0/6 → reference 6/6 + flow (85ec0164); **ruststa-clamp withdrawn** (6bac9fdc) |
| W3 round-1 attempts per new pack | ✅ 2/2 | uart-tx: glm-5.4 **2186.165 µm** (beats the reference by 45 %), qwen4 5026.075; rustsys-defects: qwen4 6/6 |
| W3 a2 rehearsal | ✅ mechanics | no model FAIL occurred; `feedback.md` generated from the seed's real FAIL (typed reasons + metrics, no raw logs) → round-2 agent (glm-5.4, brief + feedback only) PASS 5026.075; ledger rows tagged `round2-… (from feedback.md)` |
| W4 green at every commit + Linux r3 proof | ✅ | `_builds/linux-offline-r3.log`: minimal + default chains GREEN, `selfcheck rc=0` (28 controls) inside `--network none`, `EXIT=0`; norm digests identical to macOS (uart-tx `1401c7f6…`/`61b5106a…`, rustsys-defects `504f42fa…`, timing-7ns `52f87d7b…`) |
