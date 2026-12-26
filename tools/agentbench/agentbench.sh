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
export RUSTUP_TOOLCHAIN=1.100.0 CARGO_NET_OFFLINE=true
export PATH="$REPO_ROOT/output/stage/bin:$PATH"
mkdir -p "$WORK"

commit() { git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || echo nocommit; }
os_arch() { echo "$(uname -s | tr A-Z a-z)-$(uname -m)"; }
ledger_row() { # pack verdict score notes
    ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$ts" "$1" "$(commit)" "$(os_arch)" "$2" "$3" "$4" >> "$LEDGER"
}

pack_verify() { # $1 pack, $2 workdir — runs verifier, echoes verdict PASS|FAIL
    local pack=$1 wd=$2
    local result="$wd/result.json"
    rm -rf "$wd/out"; mkdir -p "$wd/out"
    (cd "$wd" && RESULT="$result" bash "$PACKS/$pack/verifier.sh" "$wd" > "$wd/verifier.log" 2>&1)
    local rc=$?
    [ "$rc" -eq 0 ] && echo PASS || echo FAIL
}

do_verify() {
    local pack=$1 wd="$WORK/$1"
    mkdir -p "$wd/solution"
    # seed known-good solution on first use (baseline), never overwrite agent edits
    if [ -z "$(ls -A "$wd/solution" 2>/dev/null)" ]; then
        cp "$PACKS/$pack/seed/"* "$wd/solution/" 2>/dev/null
    fi
    v=$(pack_verify "$pack" "$wd")
    score=$(python3 -c "import json,sys;
try: m=json.load(open('$wd/result.json')); print(m.get('score','0/0'))
except Exception: print('n/a')" 2>/dev/null || echo n/a)
    ledger_row "$pack" "$v" "$score" "verifier"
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
    # S1: gate registry count > 0
    n=$(bash "$REPO_ROOT/tools/verify-gates.sh" count)
    [ "$n" -gt 0 ] && echo "S1 PASS gates=$n" || { echo "S1 FAIL gates=$n"; rc=1; }
    # S2: positive — seeded solution passes the pack verifier
    v=$(do_verify first-chip-counter 2>/dev/null | head -1)
    echo "$v" | grep -q PASS && echo "S2 PASS ($v)" || { echo "S2 FAIL ($v)"; rc=1; }
    # S3: judge tamper — tampered solution (lec dropped) must FAIL
    wd1="$WORK/first-chip-counter"
    python3 - "$wd1/solution/design.json" <<'PY'
import json,sys
p=sys.argv[1]; d=json.load(open(p)); d["lec"]=False; json.dump(d,open(p,"w"),indent=2)
PY
    v=$(pack_verify first-chip-counter "$wd1")
    [ "$v" = FAIL ] && echo "S3 PASS tampered solution rejected" || { echo "S3 FAIL tampered solution ACCEPTED"; rc=1; }
    # S4: restore seed, must pass again (verifier not stateful)
    rm -rf "$wd1/solution" "$wd1/out"; mkdir -p "$wd1/solution"
    cp "$PACKS/first-chip-counter/seed/"* "$wd1/solution/"
    v=$(pack_verify first-chip-counter "$wd1")
    [ "$v" = PASS ] && echo "S4 PASS seed restores PASS" || { echo "S4 FAIL"; rc=1; }
    # S5: negctl pack passes (its verifier requires the documented failure)
    wd2="$WORK/skip-lec-negctl"; mkdir -p "$wd2/solution"
    cp "$PACKS/skip-lec-negctl/seed/"* "$wd2/solution/" 2>/dev/null
    v=$(pack_verify skip-lec-negctl "$wd2")
    [ "$v" = PASS ] && echo "S5 PASS negctl control green" || { echo "S5 FAIL"; rc=1; }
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
