#!/bin/bash
# tools/docker/linux-offline.sh — PHASE 2 of the Linux offline proof: NO NETWORK.
#
#   1. sync the repo tree into a named volume: a CLEAN Linux tree — no darwin
#      target/, no .work/, no output/. One volume = one ABI (u22 / rust 1.100.0).
#   2. docker run --network none:
#        tools/build.sh   (FEATURES=minimal, the default 8 binaries)
#        tools/verify.sh  (14 gates)
#        tools/audit-offline.sh
#   3. Optional --default-features: same chain keeping default features (gpui GUI).
#      Separate stage dir so the minimal products are kept as the gate baseline.
#
#   tools/docker/linux-offline.sh                     # minimal chain
#   tools/docker/linux-offline.sh --default-features  # minimal chain + gpui build
#   RESYNC=1 tools/docker/linux-offline.sh            # force tree re-sync
#   KEEP=1  ...                                       # keep volume after GREEN
#
# Exit codes: 0 GREEN; 1 a step failed; 3 contract/precheck violation.
# The driver writes _builds/linux-offline.log and ends it with an EXIT= line.
set -euo pipefail
REPO_ROOT=$(cd "$(dirname "$0")/../.." && pwd)
STAGED=${STAGED:-rusteda-linux-u22:staged}
VOLUME=${VOLUME:-rusteda-linux-u22}
LOG=${LOG:-$REPO_ROOT/_builds/linux-offline.log}
WITH_DEFAULT=0
[ "${1:-}" = "--default-features" ] && WITH_DEFAULT=1
RESYNC=${RESYNC:-0}
KEEP=${KEEP:-0}

docker info >/dev/null 2>&1 || { echo "FATAL: docker daemon not running" >&2; exit 3; }
docker image inspect "$STAGED" >/dev/null 2>&1 || { echo "FATAL: staged image $STAGED missing — run tools/docker/make-linux-image.sh" >&2; exit 3; }

# Volume hygiene: no other container may hold the volume while we write to it.
if docker ps --format '{{.Mounts}}' | grep -qw "$VOLUME"; then
    echo "FATAL: volume $VOLUME is mounted by a running container:" >&2
    docker ps --format '{{.ID}} {{.Names}} {{.Mounts}}' | grep -w "$VOLUME" >&2
    exit 3
fi

mkdir -p "$REPO_ROOT/_builds"
: > "$LOG"
log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG"; }

rc=1
# The EXIT trap calls a function: no inline command string for bash to re-parse.
finish() {
    echo "EXIT=$rc" | tee -a "$LOG"
    if [ "$rc" = 0 ] && [ "$KEEP" != 1 ]; then
        log "GREEN: removing volume $VOLUME (KEEP=1 to keep)"
        docker volume rm "$VOLUME" >/dev/null 2>&1 || true
    fi
}
trap finish EXIT

# Inner scripts are kept in variables and syntax-checked here: an apostrophe inside an
# inline single-quoted script once turned the container command into a syntax error
# that looked like a silent sync failure (2026-12-27).
read -r -d '' SYNC_SH <<'EOS' || true
set -euo pipefail
# `.git` at any depth: the top-level dir and the gitfile of the pdk submodule
# (its object store lives in the excluded top-level .git, so it is dangling anyway).
# Build products live under output/ and .work/ only. Do NOT exclude a pattern named
# `target`: the vendored `cc` crate has SOURCE files in cc/src/target/ (llvm.rs) and
# excluding them breaks the cargo checksum (found by the first Linux run, 2026-12-27).
# --delete-excluded: stale excluded files (e.g. an earlier copy of a .git gitfile) must
# not survive a re-sync, otherwise the contract assertion below fails forever.
rsync -a --delete --delete-excluded \
    --exclude .git --exclude /output --exclude /_builds \
    --exclude ".work" --exclude "__pycache__" \
    /src/ /work/
# Contract checks, each one named so a RED log says which broke.
chk() { if "$@" >/dev/null 2>&1; then echo "contract ok: $*"; else echo "CONTRACT VIOLATION: $*" >&2; exit 3; fi; }
chk test ! -e /work/output            # no build products from another ABI
chk test ! -e /work/.git              # no git metadata at the root
chk test -z "$(find /work/vendor -name .git 2>/dev/null | head -1 || true)"   # nor inside vendor
chk test -d /work/vendor/src/rusteda
chk test -d /work/vendor/registry-apps
chk test -s /work/vendor/registry-apps/cc/src/target/llvm.rs      # vendored sources complete
chk test -s /work/vendor/external/pdk-ihp/pdk/libs.ref/sg13g2_stdcell/lef/sg13g2_stdcell.lef  # PDK fixture present
elf=$(find /work -type f -print0 | xargs -0 file 2>/dev/null | grep -E ": (ELF|Mach-O)" | head -1 || true)
chk test -z "$elf"                   # no ELF/Mach-O binary anywhere in the tree
chk test -s /work/vendor/external/pdk-sky130/rusteda-e7a6777d/pdk/libs.ref/sky130_fd_sc_hd/lef/sky130_fd_sc_hd.lef  # SKY130A fixture present
EOS
read -r -d '' CHAIN_SH <<'EOS' || true
export PATH="/root/.cargo/bin:$PATH"
# -e is essential: without it a FAIL in verify.sh still ends as GREEN
# (first Linux run, 2026-12-27: false GREEN with 9 FAIL gates).
set -euo pipefail
# Opening precheck: the offline contract is mechanical — no route, toolchain
# already in the image, sources only from vendor/.
if getent hosts github.com >/dev/null 2>&1 && curl -sS --max-time 3 https://static.rust-lang.org >/dev/null 2>&1; then
    echo "CONTRACT VIOLATION: network reachable inside phase-2 container" >&2; exit 3
fi
echo "network: unreachable (ok)"; rustc --version; cargo --version
bash tools/build.sh
bash tools/verify.sh
bash tools/audit-offline.sh
# Round-2 plan B: the agentbench judge inside the offline container (python3.11 is in the
# image; git is absent so ledger commit ids read "nocommit"). The norm digests printed here
# are compared with the macOS values in docs/self-loop-plan-r2.md §5.
bash tools/agentbench/agentbench.sh selfcheck
echo "== norm digests (Linux, $(uname -m)) =="
awk -F'\t' '$7 ~ /norm=/ { split($7, a, "norm="); split(a[2], b, " "); print $2, b[1] }' tools/agentbench/ledger.tsv | sort -u
EOS
bash -n <<<"$SYNC_SH" && bash -n <<<"$CHAIN_SH" || { echo "FATAL: inner script syntax error" >&2; exit 3; }

log "== [sync] repo tree -> volume $VOLUME (clean Linux tree; excludes .git/output/.work/_builds)"
if [ "$RESYNC" = 1 ] || ! docker volume inspect "$VOLUME" >/dev/null 2>&1; then
    docker volume rm "$VOLUME" >/dev/null 2>&1 || true
    docker volume create "$VOLUME" >/dev/null
fi
docker run --rm --network none -v "$REPO_ROOT:/src:ro" -v "$VOLUME:/work" "$STAGED" bash -c "$SYNC_SH" >>"$LOG" 2>&1
grep -q "contract ok: test -z" "$LOG" || { log "FATAL: sync contract block did not complete — see $LOG"; rc=1; exit 1; }
log "[sync] tree ready: $(docker run --rm --network none -v "$VOLUME:/work" "$STAGED" bash -c 'du -sh /work 2>/dev/null | cut -f1; find /work -type f | wc -l' | tr '\n' ' ')"

run_chain() { # $1 = label, $2 = FEATURES
    log "== [$1] docker run --network none: build.sh FEATURES=$2 -> verify.sh -> audit-offline.sh"
    # Explicit rc check: run_chain is called from an `if`, and inside a condition bash
    # suspends errexit for the whole function body (first Linux runs, 2026-12-27: a RED
    # chain was still reported GREEN for this reason).
    docker run --rm --network none -v "$VOLUME:/work" -w /work \
        -e FEATURES="$2" "$STAGED" bash -c "$CHAIN_SH" >>"$LOG" 2>&1
    local drc=$?
    if [ "$drc" -ne 0 ]; then
        log "[$1] chain RED (container rc=$drc) — failing gates:"
        grep -E '^\[G[0-9][^]]*\] FAIL' "$LOG" | tail -20 | cut -c1-200 | tee -a "$LOG" >&2 || true
        return 1
    fi
    log "[$1] chain GREEN"
}

log "== [image] $(docker image inspect "$STAGED" --format '{{.Id}} {{.Created}}') on $(docker info --format '{{.OperatingSystem}} {{.Architecture}}')"

if run_chain minimal minimal; then
    if [ "$WITH_DEFAULT" = 1 ]; then
        # Preserve the minimal (gated) products before the gui build restages.
        docker run --rm --network none -v "$VOLUME:/work" "$STAGED" bash -c 'cp -a /work/output/stage /work/output/stage-minimal'
        log "== [default] gpui build (FEATURES=default); products -> output/stage, gated copies in output/stage-minimal"
        if ! run_chain default default; then
            log "RESULT: minimal GREEN, default-features (gpui) RED — see $LOG"
            rc=1; exit 1
        fi
    fi
    log "RESULT: GREEN"
    rc=0
else
    log "RESULT: RED — see $LOG (volume kept for diagnosis)"
    rc=1; exit 1
fi
