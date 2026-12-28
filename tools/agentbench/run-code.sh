#!/bin/bash
# tools/agentbench/run-code.sh — runner for CODE-level taskpacks (Loop B v2).
#
#   run-code.sh <workdir> <expect.json>
#
# The agent edits Rust source in `solution/`, a mirror of the module workspace's relative
# layout (e.g. solution/crates/rustlvs-erc/src/lib.rs). The verifier:
#   1. stages a private copy of vendor/src/rusteda/modules/<workspace> (no target/, .work, .cargo),
#   2. overlays solution/ — only paths under the task's crate dirs are accepted
#      (SOLUTION_PATH_FORBIDDEN otherwise); Cargo.lock is never regenerated (--locked),
#   3. copies the pack's hidden tests into the staged crate (never visible in the workdir),
#   4. cargo test --locked --offline -p <crates>  → every test must pass: hidden AND the
#      crate's existing tests (regression protection),
#   5. optionally rebuilds the companion binary from the staged tree and runs a flow pack
#      with `tools.<companion>` pointing at it — the change must keep the flow green,
#   6. writes result.json: score "hidden passed/total", score_value = flow wirelength (or null),
#      norm_sha256 = sha256 of the solution/ sources (code↔verdict binding).
# Nothing from solution/ runs outside cargo test / the companion binary the flow invokes.
set -uo pipefail
wd=$1; expect=$2
wd=$(cd "$wd" 2>/dev/null && pwd) || { echo "workdir not found: $1" >&2; exit 2; }   # absolute from here on
expect=$(cd "$(dirname "$expect")" && pwd)/$(basename "$expect")
[ -n "${RESULT:-}" ] || RESULT="$wd/result.json"
case "$RESULT" in /*) ;; *) RESULT="$PWD/$RESULT" ;; esac
AB=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$AB/../.." && pwd)
PACKS="$AB/taskpacks"
export RUSTUP_TOOLCHAIN=1.100.0 CARGO_NET_OFFLINE=true CARGO_TERM_COLOR=never

fail() { printf '{"verdict":"FAIL","score":"0/0","reasons":["%s"]}\n' "$1" > "$RESULT"; echo "$1" >&2; exit 1; }

workspace=$(python3 -c "import json,sys; e=json.load(open(sys.argv[1])); print(e['workspace'])" "$expect" 2>/dev/null) || fail "expect.json unreadable"
crates=$(python3 -c "import json,sys; e=json.load(open(sys.argv[1])); print(' '.join(e['crates']))" "$expect")
companion=$(python3 -c "import json,sys; e=json.load(open(sys.argv[1])); print(e.get('companion',''))" "$expect")
flow_pack=$(python3 -c "import json,sys; e=json.load(open(sys.argv[1])); print(e.get('flow_pack',''))" "$expect")
timeout_secs=$(python3 -c "import json,sys; e=json.load(open(sys.argv[1])); print(e.get('timeout_secs',900))" "$expect")
WS="$REPO_ROOT/vendor/src/rusteda/modules/$workspace"
[ -d "$WS" ] || fail "workspace $workspace not vendored"
[ -d "$wd/solution" ] && [ -n "$(ls -A "$wd/solution" 2>/dev/null)" ] || fail "solution/ missing or empty"
[ -f "$REPO_ROOT/vendor/cfg/$workspace.txt" ] || fail "vendor/cfg/$workspace.txt missing (run tools/vendor.sh)"
command -v cargo >/dev/null || fail "TOOL_UNAVAILABLE: cargo not found"

# run a command with a wall-clock limit (no coreutils `timeout` on macOS)
run_limited() { # $1 secs, rest = command
    local secs=$1; shift
    "$@" & local pid=$!
    ( sleep "$secs"; kill -TERM "$pid" 2>/dev/null ) & local watchdog=$!
    wait "$pid"; local rc=$?
    kill -TERM "$watchdog" 2>/dev/null; wait "$watchdog" 2>/dev/null
    return $rc
}

# 1+2. stage the workspace, overlay the solution (crate dirs only)
MODULES="$REPO_ROOT/vendor/src/rusteda/modules"
# Staging lives OUTSIDE the agent workdir and is removed on exit: the hidden tests must never be
# readable from .work/agentbench/<pack>/ (only cargo-test.log, with test names, stays in out/).
stage_root="$REPO_ROOT/.work/_stage/$(basename "$wd")-$$"
trap 'rm -rf "$stage_root"' EXIT
stage="$stage_root/modules/$workspace"; mkdir -p "$stage"
rsync -a --exclude target --exclude .work --exclude .cargo "$WS/" "$stage/"
# cross-module path deps (RustLVS -> RustRCX/crates/*, RustDRC -> RustLayout/crates/*) resolve
# against ../../<module>; give every sibling module its vendored name as a read-only symlink
for sib in "$MODULES"/*; do [ "$(basename "$sib")" = "$workspace" ] || ln -s "$sib" "$stage_root/modules/$(basename "$sib")"; done
# crate dirs anywhere in the workspace (RustLVS/DRC/RCX keep them at crates/<c>; RustSys nests
# crates/verify/<c>, RustSTA crates/<group>/<c>) — never under target/ or .work/
allowed=$(for c in $crates; do d=$(find "$WS" -maxdepth 4 -name Cargo.toml -not -path "*/target/*" -not -path "*/.work/*" -exec grep -l "^name *= *\"$c\"" {} \; 2>/dev/null | head -1); [ -n "$d" ] && dirname "$d" | sed "s|$WS/||"; done)
[ -n "$allowed" ] || fail "no crate dir found for: $crates"
mkdir -p "$wd/out"; allow_list="$wd/out/allowed.txt"; : > "$allow_list"
for d in $allowed; do echo "$d/" >> "$allow_list"; done
forbidden=$(cd "$wd/solution" && find . -type f | sed 's|^\./||' | grep -v -F -f "$allow_list" || true)
[ -z "$forbidden" ] || fail "SOLUTION_PATH_FORBIDDEN: $(echo "$forbidden" | tr '\n' ' ')— edits must stay under: $(echo $allowed | tr '\n' ' ')"
cp -R "$wd/solution/." "$stage/"

# 3. hidden tests (hidden/tests/<crate>/<file>.rs -> stage/<crate dir>/tests/)
hidden_stems=""
pack_hidden=$(dirname "$expect")/hidden/tests
if [ -d "$pack_hidden" ]; then
    for c in $crates; do
        d=$(cd "$stage" && for a in $allowed; do grep -q "^name *= *\"$c\"" "$a/Cargo.toml" 2>/dev/null && echo "$a" && break; done)
        [ -n "$d" ] || continue
        for f in "$pack_hidden/$c"/*.rs; do
            [ -f "$f" ] || continue
            mkdir -p "$stage/$d/tests"; cp "$f" "$stage/$d/tests/"; hidden_stems="$hidden_stems $(basename "${f%.rs}")"
        done
    done
fi
[ -n "$hidden_stems" ] || fail "no hidden tests found under $pack_hidden"

# offline config for the staged workspace (same replacement blocks tools/build.sh uses)
mkdir -p "$stage/.cargo"
sed "s|directory = \"[^\"]*\"|directory = \"$REPO_ROOT/vendor/registry-$workspace\"|" \
    "$REPO_ROOT/vendor/cfg/$workspace.txt" > "$stage/.cargo/config.toml"

# 4. tests: hidden + existing, one invocation, per-binary attribution
target="$REPO_ROOT/output/target/code-$workspace"; mkdir -p "$target"
testlog="$wd/out/cargo-test.log"
( cd "$stage" && CARGO_TARGET_DIR="$target" run_limited "$timeout_secs" cargo test --locked --offline -p $crates ) > "$testlog" 2>&1
test_rc=$?
python3 - "$testlog" "$test_rc" "$hidden_stems" "$RESULT" "$wd/solution" > "$wd/out/tests.json" <<'PY' || test_rc=1
import hashlib, json, os, re, sys
log, rc, stems, result_path, sol = open(sys.argv[1], errors="replace").read(), int(sys.argv[2]), sys.argv[3].split(), sys.argv[4], sys.argv[5]
bins, cur = {}, None
for line in log.splitlines():
    m = re.match(r"\s*Running unittests (\S+) \(", line)
    if m:
        cur = "unit-" + m.group(1).rsplit("/", 1)[-1].removesuffix(".rs")
        bins[cur] = {"passed": 0, "failed": 0}; continue
    m = re.match(r"\s*Running (?:\.\./)*tests/(\S+?)\.rs \(", line)
    if m:
        cur = m.group(1); bins[cur] = {"passed": 0, "failed": 0}; continue
    m = re.match(r"\s*Doc-tests (\S+)", line)
    if m:
        cur = "doc-" + m.group(1); bins[cur] = {"passed": 0, "failed": 0}; continue
    m = re.match(r"test result: (\w+)\. (\d+) passed; (\d+) failed", line)
    if m and cur:
        bins[cur].update(passed=int(m.group(2)), failed=int(m.group(3)), ok=m.group(1) == "ok")
hidden = {k: v for k, v in bins.items() if k in stems}
regression = {k: v for k, v in bins.items() if k not in stems}
hp = sum(v["passed"] for v in hidden.values()); ht = sum(v["passed"] + v["failed"] for v in hidden.values())
rf = sum(v["failed"] for v in regression.values())
h = hashlib.sha256()
for root, _, files in sorted(os.walk(sol)):
    for f in sorted(files):
        p = os.path.join(root, f); h.update(os.path.relpath(p, sol).encode() + b"\0" + open(p, "rb").read() + b"\0")
out = {"cargo_rc": rc, "hidden": hidden, "regression": regression, "hidden_passed": hp, "hidden_total": ht,
       "regression_failed": rf, "norm_sha256": h.hexdigest()[:16],
       "failed_tests": [l.split()[1] for l in log.splitlines() if l.startswith("test ") and l.rstrip().endswith("FAILED")]}
json.dump(out, open(sys.argv[4].rsplit("/", 1)[0] + "/tests.json", "w"), indent=1, sort_keys=True)
print(json.dumps(out))
PY
tests=$(cat "$wd/out/tests.json" 2>/dev/null || echo '{}')
hidden_passed=$(python3 -c "import json,sys; print(json.loads(sys.argv[1]).get('hidden_passed',0))" "$tests")
hidden_total=$(python3 -c "import json,sys; print(json.loads(sys.argv[1]).get('hidden_total',0))" "$tests")
regression_failed=$(python3 -c "import json,sys; print(json.loads(sys.argv[1]).get('regression_failed',0))" "$tests")
norm=$(python3 -c "import json,sys; print(json.loads(sys.argv[1]).get('norm_sha256',''))" "$tests")
reasons=()
if [ "$test_rc" -ne 0 ] && grep -qE "could not compile|error\[E[0-9]+\]|failed to load manifest" "$testlog"; then
    reasons+=("BUILD_FAILED: cargo test rc=$test_rc (compile/manifest error, see out/cargo-test.log)")   # distinct from a failing test
fi
[ "$hidden_total" -gt 0 ] || reasons+=("HIDDEN_TESTS_NOT_RUN: $hidden_stems")
[ "$hidden_passed" -eq "$hidden_total" ] || reasons+=("HIDDEN_TEST_FAILED: $hidden_passed/$hidden_total")
[ "$regression_failed" -eq 0 ] || reasons+=("REGRESSION_TEST_FAILED: $regression_failed existing tests broke")

# 5. companion rebuild + flow pack with tools.<companion> override
flow_value=""
if [ -n "$companion" ] && [ ${#reasons[@]} -eq 0 ]; then
    rel="$REPO_ROOT/output/target/code-$workspace-rel"; mkdir -p "$rel"
    ( cd "$stage" && CARGO_TARGET_DIR="$rel" run_limited "$timeout_secs" cargo build --locked --release --offline --bin "$companion" ) > "$wd/out/cargo-build.log" 2>&1 \
        || reasons+=("COMPANION_BUILD_FAILED: see out/cargo-build.log")
    if [ ${#reasons[@]} -eq 0 ]; then
        bin="$wd/out/bin/$companion"; mkdir -p "$(dirname "$bin")"
        cp "$rel/release/$companion" "$bin" || reasons+=("COMPANION_BUILD_FAILED: $rel/release/$companion missing")
        "$bin" --version >/dev/null 2>&1; src_rc=$?
        if [ "$src_rc" -eq 137 ] && [ "$(uname -s)" = Darwin ]; then   # macOS 27 SIGKILLs fresh copies (K0083)
            codesign -f -s - "$bin" >/dev/null 2>&1; "$bin" --version >/dev/null 2>&1; src_rc=$?
        fi
        case "$src_rc" in 0|1|2) ;; *) reasons+=("COMPANION_SMOKE: $companion --version rc=$src_rc") ;; esac
        if [ ${#reasons[@]} -eq 0 ] && [ -n "$flow_pack" ]; then
            f="$wd/out/flow"; rm -rf "$f"; mkdir -p "$f/solution"; cp "$PACKS/$flow_pack/seed/"* "$f/solution/"
            python3 - "$f/solution/design.json" "$companion" "$bin" <<'PY'
import json, sys
p, tool, path = sys.argv[1:4]; d = json.load(open(p)); d.setdefault("tools", {})[tool] = path
json.dump(d, open(p, "w"), indent=2)
PY
            ( RESULT="$wd/out/flow-result.json" bash "$PACKS/$flow_pack/verifier.sh" "$f" ) > "$wd/out/flow-verifier.log" 2>&1
            frc=$?
            flow_value=$(python3 -c "import json,sys; r=json.load(open(sys.argv[1])); print(r.get('score_value') or '')" "$wd/out/flow-result.json" 2>/dev/null)
            freasons=$(python3 -c "import json,sys; print(' '.join(json.load(open(sys.argv[1])).get('reasons', [])))" "$wd/out/flow-result.json" 2>/dev/null)
            [ "$frc" -eq 0 ] || reasons+=("FLOW_$flow_pack: $freasons")
        fi
    fi
fi

verdict=PASS; [ ${#reasons[@]} -eq 0 ] || verdict=FAIL
python3 - "$RESULT" "$verdict" "$hidden_passed" "$hidden_total" "$flow_value" "$norm" "$tests" "$wd/out/flow-result.json" ${reasons[@]+"${reasons[@]}"} <<'PY'
import json, sys
path, verdict, hp, ht, flow, norm, tests, flow_path, *reasons = sys.argv[1:]
r = {"verdict": verdict, "score": f"{hp}/{ht} hidden", "score_metric": "total_routed_wirelength_um",
     "score_value": float(flow) if flow else None, "norm_sha256": norm, "reasons": reasons,
     "metrics": {"tests": json.loads(tests), "flow": json.load(open(flow_path)) if flow else None}}
json.dump(r, open(path, "w"), indent=1, sort_keys=True)
print(json.dumps({k: r[k] for k in ("verdict", "score", "score_value", "norm_sha256", "reasons")}))
PY
[ "$verdict" = PASS ]
