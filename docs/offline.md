# Offline contract and proofs — eda-cad-builder-rust

_Status 2026-12-27: macOS arm64 GREEN (all gates green, audit A1–A6, selfcheck green); Linux arm64
docker `--network none` GREEN for the minimal and the default-features (gpui) build — see
`_builds/linux-offline.log` of the run bound to this commit._

## 1. The contract

| Resource | Where it comes from on the offline machine | Network? |
|---|---|---|
| Rust toolchain 1.100.0 | **rustup dist mirror** (`RUSTUP_DIST_SERVER`, e.g. `https://rsproxy.cn`). The offline environment has this mirror; we simulate it. Installed into the docker image / host rustup — **a cache, never committed to the repo.** | mirror only |
| crates.io + git crates | `vendor/registry-<ws>/` (per-workspace `cargo vendor`, `.cargo/config.toml` generated at build time with absolute directory paths) → `--locked --offline` | never |
| RustEDA suite + 13 modules | `vendor/src/rusteda/` at the pins in `vendor/MANIFEST.txt`, `.git` stripped | never |
| PDK fixtures | git submodules of sibling repos (§1b): `vendor/external/pdk-ihp` (`../eda-cad-builder-pdk-ihp`), `vendor/external/pdk-sky130` (`../eda-cad-builder-pdk-sky130`, subdir `rusteda-e7a6777d/`) | never |
| System libs (Linux) | docker image phase 1 (apt) — build chain, python3.11 (`tomllib`), gpui's wayland/X11/xkb/fontconfig stack | image build only |

Only these steps ever touch the network, all on a networked machine:
`tools/vendor.sh`, `tools/make-ihp-fixture.sh`, `tools/make-sky130-fixture.sh`,
`tools/docker/make-linux-image.sh` (phase 1).

## 1b. Shared PDK repos (git submodules)

**Decision (2026-12-27): PDK data lives in sibling repos consumed as git submodules — by this
repo *and* by [eda-cad-builder](https://github.com/ziyu4huang/eda-cad-builder).** The normative
contract is eda-cad-builder's `docs/external-repos.md` §0/§2; this section is the rust-side
summary plus the rules that keep the two cores consistent.

| PDK repo (`eda-cad-builder-pdk-<name>`) | submodule path (both cores) | what this repo reads | gate |
|---|---|---|---|
| `eda-cad-builder-pdk-ihp` | `vendor/external/pdk-ihp` | repo root (`pdk/`, `samples/first-chip/`) | G6 |
| `eda-cad-builder-pdk-sky130` | `vendor/external/pdk-sky130` | subdir `rusteda-e7a6777d/` only (eda-cad-builder reads `tarballs/`) | G7 |

The sky130 checkout is **sparse** (`core.sparseCheckout`, cone = `rusteda-e7a6777d/`): worktree
44 MB instead of 438 MB. The setting lives in the submodule's git config and is therefore **not
carried by a clone** — `tools/submodules.sh init` reapplies it (rule 5).

Rules:

1. **One PDK, one repo — never fork a PDK repo per consumer.** Different upstream builds of the
   same PDK coexist as top-level subdirectories of the one repo (sky130: `tarballs/` = volare
   `c6d73a35` for eda-cad-builder, `rusteda-e7a6777d/` = Ciel/open_pdks `e7a6777d` for us; LEF
   hashes differ, they are **not** interchangeable).
2. **Submodule URLs are relative** (`url = ../eda-cad-builder-pdk-<name>` in `.gitmodules`) so the
   whole `eda-cad-builder-*` family resolves from one clone — on GitHub or from a local mirror.
   New externals follow `eda-cad-builder-<kind>-<name>` and the path `vendor/external/<kind>-<name>`.
3. **Both cores must pin commits whose *consumed data content* is identical** — for every consumed
   path, the same sha256. README/LICENSE-only drift between the two pins is allowed and is recorded
   in the shared repo's README consumers table; a data change still moves every consumer together.
   The pin is the gitlink (`.gitmodules` + `git add vendor/external/<name>`); eda-cad-builder
   additionally mirrors it in `vendor/EXTERNAL.txt`, cross-checked by its `tools/audit-offline.sh`.
   Our `tools/audit-offline.sh` **A6** checks every submodule is a gitlink, initialized, checked
   out at exactly the pin, declared with a relative url, and — when sparse-checkout is enabled —
   that the sparse set is exactly the consumed subdir (nothing silently absent); `tools/verify.sh`
   G6/G7 prove the content against the per-file sha256 pins in `expected.json`.
   Cross-core pin equality is **not** audited — it is a documented consequence of equal content;
   each consumer's audit checks its own gitlink and content hashes (core: `MANIFEST.sha256` /
   `pdk.sha256`; rust: G6/G7). *(Relaxed 2026-12-28 per owner decision recorded in
   eda-cad-builder/docs/handoff-rust-iteration2.md §3.)*
4. **Never commit from inside `vendor/external/<name>/`** — detached HEAD, and the submodule's
   remote may point at a local sibling clone rather than GitHub. Edit the sibling repo
   (`../eda-cad-builder-pdk-<name>`), push from there, then bump the gitlink in **every** consumer
   and run each consumer's audit + verify (here: `tools/audit-offline.sh`, `tools/verify.sh` G6/G7).
5. **Offline machines / fresh clones:** `tools/submodules.sh init` — it runs
   `git submodule update --init` at the gitlink pins (allowing local-path urls when the
   superproject's origin is a local mirror or a bundle-carried sibling) and reapplies the sparse
   layout. Carry each sibling as a `git bundle`/tar first. `tools/verify.sh` refuses to run on an
   uninitialized (empty) submodule and prints that command — a forgotten `--recurse-submodules`
   must surface as that message, not as 16 MISSING/FAIL gates.
6. GitHub's *Download ZIP* of either core contains **no** submodule content — by design (the data
   is hundreds of MB); use `git clone --recurse-submodules`.

## 2. Builds

| Command | Produces | Platforms |
|---|---|---|
| `tools/build.sh` (FEATURES=minimal, default) | `output/stage/bin/{rusteda,rustsys,rustroad,rustrcx,ruststa,rustlayout,rustdrc,rustlvs}`, `--no-default-features` | macOS arm64 ✅ · Linux arm64 ✅ |
| `FEATURES=default tools/build.sh` | same 8 binaries with the gpui GUI (`rusteda-cli/gui`) | macOS arm64 ✅ · Linux arm64 ✅ |

**macOS default-features prerequisite (resolved 2026-12-27):** gpui's build script compiles
`shaders.metal` with `xcrun metal`, which needs the Xcode *Metal Toolchain* component
(`xcodebuild -showComponent metalToolchain`). It is not a rust package, so the rustup mirror
cannot provide it; it is an Apple component download (`xcodebuild -downloadComponent
MetalToolchain`, 839 MB, Xcode 27.3 → Metal Toolchain 27C47) — an environment cache like the
rust toolchain, never part of the repo. Before it was installed the build failed with
`cargo::error=metal shader compilation failed: cannot execute tool 'metal' due to missing
Metal Toolchain` (`_builds/macos-gpui.log`). After installing: `FEATURES=default
tools/build.sh` EXIT=0 on macOS and all gates pass with the GUI binary (16 then; 17 since rustsim joined in round 2).

**Running the GUI locally:** `rusteda studio --workspace <dir>` opens the workbench (gpui,
Metal renderer). A workspace is a RustEDA-Common disk workspace (`manifest.json` +
`revisions/`); upstream ships no CLI command to create one, so `tools/studio-demo/`
(`cargo build --release --offline` against the vendored `registry-apps`, see
`tools/studio-demo/build.sh`) builds the upstream test fixture (4-bit counter: RTL rev,
netlist rev, timing rev) and prints the workspace path:
`rusteda studio --workspace <that path>`, or `--print` for the headless text mode.

## 3. Linux offline proof (two-phase container)

```
tools/docker/make-linux-image.sh --force   # PHASE 1 — network allowed
tools/docker/linux-offline.sh --default-features   # PHASE 2 — docker run --network none
```

Phase 1 = ubuntu:22.04 + apt prerequisites + rustup 1.100.0 from the mirror →
`rusteda-linux-u22:staged` (1.5 GB; IMAGE/STAGED tags must be changed as a pair).
Image contract check: rustc 1.100.0 exact, gcc, `python3 -c "import tomllib"`, cmake,
`pkg-config wayland-client xkbcommon fontconfig freetype2`, apt lists cleaned.

Phase 2 syncs a **clean Linux tree** into a named volume (one volume = one ABI):
excludes `.git`, `output/`, `.work/`, `_builds/`. Contract assertions before building:
no `output/`, no `.git` anywhere, `vendor/registry-apps/cc/src/target/llvm.rs` present
(vendored sources complete), both PDK fixtures present, **no ELF/Mach-O binary anywhere**
(darwin build products cannot leak in). Then, with `--network none`:

`tools/build.sh` → `tools/verify.sh` (all gates; 17 since round 2) → `tools/audit-offline.sh`, first with
`FEATURES=minimal`, then with `FEATURES=default` (minimal products kept in `output/stage-minimal`).

Driver rules learned the hard way (all encoded in the script):
- inner container scripts are kept in variables and `bash -n` checked — an apostrophe
  inside an inline single-quoted script turned into a silent "sync failure";
- the inner script uses `set -euo pipefail` — without `-e` a RED verify still printed GREEN;
- `run_chain` checks the container rc explicitly — a function called from an `if` has
  errexit suspended for its whole body, so a RED chain was reported GREEN again;
- never exclude a pattern named `target`: the vendored `cc` crate has sources in
  `cc/src/target/` (llvm.rs); excluding them broke cargo checksums;
- `--delete-excluded` on re-sync, otherwise stale `.git` gitfiles survive and the contract
  fails forever.

**Round-2 Linux proof (2026-12-27, `_builds/linux-offline-r2.log`):** the phase-2 chain now also runs
`tools/agentbench/agentbench.sh selfcheck` inside the `--network none` container (25 controls, rc=0)
and prints the ledger's `norm=` digests. They are **identical to the macOS arm64 values for every
pack** — the receipts' outcome metrics are deterministic across platforms, so a ledger row's
`norm` compares across hosts. Two harness assumptions that only the offline shape exposes are now
first-class: `verify.sh` accepts a populated submodule dir without `.git` (the volume sync strips
git metadata) and `audit-offline.sh` A6 SKIPs (not FAILs) when the tree has no `.git`.

## 4. Gates (single truth `tools/verify-gates.tsv`, count 16)

G1×8 binaries · G2 schema/steps · G3 fixture audit · G6 IHP hashes · G7 SKY130A hashes ·
G4 IHP counter (pos, 17/17 + gds) · G5 `--skip lec` (neg, exit 1 + `[PARTIAL]`) ·
G8 SKY130A counter (pos, 17/17 + gds). Negative controls: G5; tamper controls live in
`tools/agentbench/agentbench.sh selfcheck` (S3/S5).

## 5. Findings recorded for the toolchain loop (Loop A)

| # | Finding | Status |
|---|---|---|
| F1 | `clock_period_ns` in design.json is not propagated into `create_clock -period` when `sdc` is set (the user SDC wins verbatim, `design_flow.rs:693-703`), while `prepare_inputs/cts.sdc` **is** generated from it — CTS and STA can target different periods; no diagnostic. Exact mechanism: `docs/codebase-study.md` §2.2. | upstream issue [lab-emi/RustEDA#7](https://github.com/lab-emi/RustEDA/issues/7); vendored tree unpatched; guarded on our side by the agentbench judge (`SDC_PERIOD_MISMATCH`) |
| F2 | ~~Upstream `check.py` expects the SKY130A counter to FAIL timing~~ **Resolved 2026-12-27 — misread.** `check.py:149` keys the FAIL banner on the `rtl` arm, which **mutates** `counter.sv` (`count + 24'd1` → `+ 24'd3`, `check.py:193`) and expects `ss: drv_status=violated, max_transition_violating=4` (`:110-113`). The `cold` baseline is expected to PASS — and our G8 run matches upstream's recorded `benchmarks/first-chip.json` **bit-for-bit** (`ss worst_setup_slack_ns = 4.294884371149916`); the mutation reproduces exactly (ss violated, 4, exit 1) on macOS-arm64 and Linux-arm64, rust 1.100.0. | closed — adopted as a negative-control oracle (`sky130-rtl-mutation`) |
| F3 | `scripts/audit_release.py` imports `tomllib` (Python ≥ 3.11) but upstream docs list "python3" without a version; jammy's 3.10 fails G3. | mitigated in image (python3.11 default) |
| F4 | Windows-only crates (`windows*`, `winapi*`, `winreg*`: 126 dirs, 1390 MB of 2.9 GB) **cannot be removed** from the vendored registries: cargo's resolver requires every Cargo.lock package to exist in the directory source even for targets it never compiles (`no matching package named windows-sys … required by tempfile`). Evidence: `tools/slim-registry.sh` header. | evaluated — not viable; tool kept as measurement, `--apply` refuses without `FORCE_SLIM=1` |

## 6. SKY130A fixture

`tools/make-sky130-fixture.sh` installs Ciel 3.3.0 into a throwaway venv, runs
`ciel enable --pdk-root <tmp> --pdk sky130A e7a6777d…` (the provider upstream prescribes),
verifies all 11 pinned hashes against `expected.json` **before** copying, and writes
`pdk/` + `pdk.sha256` (44 MB). Consumed as submodule `vendor/external/pdk-sky130` (sibling repo eda-cad-builder-pdk-sky130, subdir rusteda-e7a6777d/). PDK discovery
needs the child directory to be **named `sky130A`** (`Pdk::name()`), wired in `verify.sh`.
