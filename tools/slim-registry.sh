#!/bin/bash
# tools/slim-registry.sh — evaluate (and, if ever viable, apply) Windows-crate removal
# from the vendored registries.
#
# VERDICT 2026-12-27: NOT VIABLE. Removing the 126 windows*/winapi*/winreg* crate dirs
# (1390 MB of 2.9 GB) breaks `cargo build --locked --offline` on macOS/Linux with
#   error: no matching package named `windows-sys` found ... required by tempfile v3.27.0
# because cargo's resolver needs EVERY Cargo.lock package to exist in the directory
# source, even target-specific ones it will never compile. Dropping them from the
# lockfiles would change the Cargo.lock hashes the ledger binds and break --locked.
# So the tool is kept as the measurement + the evidence; --apply refuses unless
# FORCE_SLIM=1 (re-test after a cargo/upstream change, e.g. windows deps made optional).
#
#   tools/slim-registry.sh            # dry run: what would go, and how much
#   FORCE_SLIM=1 tools/slim-registry.sh --apply    # experiment only; --restore undoes it
#   tools/slim-registry.sh --restore
set -euo pipefail
REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
STASH=${STASH:-$REPO_ROOT/output/slim-stash}
MODE=${1:---dry-run}
# Name prefixes of Windows-only crate families (crate dir names start with the name).
PREFIXES='windows winapi winreg'
MANIFEST="$REPO_ROOT/vendor/SLIMMED.txt"

matches() { # stdin: crate dir names
    awk -v ps="$PREFIXES" 'BEGIN{n=split(ps,a," ")} {for(i=1;i<=n;i++) if (index($0,a[i])==1) {print; next}}'
}

case "$MODE" in
--dry-run)
    mkdir -p "$REPO_ROOT/output"
    for r in "$REPO_ROOT"/vendor/registry-*; do
        ls "$r" | matches | while IFS= read -r c; do printf '%s\t%s\n' "${r##*/}" "$c"; done
    done > "$REPO_ROOT/output/.slim-list.tsv"
    count=$(wc -l < "$REPO_ROOT/output/.slim-list.tsv" | tr -d ' ')
    size=$(cut -f1,2 "$REPO_ROOT/output/.slim-list.tsv" | while IFS=$'\t' read -r r c; do du -sk "$REPO_ROOT/vendor/$r/$c" | cut -f1; done | awk '{s+=$1}END{printf "%.0f",s/1024}')
    echo "would remove $count crate dirs (${size} MB) matching prefixes: $PREFIXES"
    echo "list: output/.slim-list.tsv"
    ;;
--apply)
    if [ "${FORCE_SLIM:-0}" != 1 ]; then
        echo "REFUSED: crate removal breaks offline resolution (see header). Re-test only with FORCE_SLIM=1." >&2
        exit 3
    fi
    mkdir -p "$STASH"
    n=0
    for r in "$REPO_ROOT"/vendor/registry-*; do
        for c in $(ls "$r" | matches); do
            mkdir -p "$STASH/${r##*/}"
            mv "$r/$c" "$STASH/${r##*/}/$c"
            printf '%s/%s\n' "${r##*/}" "$c" >> "$MANIFEST"; n=$((n+1))
        done
    done
    sort -u -o "$MANIFEST" "$MANIFEST"
    echo "moved $n crate dirs to $STASH; recorded in vendor/SLIMMED.txt"
    echo "PROOF OBLIGATION: rebuild + verify on macOS and Linux before committing."
    ;;
--restore)
    [ -f "$MANIFEST" ] || { echo "nothing to restore ($MANIFEST missing)" >&2; exit 2; }
    n=0
    while IFS= read -r rel; do
        [ -d "$STASH/$rel" ] || { echo "FATAL: stash missing $rel" >&2; exit 1; }
        mkdir -p "$REPO_ROOT/vendor/$(dirname "$rel")"
        mv "$STASH/$rel" "$REPO_ROOT/vendor/$rel"; n=$((n+1))
    done < "$MANIFEST"
    rm -f "$MANIFEST"
    echo "restored $n crate dirs; removed $MANIFEST"
    ;;
*) echo "usage: slim-registry.sh [--dry-run|--apply|--restore]" >&2; exit 2 ;;
esac
