# eda-cad-builder-rust — Offline-rebuildable RustEDA

[Vendored](https://github.com/lab-emi/RustEDA) (lab-emi/RustEDA + 13 module submodules)
into this repo so it can be built and verified **fully offline**, following the
conventions proven in the sibling repo `../eda-cad-builder`:

- only `tools/vendor.sh` and `tools/make-ihp-fixture.sh` ever touch the network;
  every product is committed under `vendor/` and the offline machine fetches nothing;
- pins live in [vendor/MANIFEST.txt](vendor/MANIFEST.txt) (suite + 13 submodule SHAs);
- gate registry single truth = [tools/verify-gates.tsv](tools/verify-gates.tsv),
  count via `tools/verify-gates.sh count`;
- every claim has a **negative control** (validity gate before score).

## Layout

| Path | What |
|---|---|
| `vendor/src/rusteda/` | full recursive checkout (apps workspace + modules/*), `.git` stripped |
| `vendor/registry/` | merged `cargo vendor` tree: crates.io + pinned git deps (RustEDA-Common f971fb6a, RustRCX 1fcbe1f2, RustSpice 5958829a) |
| `vendor/.cargo/config.toml` | source replacements covering every vendored workspace |
| `vendor/pdk/ihp/` + `ihp.sha256` | IHP-Open-PDK @ cc9afba57 trimmed to the 11 files `examples/first-chip/expected.json` pins |
| `vendor/pypkgs/` | wheels for the python harness (pytest, pyyaml) |
| `output/stage/bin/` | built binaries (gitignored) |

## Offline usage

Prereqs (offline machine): `git`, `bash`, python3 (verify only), and Rust **1.100.0**
(via `rustup toolchain install 1.100.0` — the one allowed download; already present → zero network).

```bash
tools/build.sh          # cargo build --locked --release --offline: rusteda + 7 companions
tools/verify.sh         # gates G1..G6 → output/verify/gates.tsv
tools/verify-gates.sh count
tools/audit-offline.sh  # vendor completeness + fetch --offline proof, no .git in vendor
```

## Gates (single truth: tools/verify-gates.tsv)

| Gate | Claim | Judge |
|---|---|---|
| G1 | rusteda + 7 companions built offline | binaries exist |
| G2 | `flow schema` / `flow steps` work | exit 0, nonempty |
| G3 | fixture audit without PDK | `audit_release.py first-chip --fixtures` exit 0 |
| G6 | IHP fixture integrity | 11/11 sha256 match vs `expected.json` pins |
| G4 (pos) | IHP counter full native flow | exit 0 + receipt ok + `design.gds` nonempty |
| G5 (neg) | `--skip lec` | exit 1 + `[PARTIAL]` — proves the judge fails when coverage is missing |

Scoring is receipt-driven: score = native checks passed / 17, only counted when
G4 is green AND the negative control G5 reproduces the documented failure.
Every score row binds to MANIFEST pins + Cargo.lock hashes so toolchain→score
changes are measurable and regressible (same policy as eda-cad-builder Phase 10).

## Re-vendoring (networked machine only)

```bash
tools/vendor.sh [ref]            # clone pins, cargo vendor all 14 workspaces, wheels
tools/make-ihp-fixture.sh        # trim IHP PDK to expected.json's pinned files
```
