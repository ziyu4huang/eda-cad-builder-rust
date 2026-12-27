#!/bin/bash
# taskpack rtl-equiv — functional change judged by equivalence against a HIDDEN golden RTL.
# 1. run-flow.sh: the agent's counter.sv through the flow with the default positive contract.
# 2. rustsys lec --gold hidden/counter_golden.sv --gate <synth/mapped.v of the agent RTL>:
#    the synthesized agent RTL must be formally equivalent to the golden reference
#    (same invocation the flow's own `lec` step uses). Anything else = LEC_GOLDEN_NOT_EQUIVALENT.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
wd=$1; rc=0
bash "$here/../../run-flow.sh" "$wd" ihp "$here/expect.json" || rc=$?
[ $rc -eq 0 ] || exit $rc
REPO_ROOT=$(cd "$here/../../../.." && pwd)
BIN="$REPO_ROOT/output/stage/bin"
PDK_FIXTURE="$REPO_ROOT/vendor/external/pdk-ihp"
[ -f "$wd/out/run/artifacts/synth/mapped.v" ] || { echo "no synthesized netlist to compare" >&2; exit 1; }
LIB="$PDK_FIXTURE/pdk/libs.ref/sg13g2_stdcell/lib/sg13g2_stdcell_typ_1p50V_25C.lib"
"$BIN/rustsys" lec --json --assume-full-case --top counter --threads 2 \
    --gold "$here/hidden/counter_golden.sv" --gate "$wd/out/run/artifacts/synth/mapped.v" \
    --lib "$LIB" > "$wd/out/lec-golden.json" 2> "$wd/out/lec-golden.err" || true
python3 - "$wd/out/lec-golden.json" "${RESULT:-$wd/result.json}" <<'PY'
import json, sys
lec_path, result_path = sys.argv[1], sys.argv[2]
r = json.load(open(result_path))
try:
    lec = json.load(open(lec_path)); status = lec.get("status")
except Exception as e:
    status = f"unreadable ({e})"
if status != "equivalent":
    r["verdict"] = "FAIL"; r["score_value"] = None
    r.setdefault("reasons", []).append(f"LEC_GOLDEN_NOT_EQUIVALENT: rustsys lec status={status}")
json.dump(r, open(result_path, "w"), indent=1, sort_keys=True)
print(json.dumps({"verdict": r["verdict"], "reasons": r.get("reasons")}))
sys.exit(0 if r["verdict"] == "PASS" else 1)
PY
