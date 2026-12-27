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
| `vendor/pdk/ihp/`, `vendor/pdk/sky130/` | git submodules of the sibling repos `eda-cad-pdk-ihp` / `eda-cad-pdk-sky130`: trimmed PDK fixtures (11 pinned files each) + `pdk.sha256` + first-chip samples |
| `vendor/pypkgs/` | wheels for the python harness (pytest, pyyaml) |
| `output/stage/bin/` | built binaries (gitignored) |

## Offline usage

Prereqs (offline machine): `git`, `bash`, python3 ≥ 3.11 (verify only: `audit_release.py`
needs `tomllib`), and Rust **1.100.0** via `rustup toolchain install 1.100.0` from the
local mirror (`RUSTUP_DIST_SERVER`); already present → zero network.

```bash
tools/build.sh          # cargo build --locked --release --offline: rusteda + 7 companions
FEATURES=default tools/build.sh   # same, keeping default features (gpui GUI; Linux only)
tools/verify.sh         # 16 gates -> output/verify/gates.tsv
tools/verify-gates.sh count
tools/audit-offline.sh  # A1 tree · A2 fetch --offline per vendored ws (isolated CARGO_HOME) · A3 no .git · A4 pins · A5 nothing silently skipped
tools/agentbench/agentbench.sh selfcheck   # 7 assertions on the judge itself
```

Linux proof in docker (`--network none`), see [docs/offline.md](docs/offline.md) §3:

```bash
tools/docker/make-linux-image.sh --force            # phase 1, network allowed
tools/docker/linux-offline.sh --default-features    # phase 2, no network
```

## Gates (single truth: tools/verify-gates.tsv)

| Gate | Claim | Judge |
|---|---|---|
| G1 ×8 | rusteda + 7 companions built offline | binaries exist |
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

## 第二種构建並存:`rusteda-e7a6777d/`(2026-12-27 加入)

[eda-cad-builder-rust](https://github.com/ziyu4huang/eda-cad-builder-rust) 的 flow 以
**open_pdks commit `e7a6777d157a9d94c7ac757457b9e4309e9e9000`**(經 [Ciel](https://github.com/fossi-foundation/ciel)
發佈的 pre-built 包)為 pin,並對 11 個檔案做 sha256 細 pin(見 `rusteda-e7a6777d/samples/first-chip/expected.json`)。
本 repo 原本的 tarballs 是 volare `c6d73a35` 那次 build — 實測 LEF 雜湊不同
(`3a3ea4e9…` vs pin `07836652…`;tt lib / tech LEF / spice 則相同),**不能互代**。
為免同一 PDK 開兩個 repo,改以子目錄並存:

| 路徑 | 构建 | 消費者 |
|---|---|---|
| `tarballs/` | volare `sky130-c6d73a35`(HD 全家族,360 MB) | eda-cad-builder(`vendor/external/sky130`) |
| `rusteda-e7a6777d/` | Ciel / open_pdks `e7a6777d`,只含 11 個 pinned 檔(44 MB)+ `pdk.sha256` + first-chip sample | eda-cad-builder-rust(submodule `vendor/external/pdk-sky130`) |

兩份內容皆未修改(SkyWater Apache-2.0);更新任一份時整個子目錄以單一 commit 取換,並同步消費者的 pin。
