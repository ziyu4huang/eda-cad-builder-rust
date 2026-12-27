# Self-development loop — round 2 plan (eda-cad-builder-rust)

_Date 2026-12-27, after iteration 1 (commits e836bac2 → 6884dc18). Companion to
[self-loop.md](self-loop.md) (mechanics) and [codebase-study.md](codebase-study.md) (facts)._

## 1. Retrospective of iteration 1

### What worked

- **Study before breadth.** Two parallel read-only studies (flow core, 13 modules) + my own
  harness inventory found the real defect before any new work: the only pack passed 17/17 on
  every attempt, so the loop could not measure anything. Fixing the judge came before adding tasks.
- **Every claim measured, not assumed.** F2 closed by diffing our receipt against upstream's
  recorded `first-chip.json` (bit-identical floats); digest stability measured across two
  identical runs; build times measured (9 s cold) before designing the code-pack contract; the
  mutation oracle reproduced locally (ss violated ×4) before being adopted.
- **A known-FAIL for every oracle.** Each new pack ships with `seed_outcome: FAIL` and a
  `reference/`; selfcheck grew 7 → 23 controls and is the validity gate for counting any score.
- **One session per repo.** The sibling repo's untracked plan was read before touching that tree;
  overlapping steps were handed back instead of raced (K0093).
- **Delegation with a precise contract.** The code-pack author produced three real API-change
  tasks with boundary and no-false-positive hidden tests, and found a genuine runner bug.

### What went wrong

| # | Symptom | Root cause | Now in place |
|---|---|---|---|
| R1 | Finding F2 sat as "open — report upstream" for a day and nearly became a wrong issue | recorded from a partial read of `check.py` without the labelled arm or the recorded results | K0095: compare against upstream's recorded JSON before recording/reporting |
| R2 | Round r1 "tight-clock @ 7 ns" was logged **PASS 17/17** although it was a no-op | the judge only checked `ok && 17/17 && gds>0`; no known-FAIL existed for the property being tested | `timing-7ns` seed FAILS (`SDC_PERIOD_MISMATCH`); selfcheck S8a/S12 enforce it |
| R3 | Runner bugs shipped to the subagent: nested `<(...)` in `$(...)`, empty array under `set -u`, `\|\|`/`&&` precedence, relative path after `cd` (the forbidden-path gate silently no-oped) | harness scripts written fast in bash 3.2 without a negative smoke test first | K0099; the runner now absolutizes paths first; every gate has a selfcheck control |
| R4 | `__pycache__/judge.pyc` committed | `git add` of a directory after a local import | `*.pyc` ignored; follow-up commit |
| R5 | Build-time measurement first reported `rc` of `tail`, not cargo | pipeline in a subshell | re-measured with full output before acting on it |
| R6 | ~40 min lost to scratch-dir detours (EXIT trap in a subshell, `ihp.design.json` vs `design.json`) | ad-hoc shell in `$TMPDIR` instead of `.work/` | scratch under `.work/<name>/`, explicit `rm -rf` |

### Open threads carried forward

- No agent round has run on the new packs yet — the harness discriminates; the loop has not turned.
- Linux proof predates the harness changes (sparse checkout, verify guard, judge).
- F1 upstream issue open ([lab-emi/RustEDA#7](https://github.com/lab-emi/RustEDA/issues/7)).
- Sibling-repo rename/pin (repo-family-plan Steps 3–5) sits with the other session.

## 2. Goal (paste into `/goal`)

> Run self-development loop round 2 on eda-cad-builder-rust per docs/self-loop-plan-r2.md §3:
> (A) dispatch agent rounds on the six discriminating taskpacks — timing-7ns, rtl-equiv,
> sky130-counter, lvs-erc-welltap, drc-rule-import, rcx-openrcx-width — with receipt-driven
> verdicts, ledger rows (wl/norm) for every attempt and one a2 feedback round per FAIL;
> (B) prove the judge cross-platform by running `agentbench.sh selfcheck` inside the Linux
> `--network none` container and recording whether `norm_sha256` equals the macOS values;
> (C) add the RustSim functional-oracle pack (`sim` step with an authored testbench);
> (D) keep `tools/verify.sh` 16/16, `tools/audit-offline.sh` rc=0 and selfcheck green at every
> commit; everything committed and pushed. Complete when every pack has at least one agent
> attempt in the ledger, the Linux selfcheck row exists, and the plan's acceptance table is
> filled in this document.

## 3. Workstreams

### A. Turn the loop (agent rounds) — the point of round 2

| Pack | Tier | Model routing (K0016/K0017) | a2 |
|---|---|---|---|
| sky130-counter, timing-7ns | T0/T1 | qwen4 (effort off, maxTokens 24576, loop breaker on) | a2 fixes → glm-5.4 |
| rtl-equiv | T1 | glm-5.4 | — |
| lvs-erc-welltap, drc-rule-import, rcx-openrcx-width | T1 | glm-5.4 | glm-5.4 |

Protocol per pack: `agentbench.sh verify <pack>` (seed row) → dispatch `round1-<pack>` with the
brief + `feedback.md` → re-verify → ledger row → if FAIL: `agentbench.sh feedback` → `round2-<pack>`
with whitelist feedback only → re-verify. Two consecutive max-tokens deaths on a pack = stop and
escalate tier, never redispatch the same model (SDL5 gate).

Acceptance: ≥1 PASS by some model per pack (or a written reason why the pack is mis-tiered);
every attempt has a ledger row with `norm=`; no raw log reaches a workdir's `feedback.md`
(selfcheck S6 extended to all packs).

### B. Cross-platform proof of the judge

Re-run `tools/docker/linux-offline.sh` on the current tree; inside the container run
`tools/agentbench/agentbench.sh selfcheck` (python3.11 is in the image) and print the `norm=`
digests. Record macOS vs Linux digests per pack in §5. If they differ, the outcome digest is
host-dependent and the ledger's `norm` column must carry `os-arch` (it already does) — document
rather than hide.

Acceptance: `_builds/linux-offline.log` ends `EXIT=0` with a `selfcheck rc=0` line and a digest
table; `docs/offline.md` §3 updated.

### C. Functional oracle: RustSim `sim` pack

Build `rustsim` (43 lock pkgs, source-only today → needs `tools/vendor.sh` to add a registry on
a networked machine, or reuse an existing registry if the lock is a subset — check first).
Author a testbench for the counter (reset → count → tick) in the pack's `hidden/`, enable the
`simulation{testbench,…}` block in design.json, and judge the `sim` step receipt (`status`,
coverage) in addition to the 17 checks. This gives RTL packs a behavioural oracle independent
of LEC.

Acceptance: `rtl-equiv` (or a new `rtl-sim` pack) fails a wrong-behaviour RTL that LEC alone
would catch only with a golden netlist; selfcheck controls for both; `vendor/UNBUILT.txt`
updated; audit A2 covers the new registry.

### D. Guardrails carried through every commit

`tools/verify.sh` 16/16 · `tools/audit-offline.sh` rc=0 (A1–A6) · `agentbench.sh selfcheck`
green · `tools/submodules.sh status` at pin · docs updated in the same commit (self-loop.md,
this file's §5).

## 4. Not in round 2 (explicitly)

- SRAM track (needs a sibling-repo PDK change — coordinate with the other session first).
- GitHub Actions CI (owner declined; the docker proof is the hosted equivalent).
- Any patch to the vendored tree (F1 stays a verifier guard until upstream moves).
- RustSys/RustSTA code packs (~10 min cold builds; revisit after A shows the loop turns).

## 5. Acceptance record (filled during round 2)

| Item | Status | Evidence |
|---|---|---|
| A. agent attempts per pack | ✅ 7/7 | ledger rows tagged `agent=round1-<pack>/<model>` |
| A. PASS per pack | ✅ 7/7 on round 1 — no mis-tier notes | timing-7ns **2028.13 µm** (−12.8 % vs seed 2324.2; SDC period really 7; glm-5.4) · rtl-equiv 2969.98 (golden LEC equivalent) · sky130-counter **1421.125 µm** (−10.1 % vs 1580.41; **qwen4-gguf** local, T0 routing held) · lvs-erc-welltap 5/5 hidden · drc-rule-import 3/3 · rcx-openrcx-width 3/3 · rtl-sim 17/17 + sim 0 failed (2756.13) |
| A. a2 rounds | ✅ n/a — no round-1 FAIL, so none was due | ledger |
| B. Linux selfcheck + digest table | ✅ | `_builds/linux-offline-r2.log`: minimal chain GREEN, `selfcheck rc=0` (25 controls) inside `--network none`; **norm digests identical to macOS** — first-chip-counter `3e2af9bc0e615b01`, timing-7ns `52f87d7b8f243aba`, sky130-counter `83840b2bceef41cd`, sky130-rtl-mutation `f5579c2ef49f49c1`, rtl-equiv `040b10f49a42362f`, code packs (source digests) identical. Two earlier attempts were RED for harness reasons, fixed on the way: verify.sh's guard rejected the deliberate no-`.git` volume shape (19f71b8f); audit A6 lacked a no-`.git` SKIP (c26cce95) |
| C. RustSim pack + controls | ✅ | `vendor/registry-RustSim` (21 MB, 39 crates), 8th companion `rustsim`, gate G1-companion-rustsim (17 gates), taskpack `rtl-sim` (hidden RustSim testbench; seed FAIL / reference PASS / tamper FAIL; wrong threshold + sticky tick validated), selfcheck S16 → 25 controls (a864d163) |
| D. green at every commit | ✅ | verify 17/17 · audit rc=0 (A2 covers RustSim) · selfcheck 25/25 |

Observations carried forward: (1) every pack passed on the first agent round — the packs
discriminate (seeds FAIL) but are not yet *hard* for glm-5.4; the next round should add T2 packs
(RustSys/RustSTA code tasks, multi-objective timing at 5 ns) and a wrong-behaviour `rtl-sim` variant.
(2) qwen4 (local, effort off) solved the T0 pack cleanly with 25 flow runs — the T0 routing from
K0017 holds. (3) Two harness assumptions (git metadata present) were only exposed by the offline
container; the no-`.git` shape is now a first-class case in verify.sh and audit A6. (4) Hidden
tests/testbench were briefly readable from agent workdirs (staged copy under `out/`); fixed in
35935554 — the lvs/drc/rcx agents' reports show they built their own tests, and the hidden files
are regenerated per run.
