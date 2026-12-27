#!/bin/bash
# tools/build.sh — OFFLINE build of RustEDA CLI + 8 companion binaries (rustsim since round 2).
# Contract: never touches the network. All sources live in vendor/src/rusteda,
# all crates.io / git deps resolve through vendor/registry via vendor/.cargo/config.toml.
#
#   tools/build.sh                 # full build
#   ONLY=ruststa tools/build.sh    # single companion
#   ONLY=rusteda tools/build.sh    # suite CLI
#   FEATURES=default tools/build.sh   # keep default features (rusteda CLI "gui" = gpui).
#                                      # Needs the host GUI stack (Linux: wayland/X11 libs;
#                                      # macOS: Xcode Metal Toolchain, NOT mirror-installable).
#
# Products: output/stage/bin/{rusteda,rustsys,rustroad,rustrcx,ruststa,rustlayout,rustdrc,rustlvs,rustsim}
#
# Offline contract: no network, ever. Sources: vendor/src/rusteda; crates: vendor/registry-*.
# The default build uses --no-default-features (without it the suite CLI pulls the gpui
# front end, rusteda-studio/gui). FEATURES=default drops that flag.
set -euo pipefail
REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC="$REPO_ROOT/vendor/src/rusteda"
STAGE="$REPO_ROOT/output/stage"
TARGET="$REPO_ROOT/output/target"
export RUSTUP_TOOLCHAIN=1.100.0
export CARGO_TERM_COLOR=never
# Offline enforcement: source replacements must be in effect.
export CARGO_NET_OFFLINE=true
FEATURES=${FEATURES:-minimal}
case "$FEATURES" in
    default) FEATURE_ARGS=() ;;
    minimal) FEATURE_ARGS=(--no-default-features) ;;
    *) echo "FATAL: FEATURES must be 'minimal' or 'default' (got '$FEATURES')" >&2; exit 2 ;;
esac

[ -d "$SRC/apps" ] || { echo "FATAL: vendor/src/rusteda missing — run tools/vendor.sh on a networked machine first" >&2; exit 2; }
command -v cargo >/dev/null || { echo "FATAL: cargo not found (rustup install 1.100.0)" >&2; exit 2; }

COMPANIONS="RustSys RustROAD RustRCX RustSTA RustLayout RustDRC RustLVS RustSim"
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
    echo "== cargo build --locked --release --offline ${FEATURE_ARGS[*]:-} --bin $2 =="
    (cd "$1" && CARGO_TARGET_DIR="$TARGET/$3" \
        cargo build --locked --release --offline ${FEATURE_ARGS[@]+"${FEATURE_ARGS[@]}"} --bin "$2")
    cp "$TARGET/$3/release/$2" "$STAGE/bin/$2"
    # Post-stage smoke test. macOS 27 (arm64) was seen to SIGKILL freshly copied
    # executables at exec (rc=137, empty output, codesign "valid on disk") while a
    # byte-identical copy of the same file ran fine (2026-12-27). An ad-hoc re-sign
    # clears it; anything else is a FATAL, never a silently dead binary.
    set +e
    "$STAGE/bin/$2" --version >/dev/null 2>&1
    src_rc=$?
    set -e
    if [ "$src_rc" -eq 137 ]; then
        [ "$(uname -s)" = Darwin ] || { echo "FATAL: $2 killed at exec (rc=137) on $(uname -s)" >&2; exit 1; }
        echo "   ! $2 SIGKILLed at exec — ad-hoc re-signing"
        codesign -f -s - "$STAGE/bin/$2" >/dev/null 2>&1
        set +e; "$STAGE/bin/$2" --version >/dev/null 2>&1; src_rc=$?; set -e
        [ "$src_rc" -ne 137 ] || { echo "FATAL: $2 still killed after re-sign" >&2; exit 1; }
    fi
    case "$src_rc" in 0|1|2) ;; *) echo "FATAL: $2 smoke rc=$src_rc" >&2; exit 1 ;; esac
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
