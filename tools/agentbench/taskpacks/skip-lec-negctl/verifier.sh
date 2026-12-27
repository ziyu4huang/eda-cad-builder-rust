#!/bin/bash
# taskpack skip-lec-negctl — NEGATIVE CONTROL for the judge itself.
# Runs the flow with lec skipped; the run MUST fail with [PARTIAL] + exit 1
# and receipt skipped_checks containing "lec". If it "passes", the judge is
# broken and no score in this sweep may be counted.
set -uo pipefail
wd=$1
REPO_ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
SRC="$REPO_ROOT/vendor/src/rusteda"
BIN="$REPO_ROOT/output/stage/bin/rusteda"
[ -n "${RESULT:-}" ] || RESULT="$wd/result.json"

fail() { printf '{"score":"n/a","negctl":"BROKEN","reason":"%s"}\n' "$1" > "$RESULT"; echo "$1" >&2; exit 1; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
ln -sfn "$REPO_ROOT/vendor/external/pdk-ihp/pdk" "$tmp/ihp-sg13g2"
export PDK_ROOT="$tmp" PATH="$REPO_ROOT/output/stage/bin:$PATH"

mkdir -p "$wd/out"
cp "$wd/solution/design.json" "$wd/out/design.json" 2>/dev/null || \
    cp "$SRC/examples/first-chip/ihp.design.json" "$wd/out/design.json"
cp "$SRC/examples/first-chip/counter.sv" "$SRC/examples/first-chip/counter.sdc" "$wd/out/"

set +e
"$BIN" flow run --config "$wd/out/design.json" --output "$wd/out/run" \
        --skip lec --format text > "$wd/out/flow.log" 2>&1
rc=$?
set -e

grep -q '\[PARTIAL\]' "$wd/out/flow.log" || fail "no [PARTIAL] — negctl judge broken (rc=$rc)"
[ "$rc" -eq 1 ] || fail "exit $rc, expected 1 — negctl judge broken"
python3 - "$wd/out/run/flow-receipt.json" "$RESULT" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
sk = r.get("skipped_checks") or r.get("manufacturability", {}).get("metrics", {}).get("skipped_checks", [])
assert "lec" in sk, f"lec not in skipped_checks: {sk}"
json.dump({"score": "n/a", "negctl": "OK", "skipped_checks": sk}, open(sys.argv[2], "w"))
PY
echo "negctl OK"
