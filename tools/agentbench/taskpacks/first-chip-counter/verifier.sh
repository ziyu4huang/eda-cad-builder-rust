#!/bin/bash
# taskpack first-chip-counter verifier — receipt-driven judge.
# $1 = workdir with solution/design.json; RESULT json written to $RESULT.
# Requires: exit 0, ok=true, total=17, passed=17, partial/skipped/blocked=0, gds nonempty.
set -uo pipefail
wd=$1
REPO_ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
SRC="$REPO_ROOT/vendor/src/rusteda"
BIN="$REPO_ROOT/output/stage/bin/rusteda"
SAMPLES="$REPO_ROOT/vendor/external/pdk-ihp/samples/first-chip"
[ -n "${RESULT:-}" ] || RESULT="$wd/result.json"

fail() { printf '{"score":"0/17","reason":"%s"}\n' "$1" > "$RESULT"; echo "$1" >&2; exit 1; }

[ -f "$wd/solution/design.json" ] || fail "solution/design.json missing"
[ -x "$BIN" ] || fail "rusteda not built (tools/build.sh)"

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
ln -sfn "$REPO_ROOT/vendor/external/pdk-ihp/pdk" "$tmp/ihp-sg13g2"
export PDK_ROOT="$tmp" PATH="$REPO_ROOT/output/stage/bin:$PATH"

# Solution owns design.json; RTL/SDC come from the shared sample repo.
cp "$wd/solution/design.json" "$wd/out/design.json"
cp "$SAMPLES/counter.sv" "$SAMPLES/counter.sdc" "$wd/out/"

"$BIN" flow run --config "$wd/out/design.json" --output "$wd/out/run" \
        --verify native --format text > "$wd/out/flow.log" 2>&1 || \
    fail "flow run failed (see typed errors below)"

python3 - "$wd/out/run/flow-receipt.json" "$wd/out/run/artifacts/export_gds/design.gds" "$RESULT" <<'PY'
import json, os, sys
receipt, gds, out = sys.argv[1], sys.argv[2], sys.argv[3]
r = json.load(open(receipt))
m = r.get("manufacturability", {}).get("metrics", {})
ok = (r.get("ok") and m.get("total") == 17 and m.get("passed") == 17
      and m.get("partial") == 0 and m.get("skipped") == 0
      and m.get("failed_or_blocked") == 0 and os.path.getsize(gds) > 0)
json.dump({"score": f"{m.get('passed')}/{m.get('total')}", "ok": bool(r.get("ok")),
           "total": m.get("total"), "passed": m.get("passed"), "skipped": m.get("skipped"),
           "partial": m.get("partial"), "failed_or_blocked": m.get("failed_or_blocked"),
           "gds": os.path.getsize(gds), "verdict": "PASS" if ok else "FAIL"}, open(out, "w"))
sys.exit(0 if ok else 1)
PY
