#!/bin/bash
# tools/docker/make-linux-image.sh — PHASE 1 of the Linux offline proof (network ALLOWED).
#
# Builds a staged image: ubuntu 22.04 + build prerequisites + the GUI system libraries
# gpui needs on Linux + Rust 1.100.0 installed through a rustup DIST MIRROR.
#
# Contract (docs/offline.md):
#   * Phase 1 is the ONLY place network is used. It models what the offline
#     environment may do: fetch the toolchain from its local mirror.
#   * The toolchain lives in the image (a cache), NEVER in the repo.
#   * Phase 2 (tools/docker/linux-offline.sh) runs with --network none.
#
#   tools/docker/make-linux-image.sh            # build if STAGED missing
#   tools/docker/make-linux-image.sh --force    # from base, always
#
# IMAGE / STAGED must be changed as a pair (an existing STAGED skips phase 1).
set -euo pipefail

IMAGE=${IMAGE:-rusteda-linux-u22:base}
STAGED=${STAGED:-rusteda-linux-u22:staged}
RUST_VERSION=${RUST_VERSION:-1.100.0}
# Mirror the offline environment exposes. rsproxy.cn mirrors both the rustup dist and
# crates.io; only the rustup dist side is used here (crates come from vendor/registry-*).
export RUSTUP_DIST_SERVER=${RUSTUP_DIST_SERVER:-https://rsproxy.cn}
export RUSTUP_UPDATE_ROOT=${RUSTUP_UPDATE_ROOT:-https://rsproxy.cn/rustup}
APT_MIRROR=${APT_MIRROR:-}          # e.g. http://mirrors.tuna.tsinghua.edu.cn/ubuntu-ports ; empty = archive

FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1

command -v docker >/dev/null || { echo "FATAL: docker not found" >&2; exit 2; }
docker info >/dev/null 2>&1 || { echo "FATAL: docker daemon not running" >&2; exit 2; }

if [ "$FORCE" = 0 ] && docker image inspect "$STAGED" >/dev/null 2>&1; then
    echo "STAGED image already present: $STAGED (use --force to rebuild)"
    docker image inspect "$STAGED" --format '{{.Id}} {{.Created}}'
    exit 0
fi
[ "$FORCE" = 1 ] && { docker image rm -f "$STAGED" >/dev/null 2>&1 || true; docker image rm -f "$IMAGE" >/dev/null 2>&1 || true; }

if docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "== base image present: $IMAGE"
else
    echo "== [base] ubuntu:22.04 -> apt prerequisites -> $IMAGE"
    docker run --name "rusteda-img-base-$$" -e APT_MIRROR="$APT_MIRROR" ubuntu:22.04 bash -euo pipefail -c '
        export DEBIAN_FRONTEND=noninteractive
        if [ -n "$APT_MIRROR" ]; then
            sed -i "s|http://ports.ubuntu.com/ubuntu-ports|$APT_MIRROR|g; s|http://archive.ubuntu.com/ubuntu|$APT_MIRROR|g" /etc/apt/sources.list
        fi
        apt-get update
        # Build chain + tooling used by tools/*.sh (python3 for verify gates, rsync for the
        # tree sync) + the GUI stack gpui links on Linux (wayland / X11 / xkb / fonts / audio).
        apt-get install -y --no-install-recommends \
            build-essential ca-certificates curl git cmake pkg-config python3 python3-pip python3.11 rsync file \
            libssl-dev libudev-dev libasound2-dev \
            libwayland-dev libxkbcommon-dev libxkbcommon-x11-dev \
            libx11-dev libx11-xcb-dev libxcb1-dev libxcb-render0-dev libxcb-shape0-dev libxcb-xfixes0-dev \
            libfontconfig1-dev libfreetype6-dev libxkbfile-dev
        # The upstream audit_release.py needs tomllib (Python >= 3.11); jammy ships 3.10 as
        # python3, so python3.11 is installed and made the default `python3` via PATH.
        ln -sfn /usr/bin/python3.11 /usr/local/bin/python3
        apt-get clean && rm -rf /var/lib/apt/lists/*
    '
    docker commit "rusteda-img-base-$$" "$IMAGE" >/dev/null
    docker rm "rusteda-img-base-$$" >/dev/null
fi

echo "== [staged] rustup $RUST_VERSION from $RUSTUP_DIST_SERVER -> $STAGED"
docker run --name "rusteda-img-staged-$$" -e RUSTUP_DIST_SERVER -e RUSTUP_UPDATE_ROOT "$IMAGE" bash -euo pipefail -c '
    curl -sSf "$RUSTUP_DIST_SERVER/rustup-init.sh" -o /tmp/rustup-init.sh
    sh /tmp/rustup-init.sh -y --profile minimal --default-toolchain "$0" --no-modify-path
    rm -f /tmp/rustup-init.sh
    # Assertions: exact toolchain, present for every user of the image (root HOME).
    export PATH="/root/.cargo/bin:$PATH"
    test "$(rustc --version | cut -d" " -f2)" = "$0" || { echo "toolchain mismatch: $(rustc --version)" >&2; exit 3; }
    rustc --version; cargo --version
' "$RUST_VERSION"
docker commit "rusteda-img-staged-$$" "$STAGED" >/dev/null
docker rm "rusteda-img-staged-$$" >/dev/null

echo "== image contract check: $STAGED"
docker run --rm --network none "$STAGED" bash -euo pipefail -c '
    export PATH="/root/.cargo/bin:$PATH"
    cargo --version && gcc --version | head -1 && python3 --version && cmake --version | head -1
    python3 -c "import tomllib" || { echo "image contract: tomllib missing" >&2; exit 3; }
    pkg-config --exists wayland-client xkbcommon fontconfig freetype2 || { echo "GUI libs missing" >&2; exit 3; }
    test ! -e /var/lib/apt/lists/*part*  # apt lists cleaned
'
docker images --format "{{.Repository}}:{{.Tag}}  {{.Size}}" | grep "^$(printf %s "$STAGED" | cut -d: -f1)" || true
echo "make-linux-image.sh done"
