#!/bin/bash
# tools/make-ihp-fixture.sh — ONLINE tool: trim IHP-Open-PDK to exactly the files
# the first-chip example pins in vendor/src/rusteda/examples/first-chip/expected.json.
# Product: vendor/external/pdk-ihp/ (committed) + hashes in vendor/external/pdk-ihp.sha256.
# Offline machines use this fixture via PDK_ROOT pointing at a dir containing
# an `ihp` symlink to vendor/external/pdk-ihp (verify.sh wires this up).
set -euo pipefail
REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC="$REPO_ROOT/vendor/src/rusteda"
COMMIT=$(python3 - "$SRC/examples/first-chip/expected.json" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["processes"]["ihp"]["commit"])
PY
)
OUT="$REPO_ROOT/vendor/external/pdk-ihp"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
echo "== sparse-clone IHP-Open-PDK@$COMMIT =="
git clone --quiet --filter=blob:none --no-checkout \
    https://github.com/IHP-GmbH/IHP-Open-PDK.git "$TMP/pdk"
git -C "$TMP/pdk" checkout --quiet --detach "$COMMIT"
FILES=$(python3 - "$SRC/examples/first-chip/expected.json" <<'PY'
import json,sys
print("\n".join(json.load(open(sys.argv[1]))["processes"]["ihp"]["inputs"]))
PY
)
# All pinned paths live under sg13g2 — sparse-checkout those two top dirs.
# Pinned paths in expected.json are relative to ihp-sg13g2/ inside the repo.
git -C "$TMP/pdk" sparse-checkout set ihp-sg13g2/libs.ref/sg13g2_stdcell ihp-sg13g2/libs.tech
git -C "$TMP/pdk" checkout --quiet 2>/dev/null || git -C "$TMP/pdk" checkout
# Materialize submodules only for the sparse paths.
git -C "$TMP/pdk" submodule update --init --recursive --depth 1 \
    ihp-sg13g2/libs.ref/sg13g2_stdcell 2>/dev/null || \
    git -C "$TMP/pdk" submodule update --init --recursive --depth 1 || true
echo "== copy pinned files =="
rm -rf "$OUT"; mkdir -p "$OUT"
while IFS= read -r f; do
    src="ihp-sg13g2/$f"
    [ -f "$TMP/pdk/$src" ] || { echo "FATAL: pinned file missing in PDK: $src" >&2; exit 1; }
    mkdir -p "$OUT/$(dirname "$f")"
    cp "$TMP/pdk/$src" "$OUT/$f"
done <<< "$FILES"
echo "== hash manifest =="
( cd "$OUT" && shasum -a 256 $(find . -type f | sed 's|^\./||' | sort) ) > "$REPO_ROOT/vendor/external/pdk-ihp.sha256"
cat "$REPO_ROOT/vendor/external/pdk-ihp.sha256"
echo "ihp fixture done: $OUT"
