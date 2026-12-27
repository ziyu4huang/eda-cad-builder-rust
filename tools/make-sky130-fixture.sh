#!/bin/bash
# tools/make-sky130-fixture.sh — ONLINE tool: fetch the SKY130A PDK at the commit the
# first-chip example pins (vendor/src/rusteda/examples/first-chip/expected.json) through
# Ciel — the provider upstream prescribes — and trim it to exactly the pinned files.
# Product: $OUT/pdk/ (committed) + $OUT/pdk.sha256.
# This is the only networked step for SKY130A (same contract tier as make-ihp-fixture.sh
# and cargo vendor). Ciel itself is installed into a throwaway venv: a cache, never in repo.
#
#   tools/make-sky130-fixture.sh                       # OUT=<repo>/vendor/external/pdk-sky130/rusteda-e7a6777d/pdk
#   OUT=/path/to/eda-cad-builder-pdk-sky130/rusteda-e7a6777d/pdk tools/make-sky130-fixture.sh
set -euo pipefail
REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC="$REPO_ROOT/vendor/src/rusteda"
OUT=${OUT:-$REPO_ROOT/vendor/external/pdk-sky130/rusteda-e7a6777d/pdk}
CIEL_VERSION=${CIEL_VERSION:-3.3.0}
EXPECTED="$SRC/examples/first-chip/expected.json"

read -r COMMIT NAME LIB < <(python3 - "$EXPECTED" <<'PY'
import json,sys
p=json.load(open(sys.argv[1]))["processes"]["sky130"]
print(p["commit"], p["name"], p["library"])
PY
)
export COMMIT NAME LIB

VENV=$(mktemp -d)/venv
TMP=$(mktemp -d)
trap 'rm -rf "$(dirname "$VENV")" "$TMP"' EXIT

echo "== install ciel $CIEL_VERSION (throwaway venv, not in repo) =="
python3 -m venv "$VENV"
"$VENV/bin/pip" install --quiet --disable-pip-version-check "ciel==$CIEL_VERSION"
CIEL="$VENV/bin/ciel"
test -x "$CIEL" || { echo "FATAL: ciel not installed" >&2; exit 2; }

echo "== ciel enable $NAME @ $COMMIT -> $TMP/pdk-root =="
# Flag names follow upstream's examples/first-chip/README.md; older/newer ciel builds
# spell the selector --pdk-family, so fall back to it.
"$CIEL" enable --pdk-root "$TMP/pdk-root" --pdk "$NAME" "$COMMIT" 2>&1 || \
    "$CIEL" enable --pdk-root "$TMP/pdk-root" --pdk-family "$NAME" "$COMMIT" 2>&1

PDK_DIR=$(find "$TMP/pdk-root" -type d -name "$NAME" | head -1)
[ -n "$PDK_DIR" ] && [ -d "$PDK_DIR/libs.ref/$LIB" ] || { echo "FATAL: $NAME not materialised under $TMP/pdk-root" >&2; exit 1; }

echo "== copy pinned files =="
rm -rf "$OUT"; mkdir -p "$OUT"
PINNED=$(python3 - "$EXPECTED" <<'PY'
import json,sys
p=json.load(open(sys.argv[1]))["processes"]["sky130"]
for k,v in p["inputs"].items(): print(k+"\t"+v)
PY
)
while IFS=$'\t' read -r rel sha; do
    src="$PDK_DIR/$rel"
    [ -f "$src" ] || { echo "FATAL: pinned file missing in PDK: $rel" >&2; exit 1; }
    got=$(shasum -a 256 "$src" | cut -d' ' -f1)
    [ "$got" = "$sha" ] || { echo "FATAL: hash mismatch $rel: got $got want $sha" >&2; exit 1; }
    mkdir -p "$OUT/$(dirname "$rel")"
    cp "$src" "$OUT/$rel"
    echo "   ok  $rel"
done <<< "$PINNED"

echo "== hash manifest =="
( cd "$OUT" && shasum -a 256 $(find . -type f | sed 's|^\./||' | sort) ) > "$OUT.sha256"
cat "$OUT.sha256"
echo "sky130 fixture done: $OUT ($COMMIT)"
