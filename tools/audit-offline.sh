#!/bin/bash
# tools/audit-offline.sh — audit the offline contract WITHOUT touching the network:
#  A1 vendor tree completeness (sources + registry + config present)
#  A2 cargo can resolve everything offline (cargo fetch --offline in each workspace)
#  A3 no .git metadata anywhere in vendor (no hidden network dependency)
#  A4 git-tracked sources match MANIFEST.txt pins (count check)
set -uo pipefail
REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
export RUSTUP_TOOLCHAIN=1.100.0 CARGO_NET_OFFLINE=true
rc=0
say() { echo "[$1] $2"; }

# A1
[ -d "$REPO_ROOT/vendor/src/rusteda/apps" ] && say A1 PASS "vendor sources present" || { say A1 FAIL "vendor sources missing"; rc=1; }
[ -d "$REPO_ROOT/vendor/registry-apps" ] && say A1 PASS "vendor registries present ($(ls -d "$REPO_ROOT"/vendor/registry-* | wc -l | tr -d ' ') workspaces)" || { say A1 FAIL "registries missing"; rc=1; }
ls "$REPO_ROOT"/vendor/cfg/*.txt >/dev/null 2>&1 && say A1 PASS "per-workspace cargo config sources present" || { say A1 FAIL "cfg missing"; rc=1; }
[ -d "$REPO_ROOT/vendor/pdk/ihp" ] && say A1 PASS "ihp pdk fixture present" || { say A1 FAIL "pdk fixture missing"; rc=1; }

# A2 — cargo fetch --offline in every workspace (this is the real completeness proof)
wss=$(find "$REPO_ROOT/vendor/src/rusteda" -maxdepth 3 -name Cargo.toml -not -path '*/crates/*' | xargs -n1 dirname)
for ws in $wss; do
    if (cd "$ws" && cargo fetch --offline -q >/dev/null 2>&1); then
        say A2 PASS "fetch --offline: ${ws##*/vendor/src/rusteda/}"
    else
        say A2 FAIL "fetch --offline: ${ws##*/vendor/src/rusteda/}"
        rc=1
    fi
done

# A3
if find "$REPO_ROOT/vendor" -name .git -print -quit | grep -q .; then
    say A3 FAIL ".git metadata left in vendor"; rc=1
else
    say A3 PASS "no .git metadata in vendor"
fi

# A4
pins=$(grep -c '^submodule ' "$REPO_ROOT/vendor/MANIFEST.txt" || true)
mods=$(find "$REPO_ROOT/vendor/src/rusteda/modules" -maxdepth 1 -mindepth 1 -type d | wc -l | tr -d ' ')
[ "$pins" -eq "$mods" ] && say A4 PASS "MANIFEST pins=$pins == modules=$mods" || { say A4 FAIL "pins=$pins modules=$mods"; rc=1; }

echo "audit-offline: rc=$rc"
exit "$rc"
