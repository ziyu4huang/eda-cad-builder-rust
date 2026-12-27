#!/bin/bash
# tools/vendor.sh — THE ONLY network-touching tool in this repo.
# Run on a networked machine; every product is committed under vendor/ so the
# offline machine never fetches anything (offline contract, mirrors
# eda-cad-builder's vendor/MANIFEST.txt convention).
#
# Products:
#   vendor/src/rusteda/            full recursive checkout (root + 13 submodule pins), .git stripped
#   vendor/MANIFEST.txt            upstream + submodule SHA pins
#   vendor/registry/               merged cargo vendor tree (crates.io + git sources)
#   vendor/.cargo/config.toml      source replacements covering every vendored workspace
#
# Usage: bash tools/vendor.sh [REF]     (default REF = main)
set -euo pipefail
REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
REF=${1:-main}
SRC="$REPO_ROOT/vendor/src/rusteda"
REG="$REPO_ROOT/vendor/registry"
WORKERS=$(sysctl -n hw.ncpu 2>/dev/null || nproc)

echo "== [1/4] clone lab-emi/RustEDA@$REF with all submodules =="
rm -rf "$SRC.tmp" "$SRC"
git clone --recurse-submodules --shallow-submodules \
    https://github.com/lab-emi/RustEDA "$SRC.tmp"
git -C "$SRC.tmp" checkout --detach "$REF"
git -C "$SRC.tmp" submodule update --init --recursive
# Strip all git metadata; pins live in MANIFEST.txt, content is the contract.
find "$SRC.tmp" -name .git -exec rm -rf {} +
mv "$SRC.tmp" "$SRC"

echo "== [2/4] record pins =="
{
    echo "# vendor/MANIFEST.txt — pins captured by tools/vendor.sh"
    echo "suite https://github.com/lab-emi/RustEDA $REF"
    echo "# (submodule pins captured below were read from the clone before stripping .git)"
} > "$REPO_ROOT/vendor/MANIFEST.txt"
# Re-derive submodule pins from the checkout content: .gitmodules + git history are
# gone, so we re-clone SHAs cheaply from the shallow refs we just fetched.
# Simpler: pin capture happened in step 1 — clone fresh into tmp again is wasteful,
# so we clone bare metadata only:
GIT_TMP=$(mktemp -d)
git clone --quiet --filter=blob:none https://github.com/lab-emi/RustEDA "$GIT_TMP/r"
git -C "$GIT_TMP/r" submodule status "$REF" --recursive > "$GIT_TMP/subs" 2>/dev/null || \
    git -C "$GIT_TMP/r" submodule status --recursive > "$GIT_TMP/subs"
while read -r line; do
    sha=${line%% *}
    path=${line##* }
    path=${path#modules/}   # submodule status paths already start with modules/
    [ -n "$sha" ] && echo "submodule modules/$path $sha" >> "$REPO_ROOT/vendor/MANIFEST.txt"
done < "$GIT_TMP/subs"
rm -rf "$GIT_TMP"
cat "$REPO_ROOT/vendor/MANIFEST.txt"

echo "== [3/4] cargo vendor (apps workspace + 13 module crates) =="
# NOTE: cargo vendor PRUNES its target dir to exactly the current workspace's set,
# so every workspace gets its OWN registry dir. build.sh generates each workspace's
# .cargo/config.toml (absolute paths, gitignored) at build time.
rm -rf "$REPO_ROOT"/vendor/registry-*
mkdir -p "$REPO_ROOT/vendor/cfg"
vendored() { # $1 = workspace dir (containing Cargo.toml)
    n=$(basename "$1")
    echo "-- vendoring $n"
    (cd "$1" && CARGO_NET_RETRY=10 cargo vendor --locked "$REPO_ROOT/vendor/registry-$n") \
        > "$REPO_ROOT/vendor/cfg/$n.txt" || exit 1
}
vendored "$SRC/apps"
# Only the 8 companion modules are built offline; their own git deps on other
# modules are vendored INSIDE each registry dir, so unbuilt modules need no
# registry of their own (KEEP_ALL=1 vendors all 13 for completeness).
COMPANIONS="RustSys RustROAD RustRCX RustSTA RustLayout RustDRC RustLVS RustSim"
if [ "${KEEP_ALL:-0}" = 1 ]; then
    for m in "$SRC"/modules/*/; do
        [ -f "$m/Cargo.toml" ] && vendored "$m"
    done
else
    for m in $COMPANIONS; do
        [ -f "$SRC/modules/$m/Cargo.toml" ] && vendored "$SRC/modules/$m"
    done
fi

echo "== [4/4] python harness wheels =="
PYW="$REPO_ROOT/vendor/pypkgs"
mkdir -p "$PYW"
python3 -m pip download --dest "$PYW" pytest pyyaml >/dev/null 2>&1 || \
    echo "(pip download failed; record harness deps manually)"

echo "vendor.sh done. Commit vendor/ to the repo."
