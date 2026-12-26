#!/bin/bash
# tools/build.sh — OFFLINE build of RustEDA CLI + 7 companion binaries.
# Contract: never touches the network. All sources live in vendor/src/rusteda,
# all crates.io / git deps resolve through vendor/registry via vendor/.cargo/config.toml.
#
#   tools/build.sh                 # full build
#   ONLY=ruststa tools/build.sh    # single companion
#   ONLY=rusteda tools/build.sh    # suite CLI
#
# Products: output/stage/bin/{rusteda,rustsys,rustroad,rustrcx,ruststa,rustlayout,rustdrc,rustlvs}
set -euo pipefail
REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC="$REPO_ROOT/vendor/src/rusteda"
STAGE="$REPO_ROOT/output/stage"
TARGET="$REPO_ROOT/output/target"
export RUSTUP_TOOLCHAIN=1.100.0
export CARGO_TERM_COLOR=never
# Offline enforcement: source replacements must be in effect.
export CARGO_NET_OFFLINE=true

[ -d "$SRC/apps" ] || { echo "FATAL: vendor/src/rusteda missing — run tools/vendor.sh on a networked machine first" >&2; exit 2; }
command -v cargo >/dev/null || { echo "FATAL: cargo not found (rustup install 1.100.0)" >&2; exit 2; }

COMPANIONS="RustSys RustROAD RustRCX RustSTA RustLayout RustDRC RustLVS"
mkdir -p "$STAGE/bin"

# Per-workspace offline config: take cargo's verbatim printed blocks (vendor/cfg/<n>.txt)
# and point every `directory` at this workspace's own registry dir (absolute path,
# generated at build time; cargo vendor prunes shared dirs so dirs are per-workspace).
gen_cfg() { # $1 = workspace dir, $2 = name
    [ -f "$REPO_ROOT/vendor/cfg/$2.txt" ] || { echo "FATAL: vendor/cfg/$2.txt missing (run vendor.sh)" >&2; exit 2; }
    mkdir -p "$1/.cargo"
    sed "s|directory = \"[^\"]*\"|directory = \"$REPO_ROOT/vendor/registry-$2\"|" \
        "$REPO_ROOT/vendor/cfg/$2.txt" > "$1/.cargo/config.toml"
}
gen_cfg "$SRC/apps" apps

build_one() { # $1 = cargo workdir, $2 = bin name, $3 = target subdir
    echo "== cargo build --locked --release --offline --bin $2 =="
    (cd "$1" && CARGO_TARGET_DIR="$TARGET/$3" \
        cargo build --locked --release --offline --no-default-features --bin "$2")
    cp "$TARGET/$3/release/$2" "$STAGE/bin/$2"
    echo "   -> $STAGE/bin/$2"
}

ONLY=${ONLY:-}
if [ -z "$ONLY" ] || [ "$ONLY" = rusteda ]; then
    build_one "$SRC/apps" rusteda RustEDA
fi
for m in $COMPANIONS; do
    bin=$(printf '%s' "$m" | tr '[:upper:]' '[:lower:]')
    if [ -z "$ONLY" ] || [ "$ONLY" = "$bin" ]; then
        gen_cfg "$SRC/modules/$m" "$m"
        build_one "$SRC/modules/$m" "$bin" "$m"
    fi
done
echo "build.sh done:"
ls -la "$STAGE/bin"
