#!/bin/bash
# tools/studio-demo/build.sh — offline build of the studio demo workspace builder.
# RustEDA-Common crates by path from vendor/registry-apps, everything else from the same
# directory source (.cargo/config.toml generated here, absolute directory path).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
export RUSTUP_TOOLCHAIN=1.100.0 CARGO_NET_OFFLINE=true CARGO_TERM_COLOR=never
mkdir -p "$HERE/.cargo"
sed "s|directory = \"[^\"]*\"|directory = \"$ROOT/vendor/registry-apps\"|" "$ROOT/vendor/cfg/apps.txt" > "$HERE/.cargo/config.toml"
(cd "$HERE" && CARGO_TARGET_DIR="$ROOT/output/target/studio-demo" cargo build --locked --release --offline)
WS=$("$ROOT/output/target/studio-demo/release/studio-demo" "$ROOT/output/studio-demo" "${1:-hier}")
echo "demo workspace: $WS"
echo "open the GUI:   $ROOT/output/stage/bin/rusteda studio --workspace $WS"
echo "headless:       $ROOT/output/stage/bin/rusteda studio --workspace $WS --print"
