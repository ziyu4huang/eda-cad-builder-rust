#!/bin/bash
# tools/agentbench/agentbench.sh — self-dev loop driver (verify / feedback / report / selfcheck)
# Receipt-driven verdicts; isolated workdirs; whitelist feedback; ledger binds score↔commit.
set -uo pipefail
REPO_ROOT=$(cd "$(dirname "$0")/../.." && pwd)
AB="$REPO_ROOT/tools/agentbench"
PACKS="$AB/taskpacks"
WORK="$REPO_ROOT/.work/agentbench"
LEDGER="$AB/ledger.tsv"
GATES="$REPO_ROOT/output/verify/gates.tsv"
CODE_PACKS="lvs-erc-welltap drc-rule-import rcx-openrcx-width rustsys-defects"   # code-level packs (run-code.sh)
export RUSTUP_TOOLCHAIN=1.100.0 CARGO_NET_OFFLINE=true
export PATH="$REPO_ROOT/output/stage/bin:$PATH"
mkdir -p "$WORK"

commit() { git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || echo nocommit; }
os_arch() { echo "$(uname -s | tr A-Z a-z)-$(uname -m)"; }
ledger_row() { # pack verdict score notes
    ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$ts" "$1" "$(commit)" "$(os_arch)" "$2" "$3" "$4" >> "$LEDGER"
}

# result field helper (python; the result json is the only truth)
rf() { python3 -c "import json,sys
try: r=json.load(open('$1')); v=r$2; print('' if v is None else v)
except Exception: print('')" 2>/dev/null; }

pack_verify() { # $1 pack, $2 workdir — runs verifier, echoes verdict PASS|FAIL
    local pack=$1 wd=$2
    local result="$wd/result.json"
    rm -rf "$wd/out"; mkdir -p "$wd/out"
    (cd "$wd" && RESULT="$result" bash "$PACKS/$pack/verifier.sh" "$wd" > "$wd/verifier.log" 2>&1)
    local rc=$?
    [ "$rc" -eq 0 ] && echo PASS || echo FAIL
}

# run a pack verifier on an arbitrary solution dir in a scratch workdir; echo "VERDICT|reasons"
pack_probe() { # $1 pack, $2 solution dir, $3 scratch name
    local wd="$WORK/probe-$3-$1"
    rm -rf "$wd"; mkdir -p "$wd/solution"
    cp -R "$2/"* "$wd/solution/" 2>/dev/null
    local v; v=$(pack_verify "$1" "$wd")
    echo "$v|$(rf "$wd/result.json" "['reasons']")"
}

do_verify() {
    local pack=$1 wd="$WORK/$1"
    mkdir -p "$wd/solution"
    # seed known-good solution on first use (baseline), never overwrite agent edits
    if [ -z "$(ls -A "$wd/solution" 2>/dev/null)" ]; then
        cp -R "$PACKS/$pack/seed/"* "$wd/solution/" 2>/dev/null
    fi
    v=$(pack_verify "$pack" "$wd")
    score=$(python3 -c "import json,sys;
try: m=json.load(open('$wd/result.json')); print(m.get('score','0/0'))
except Exception: print('n/a')" 2>/dev/null || echo n/a)
    # notes carry the ranking metric and the outcome digest (receipt with timings/paths removed)
    notes="verifier wl=$(rf "$wd/result.json" "['score_value']") norm=$(rf "$wd/result.json" "['norm_sha256']")$(rf "$wd/result.json" "['reasons']" | sed 's/^/ reasons=/')"
    ledger_row "$pack" "$v" "$score" "$notes"
    echo "[$pack] $v score=$score workdir=$wd"
    [ "$v" = PASS ]
}

do_feedback() {
    local pack=$1
    local wd="$WORK/$pack"
    python3 - "$wd" "$PACKS/$pack" > "$wd/feedback.md" <<'PY'
import json, pathlib, re, sys
wd, packdir = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
out = ["# Feedback (whitelist-filtered; raw logs stay in workdir)\n"]
# 1) verifier.log typed error ids and gate-shaped lines only
log = wd / "verifier.log"
if log.exists():
    for line in log.read_text(errors="replace").splitlines():
        if re.search(r"error\[[A-Z_]+\]|PASS|FAIL|native checks|missing|not on PATH", line):
            out.append(line.rstrip())
# 2) receipt metrics
res = wd / "result.json"
if res.exists():
    try:
        m = json.loads(res.read_text())
        out.append("metrics: " + json.dumps({k: m[k] for k in sorted(m) if k != "score"}))
        out.append("score: " + str(m.get("score")))
    except Exception as e:
        out.append(f"result.json unreadable: {e}")
# 3) gate table
gates = pathlib.Path("output/verify/gates.tsv")
if gates.exists():
    fails = [l for l in gates.read_text().splitlines() if l.endswith("FAIL")]
    out.append(f"gates FAIL count: {len(fails)}")
    out.extend(fails)
print("\n".join(out))
PY
    echo "feedback -> $wd/feedback.md"
}

do_report() {
    echo "== ledger ($(wc -l < "$LEDGER" | tr -d ' ') rows) =="
    tail -10 "$LEDGER"
    echo "== score vs commit =="
    awk -F'\t' 'NR>1 {print $3, $1, $2, $5, $6}' "$LEDGER" | tail -10
}

do_selfcheck() {
    local rc=0 wd="$WORK/selfcheck"
    rm -rf "$wd"; mkdir -p "$wd"
    echo "-- selfcheck (pos/neg controls; every control first asserts the bad case exists)"
    expect() { # $1 id, $2 probe output "VERDICT|reasons", $3 want verdict, $4 want substring in reasons ("" = none)
        local got=${2%%|*} reasons=${2#*|}
        if [ "$got" = "$3" ] && { [ -z "$4" ] || printf '%s' "$reasons" | grep -q -- "$4"; }; then
            echo "$1 PASS ($got${4:+, $4})"
        else
            echo "$1 FAIL got=$got reasons=$reasons want=$3${4:+ + /$4/}"; rc=1
        fi
    }
    # S1: gate registry count > 0
    n=$(bash "$REPO_ROOT/tools/verify-gates.sh" count)
    [ "$n" -gt 0 ] && echo "S1 PASS gates=$n" || { echo "S1 FAIL gates=$n"; rc=1; }
    # S2: positive — seeded solution passes the pack verifier
    v=$(do_verify first-chip-counter 2>/dev/null | head -1)
    echo "$v" | grep -q PASS && echo "S2 PASS ($v)" || { echo "S2 FAIL ($v)"; rc=1; }
    d1=$(rf "$WORK/first-chip-counter/result.json" "['norm_sha256']")
    # S3: judge tamper — tampered solution (lec dropped) must FAIL
    wd1="$WORK/first-chip-counter"
    python3 - "$wd1/solution/design.json" <<'PY'
import json,sys
p=sys.argv[1]; d=json.load(open(p)); d["lec"]=False; json.dump(d,open(p,"w"),indent=2)
PY
    v=$(pack_verify first-chip-counter "$wd1")
    [ "$v" = FAIL ] && echo "S3 PASS tampered solution rejected" || { echo "S3 FAIL tampered solution ACCEPTED"; rc=1; }
    expect S3b "$(pack_probe first-chip-counter "$WORK/first-chip-counter/solution" s3b)" FAIL COVERAGE_INCOMPLETE
    # S4: restore seed, must pass again (verifier not stateful)
    rm -rf "$wd1/solution" "$wd1/out"; mkdir -p "$wd1/solution"
    cp "$PACKS/first-chip-counter/seed/"* "$wd1/solution/"
    v=$(pack_verify first-chip-counter "$wd1")
    [ "$v" = PASS ] && echo "S4 PASS seed restores PASS" || { echo "S4 FAIL"; rc=1; }
    d2=$(rf "$wd1/result.json" "['norm_sha256']")
    # S13: outcome digest is stable across independent reruns of the same solution
    [ -n "$d1" ] && [ "$d1" = "$d2" ] && echo "S13 PASS norm digest stable ($d1)" || { echo "S13 FAIL digest $d1 vs $d2"; rc=1; }
    # S5: negctl pack passes (its verifier requires the documented failure)
    wd2="$WORK/skip-lec-negctl"; mkdir -p "$wd2/solution"
    cp "$PACKS/skip-lec-negctl/seed/"* "$wd2/solution/" 2>/dev/null
    v=$(pack_verify skip-lec-negctl "$wd2")
    [ "$v" = PASS ] && echo "S5 PASS negctl control green" || { echo "S5 FAIL"; rc=1; }
    # S8: timing-7ns discriminates — seed (10 ns) must FAIL on the period actually used, reference (7 ns) must PASS
    expect S8a "$(pack_probe timing-7ns "$PACKS/timing-7ns/seed" s8a)" FAIL SDC_PERIOD_MISMATCH
    expect S8b "$(pack_probe timing-7ns "$PACKS/timing-7ns/reference" s8b)" PASS ""
    # S9: sky130-counter positive; S10: sky130-rtl-mutation negative control (upstream's own arm)
    expect S9  "$(pack_probe sky130-counter "$PACKS/sky130-counter/seed" s9)" PASS ""
    expect S10 "$(pack_probe sky130-rtl-mutation "$PACKS/sky130-rtl-mutation/seed" s10)" PASS ""
    # S11: rtl-equiv — unchanged counter is NOT equivalent to the hidden golden; the reference is
    expect S11a "$(pack_probe rtl-equiv "$PACKS/rtl-equiv/seed" s11a)" FAIL LEC_GOLDEN_NOT_EQUIVALENT
    expect S11b "$(pack_probe rtl-equiv "$PACKS/rtl-equiv/reference" s11b)" PASS ""
    # S12: F1 guard — config says 10, SDC says 7 (CTS/STA period divergence) must be rejected even though the flow passes 17/17
    p="$WORK/probe-s12"; rm -rf "$p"; mkdir -p "$p/solution"; cp "$PACKS/timing-7ns/reference/"* "$p/solution/"
    sed -i.bak 's/"clock_period_ns": 7.0/"clock_period_ns": 10.0/' "$p/solution/design.json" && rm -f "$p/solution/design.json.bak"
    expect S12 "$(pack_probe first-chip-counter "$p/solution" s12)" FAIL SDC_PERIOD_MISMATCH
    # S16: rtl-sim — functional oracle (hidden RustSim testbench): seed fails the sim assertion, reference passes,
    #     and dropping the simulation block (no sim step) is rejected
    expect S16a "$(pack_probe rtl-sim "$PACKS/rtl-sim/seed" s16a)" FAIL STEP_MISSING_OR_FAILED
    expect S16b "$(pack_probe rtl-sim "$PACKS/rtl-sim/reference" s16b)" PASS ""
    # S17: uart-tx — a design written from a spec, judged by a hidden RustSim testbench (seed = compilable MSB-first transmitter)
    expect S17a "$(pack_probe uart-tx "$PACKS/uart-tx/seed" s17a)" FAIL STEP_MISSING_OR_FAILED
    expect S17b "$(pack_probe uart-tx "$PACKS/uart-tx/reference" s17b)" PASS ""
    # S14/S15: code-level packs — seed FAILS the hidden tests, reference PASSES (incl. companion rebuild + flow)
    local n=0
    for cp_ in $CODE_PACKS; do
        [ -d "$PACKS/$cp_" ] || { echo "S14/$cp_ FAIL pack missing"; rc=1; continue; }
        n=$((n+1))
        expect "S14.$n $cp_ seed" "$(pack_probe "$cp_" "$PACKS/$cp_/seed" s14)" FAIL HIDDEN_TEST_FAILED
        expect "S15.$n $cp_ reference" "$(pack_probe "$cp_" "$PACKS/$cp_/reference" s15)" PASS ""
    done
    # S6: feedback leak check — feedback must not embed raw log paths/bodies
    do_feedback first-chip-counter >/dev/null 2>&1
    if grep -qE "error\[|PASS|FAIL" "$WORK/first-chip-counter/feedback.md" && \
       ! grep -q "counter-ihp.log" "$WORK/first-chip-counter/feedback.md"; then
        echo "S6 PASS feedback whitelist-shaped, no raw log leak"
    else
        echo "S6 FAIL feedback leak/empty"; rc=1
    fi
    # S7: ledger row shape (7 tab-separated fields)
    bad=$(awk -F'\t' 'NF!=7' "$LEDGER" | wc -l | tr -d ' ')
    [ "$bad" -eq 0 ] && echo "S7 PASS ledger rows well-formed" || { echo "S7 FAIL $bad malformed rows"; rc=1; }
    echo "selfcheck rc=$rc"
    exit "$rc"
}

case "${1:-}" in
    verify)   do_verify "$2" ;;
    feedback) do_feedback "$2" ;;
    report)   do_report ;;
    selfcheck) do_selfcheck ;;
    *) echo "usage: agentbench.sh verify|feedback <pack> | report | selfcheck" >&2; exit 2 ;;
esac
