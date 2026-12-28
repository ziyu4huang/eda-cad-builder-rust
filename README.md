# eda-cad-builder-rust — Offline-rebuildable RustEDA

[Vendored](https://github.com/lab-emi/RustEDA) (lab-emi/RustEDA + 13 module submodules)
into this repo so it can be built and verified **fully offline**, following the
conventions proven in the sibling repo `../eda-cad-builder`:

- networked steps are few and named: `tools/vendor.sh`, `tools/make-ihp-fixture.sh`,
  `tools/make-sky130-fixture.sh`, `tools/docker/make-linux-image.sh` (phase 1);
  everything they produce is committed under `vendor/` — the offline machine fetches nothing
  except the **Rust toolchain from its rustup mirror** (a local cache, never in the repo);
- pins live in [vendor/MANIFEST.txt](vendor/MANIFEST.txt) (suite + 13 submodule SHAs);
- gate registry single truth = [tools/verify-gates.tsv](tools/verify-gates.tsv),
  count via `tools/verify-gates.sh count` (16);
- every claim has a **negative control** (validity gate before score);
- the offline contract, its proofs and every pitfall hit on the way: [docs/offline.md](docs/offline.md).

## Layout

| Path | What |
|---|---|
| `vendor/src/rusteda/` | full recursive checkout (apps workspace + modules/*), `.git` stripped |
| `vendor/registry-<ws>/` | `cargo vendor` tree per workspace (cargo prunes a shared dir, so one dir per workspace); 8 built workspaces, ~2.9 GB |
| `vendor/cfg/<ws>.txt` | verbatim `cargo vendor` source-replacement blocks; `tools/build.sh` generates each `.cargo/config.toml` (absolute `directory` paths) at build time |
| `vendor/UNBUILT.txt` | the 6 source-only workspaces (no registry, not built, not audited by A2) |
| `vendor/external/pdk-ihp/`, `vendor/external/pdk-sky130/rusteda-e7a6777d/` | git submodules: `../eda-cad-builder-pdk-ihp`, and `../eda-cad-builder-pdk-sky130` (subdir `rusteda-e7a6777d/`, which also holds eda-cad-builder's volare tarballs): trimmed PDK fixtures (11 pinned files each) + `pdk.sha256` + first-chip samples |
| `vendor/pypkgs/` | wheels for the python harness (pytest, pyyaml) |
| `output/stage/bin/` | built binaries (gitignored) |

## Offline usage

Prereqs (offline machine): `git`, `bash`, python3 ≥ 3.11 (verify only: `audit_release.py`
needs `tomllib`), and Rust **1.100.0** via `rustup toolchain install 1.100.0` from the
local mirror (`RUSTUP_DIST_SERVER`); already present → zero network.

```bash
tools/submodules.sh init # PDK submodules at the gitlink pins (sparse sky130; docs/offline.md §1b)
tools/build.sh          # cargo build --locked --release --offline: rusteda + 8 companions
FEATURES=default tools/build.sh   # same, keeping default features (gpui GUI; macOS needs the Xcode Metal Toolchain component)
tools/verify.sh         # 17 gates -> output/verify/gates.tsv
tools/verify-gates.sh count
tools/audit-offline.sh  # A1 tree · A2 fetch --offline per vendored ws (isolated CARGO_HOME) · A3 no .git · A4 pins · A5 nothing silently skipped · A6 submodules at pin (+sparse set) · A7 license contract
tools/agentbench/agentbench.sh selfcheck   # 28 controls: pos/neg, tamper, F1 guard, digest stability, code packs, functional oracles
```

Linux proof in docker (`--network none`), see [docs/offline.md](docs/offline.md) §3:

```bash
tools/docker/make-linux-image.sh --force            # phase 1, network allowed
tools/docker/linux-offline.sh --default-features    # phase 2, no network
```

## Gates (single truth: tools/verify-gates.tsv)

| Gate | Claim | Judge |
|---|---|---|
| G1 ×9 | rusteda + 8 companions built offline | binaries exist |
| G2 | `flow schema` / `flow steps` work | exit 0, nonempty |
| G3 | fixture audit without PDK | `audit_release.py first-chip --fixtures` exit 0 |
| G6 | IHP fixture integrity | 11/11 sha256 match vs `expected.json` pins |
| G7 | SKY130A fixture integrity | 11/11 sha256 match vs `expected.json` pins |
| G4 (pos) | IHP counter full native flow | exit 0 + receipt ok + 17/17 + `design.gds` nonempty |
| G5 (neg) | `--skip lec` | exit 1 + `[PARTIAL]` — proves the judge fails when coverage is missing |
| G8 (pos) | SKY130A counter full native flow | exit 0 + receipt ok + 17/17 + gds (upstream expects a timing FAIL — see docs/offline.md F2) |

Scoring is receipt-driven: score = native checks passed / 17, only counted when the
positive gate is green AND a negative control reproduces the documented failure.
Every score row binds to MANIFEST pins + Cargo.lock hashes so toolchain→score
changes are measurable and regressible (same policy as eda-cad-builder Phase 10).
Self-development loop: [docs/self-loop.md](docs/self-loop.md), [tools/agentbench/](tools/agentbench/README.md).

## Re-vendoring (networked machine only)

```bash
tools/vendor.sh [ref]            # clone pins, cargo vendor all workspaces, wheels
tools/make-ihp-fixture.sh        # trim IHP PDK to expected.json's pinned files
tools/make-sky130-fixture.sh     # trim SKY130A (via Ciel) to the pinned files
```

## 授權(License)

自有程式碼(`tools/`、`tests/`、`docs/`)= **Apache-2.0**,見 [LICENSE](LICENSE)。`vendor/*` 與
`vendor/external/*` 是上游來源 / 資料,**各自沿用上游授權**(隨來源樹內的 LICENSE / COPYING);
每個 vendored 來源與 crate 的授權、證據檔登記在 [`vendor/LICENSES.tsv`](vendor/LICENSES.tsv)
(人工確認;`tools/license-lint.sh` + audit A7 把關:新增 vendored 組件必補一列)。

