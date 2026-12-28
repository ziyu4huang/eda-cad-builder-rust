#!/bin/bash
# tools/audit-offline.sh — audit the offline contract WITHOUT touching the network:
#  A1 vendor tree completeness (sources + registry + config present)
#  A2 cargo can resolve everything offline (cargo fetch --offline in each workspace)
#  A3 no .git metadata anywhere in vendor (no hidden network dependency)
#  A4 git-tracked sources match MANIFEST.txt pins (count check)
#  A5 every workspace is either vendored (registry dir) or declared source-only (vendor/UNBUILT.txt)
#  A6 every .gitmodules submodule is a gitlink in the index, initialized, checked out at
#     exactly the pinned commit, and declared with a RELATIVE url (docs/offline.md §1b)
set -uo pipefail
REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
export RUSTUP_TOOLCHAIN=1.100.0 CARGO_NET_OFFLINE=true
rc=0
say() { echo "[$1] $2${3:+ — $3}"; }

# A1
[ -d "$REPO_ROOT/vendor/src/rusteda/apps" ] && say A1 PASS "vendor sources present" || { say A1 FAIL "vendor sources missing"; rc=1; }
[ -d "$REPO_ROOT/vendor/registry-apps" ] && say A1 PASS "vendor registries present ($(ls -d "$REPO_ROOT"/vendor/registry-* | wc -l | tr -d ' ') workspaces)" || { say A1 FAIL "registries missing"; rc=1; }
ls "$REPO_ROOT"/vendor/cfg/*.txt >/dev/null 2>&1 && say A1 PASS "per-workspace cargo config sources present" || { say A1 FAIL "cfg missing"; rc=1; }
[ -d "$REPO_ROOT/vendor/external/pdk-ihp/pdk" ] && [ -d "$REPO_ROOT/vendor/external/pdk-sky130/rusteda-e7a6777d/pdk" ] && say A1 PASS "pdk fixtures present (ihp, sky130)" || { say A1 FAIL "pdk fixture missing (ihp/sky130 submodule not checked out?)"; rc=1; }

# A2 — cargo fetch --offline in every VENDORED workspace (the real completeness proof).
# Scope = the registry dirs that exist (vendor/registry-<name>); the other workspaces are
# source-only and must be listed in vendor/UNBUILT.txt (A5).
# Isolation: CARGO_HOME is an empty temp dir. Without it a developer machine's
# ~/.cargo/registry cache silently satisfies missing crates — macOS reported A2 PASS for
# six workspaces that have no vendored registry at all, exposed by the clean Linux
# container on 2026-12-27.
ISOLATED=$(mktemp -d)
trap 'rm -rf "$ISOLATED"' EXIT
export CARGO_HOME="$ISOLATED"
for reg in "$REPO_ROOT"/vendor/registry-*; do
    name=${reg##*/registry-}
    if [ "$name" = apps ]; then ws="$REPO_ROOT/vendor/src/rusteda/apps"; else ws="$REPO_ROOT/vendor/src/rusteda/modules/$name"; fi
    [ -f "$ws/.cargo/config.toml" ] || { say A2 FAIL "fetch --offline: $name — no .cargo/config.toml (run tools/build.sh first)"; rc=1; continue; }
    if (cd "$ws" && cargo fetch --offline -q >/dev/null 2>&1); then
        say A2 PASS "fetch --offline (isolated CARGO_HOME): $name"
    else
        say A2 FAIL "fetch --offline (isolated CARGO_HOME): $name"
        rc=1
    fi
done

# A5 — every workspace is either vendored (registry dir, audited by A2) or declared
# source-only in vendor/UNBUILT.txt. Nothing may be silently skipped.
undeclared=""
for d in "$REPO_ROOT/vendor/src/rusteda/apps" "$REPO_ROOT"/vendor/src/rusteda/modules/*/; do
    name=${d%/}; name=${name##*/}
    if [ ! -d "$REPO_ROOT/vendor/registry-$name" ] && ! grep -qx "$name" "$REPO_ROOT/vendor/UNBUILT.txt"; then
        undeclared="$undeclared $name"
    fi
done
[ -z "$undeclared" ] && say A5 PASS "every workspace vendored or declared source-only ($(grep -vc '^#' "$REPO_ROOT/vendor/UNBUILT.txt") source-only)" || { say A5 FAIL "neither vendored nor declared:$undeclared"; rc=1; }
for name in $(grep -v '^#' "$REPO_ROOT/vendor/UNBUILT.txt"); do
    [ -d "$REPO_ROOT/vendor/src/rusteda/modules/$name" ] || { say A5 FAIL "UNBUILT.txt lists unknown workspace $name"; rc=1; }
done

# A3 — no .git inside the vendored upstream trees. Exception: the PDK fixtures under
# vendor/external/* are git submodules (sibling repos eda-cad-builder-*); their `.git` is a
# gitfile pointing into the top-level .git, never an object store of their own.
if find "$REPO_ROOT/vendor" -name .git -not -path "$REPO_ROOT/vendor/external/*" -print -quit | grep -q .; then
    say A3 FAIL ".git metadata left in vendor"; rc=1
elif find "$REPO_ROOT/vendor/external" -mindepth 2 -maxdepth 2 -name .git -type d -print -quit | grep -q .; then
    say A3 FAIL "PDK submodule carries a .git directory (object store) instead of a gitfile"; rc=1
else
    say A3 PASS "no .git metadata in vendor (submodule gitfiles excepted)"
fi

# A4
pins=$(grep -c '^submodule ' "$REPO_ROOT/vendor/MANIFEST.txt" || true)
mods=$(find "$REPO_ROOT/vendor/src/rusteda/modules" -maxdepth 1 -mindepth 1 -type d | wc -l | tr -d ' ')
[ "$pins" -eq "$mods" ] && say A4 PASS "MANIFEST pins=$pins == modules=$mods" || { say A4 FAIL "pins=$pins modules=$mods"; rc=1; }

# A6 — shared PDK submodules (docs/offline.md §1b). `git submodule status` prefixes each
# entry with ' ' (at the pin), '-' (not initialized) or '+' (checkout differs from the
# gitlink). The url must be relative so the eda-cad-builder-* family resolves from one
# clone — on GitHub or from a local mirror (rule 2).
a6_bad=""
if [ ! -e "$REPO_ROOT/.git" ]; then
    # Offline copy shape (docker volume, tar/bundle carry): no git metadata, so there is no
    # gitlink to check. The fixtures' CONTENT is still proven by verify.sh G6/G7 hashes; the
    # pins are audited on the git checkout. Not a failure (same policy as the sibling audit).
    say A6 SKIP "no .git in this tree (offline copy); submodule pins audited on the git checkout"
else
while read -r key sm_path; do
    name=${key#submodule.}; name=${name%.path}
    url=$(git -C "$REPO_ROOT" config -f "$REPO_ROOT/.gitmodules" --get "submodule.$name.url")
    mode=$(git -C "$REPO_ROOT" ls-files -s -- "$sm_path" | awk '{print $1}')
    [ "$mode" = "160000" ] || a6_bad="$a6_bad $sm_path(not a gitlink: mode=${mode:-untracked})"
    st=$(git -C "$REPO_ROOT" submodule status -- "$sm_path" 2>/dev/null)
    st=${st:-"? (unregistered)"}
    case "$st" in
        ' '*) ;;
        *)  a6_bad="$a6_bad $sm_path(${st%% *})" ;;
    esac
    case "$url" in
        ../*) ;;
        *)  a6_bad="$a6_bad $sm_path(url must be relative: $url)" ;;
    esac
    # Sparse-checkout (hand-off §4): when enabled, the set must be exactly the consumed subdir —
    # a silently different/empty sparse set would pass the gitlink checks and starve G6/G7.
    if git -C "$REPO_ROOT/$sm_path" config --get core.sparseCheckout >/dev/null 2>&1; then
        case "$sm_path" in
            vendor/external/pdk-sky130) want_sparse="rusteda-e7a6777d" ;;
            *)                        want_sparse="" ;;   # not expected on any other submodule
        esac
        got_sparse=$(git -C "$REPO_ROOT/$sm_path" sparse-checkout list 2>/dev/null | tr '\n' ' ' | sed 's/ $//')
        [ "$got_sparse" = "$want_sparse" ] || a6_bad="$a6_bad $sm_path(sparse set '$got_sparse' want '$want_sparse')"
    fi
done < <(git -C "$REPO_ROOT" config -f "$REPO_ROOT/.gitmodules" --get-regexp '^submodule\..*\.path$')
if [ -z "$a6_bad" ]; then
    say A6 PASS "submodules at pin + relative urls:$(git -C "$REPO_ROOT" submodule status | awk '{printf " %s@%s", $2, substr($1,1,8)}')"
else
    say A6 FAIL "$a6_bad"; rc=1
fi
fi

# A7 — licenses (hand-off-rust-iteration2 §1–§2): Apache-2.0 LICENSE for own code at the root,
# one human-confirmed row per vendored source (vendor/MANIFEST.txt) and per vendored crate
# (vendor/registry-*) in vendor/LICENSES.tsv. tools/license-lint.sh --selftest = this gate's
# negative controls (1 pos + 7 neg); output written to a file before judging (鐵 5).
lc_out="$(mktemp "${TMPDIR:-/tmp}/license-lint.XXXXXX")"
"$REPO_ROOT/tools/license-lint.sh" --selftest > "$lc_out" 2>&1; rc1=$?
"$REPO_ROOT/tools/license-lint.sh" >> "$lc_out" 2>&1; rc2=$?
if [ "$rc1" -ne 0 ] || [ "$rc2" -ne 0 ]; then
    cat "$lc_out"
    say A7 FAIL "license contract (selftest rc=$rc1 / lint rc=$rc2)"
    rc=1
else
    grep -E '^license-lint selftest:|^\[L\] PASS' "$lc_out" | sed 's/^/      /'
    say A7 PASS "license contract (LICENSE Apache-2.0; LICENSES.tsv sources+crates ↔ MANIFEST/registry)"
fi
rm -f "$lc_out"

echo "audit-offline: rc=$rc"
exit "$rc"
