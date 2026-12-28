#!/bin/bash
# tools/agentbench/run-flow.sh — shared runner for the first-chip flow taskpacks.
#
#   run-flow.sh <workdir> <ihp|sky130> <expect.json>
#
# 1. Copies EVERY agent solution file into <workdir>/out/ (design.json required; counter.sdc /
#    counter.sv fall back to the shared sample when absent).
# 2. Runs `rusteda flow run --verify native` into a FRESH <workdir>/out/run (never reuses a
#    previous receipt; a cached proof from an earlier attempt cannot satisfy this one).
# 3. Judges with judge.py (receipt-driven; expect.json = the pack's contract).
# Exit 0 = PASS. RESULT json at $RESULT (default <workdir>/result.json). Nothing the agent
# wrote is executed beyond being read by the flow as RTL/SDC/config.
set -uo pipefail
wd=$1; pdk=$2; expect=$3
[ -n "${RESULT:-}" ] || RESULT="$wd/result.json"
AB=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$AB/../.." && pwd)
BIN="$REPO_ROOT/output/stage/bin"
SUITE="$REPO_ROOT/vendor/src/rusteda/examples/first-chip"
case "$pdk" in
    ihp)    name=ihp-sg13g2; FIX="$REPO_ROOT/vendor/external/pdk-ihp"
            LIB="$FIX/pdk/libs.ref/sg13g2_stdcell/lib/sg13g2_stdcell_typ_1p50V_25C.lib" ;;
    sky130) name=sky130A;    FIX="$REPO_ROOT/vendor/external/pdk-sky130/rusteda-e7a6777d"
            LIB="$FIX/pdk/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib" ;;
    *) echo "run-flow.sh: unknown pdk '$pdk'" >&2; exit 2 ;;
esac
export PDK_FIXTURE="$FIX" PDK_NAME="$name" PDK_LIB_TT="$LIB"   # for pack post-checks

fail() { printf '{"verdict":"FAIL","score":"0/0","reasons":["%s"]}\n' "$1" > "$RESULT"; echo "$1" >&2; exit 1; }

[ -f "$wd/solution/design.json" ] || fail "solution/design.json missing"
[ -x "$BIN/rusteda" ] || fail "TOOL_UNAVAILABLE: rusteda not built (tools/build.sh)"
[ -d "$FIX/pdk" ] || fail "PDK_UNAVAILABLE: $FIX/pdk (tools/submodules.sh init)"
mkdir -p "$wd/out"; rm -rf "$wd/out/run"
# every solution file is staged (designs may name any rtl/sdc file); the two counter files
# fall back to the shared sample only when the solution does not provide them
cp -R "$wd/solution/." "$wd/out/"
for f in counter.sdc counter.sv; do
    [ -f "$wd/out/$f" ] || cp "$FIX/samples/first-chip/$f" "$wd/out/$f"
done
[ -f "$wd/out/design.json" ] || fail "solution/design.json missing"
# hidden testbench: referenced by ABSOLUTE path from the staged design.json, never copied into
# the workdir, so the agent can neither read nor override it (the solution's own design.json
# value for simulation.testbench is replaced; the simulation block itself must be present)
python3 - "$(dirname "$expect")" "$wd/out/design.json" <<'PY' || fail "design.json must keep the simulation block (see task.yaml)"
import json, sys
pack, cfg = sys.argv[1:3]; e = json.load(open(pack + "/expect.json")); d = json.load(open(cfg))
tb = e.get("hidden_testbench")
if tb:
    sim = d.get("simulation") or {}
    sim["testbench"] = pack + "/" + tb; d["simulation"] = sim
    json.dump(d, open(cfg, "w"), indent=2)
PY
root="$wd/out/pdkroot"; rm -rf "$root"; mkdir -p "$root"
ln -sfn "$FIX/pdk" "$root/$name"      # discovery needs the child named exactly ihp-sg13g2 / sky130A
export PDK_ROOT="$root" PATH="$BIN:$PATH" RUSTUP_TOOLCHAIN=1.100.0 CARGO_NET_OFFLINE=true REPO_ROOT

"$BIN/rusteda" flow run --config "$wd/out/design.json" --output "$wd/out/run" \
        --verify native --format text > "$wd/out/flow.log" 2>&1 || true
python3 "$AB/judge.py" --run "$wd/out/run" --expect "$expect" --config "$wd/out/design.json" \
        --suite "$SUITE" --result "$RESULT"
