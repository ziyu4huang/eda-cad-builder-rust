#!/bin/bash
# tools/submodules.sh — bring the shared PDK submodules (docs/offline.md §1b) to the pinned
# commit with the right shape, in one place, so fresh clones and offline machines agree.
#
#   tools/submodules.sh init     # update --init every .gitmodules entry at the gitlink pin,
#                                # then sparse-checkout pdk-sky130 to rusteda-e7a6777d/ (the
#                                # only subdir this repo reads; 438 MB -> 44 MB worktree)
#   tools/submodules.sh status   # git submodule status + the sparse path list (what A6 checks)
#
# Offline: the sibling repos must already be reachable (GitHub via the relative url, or a
# local mirror / bundle). If the superproject's origin is a local path the submodule url
# resolves to a local path too and git needs protocol.file.allow — enabled automatically here.
# Never commit from inside vendor/external/* (detached HEAD): edit the sibling repo, push,
# then bump the gitlink here (rule 4, docs/offline.md §1b).
set -euo pipefail
REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$REPO_ROOT"
cmd=${1:-status}

allow_file="-c protocol.file.allow=always"

case "$cmd" in
init)
    git $allow_file submodule update --init --quiet
    git -C vendor/external/pdk-sky130 sparse-checkout init --cone >/dev/null 2>&1 || true   # --cone: keeps the root README/VERSION; a bare `set` stays in non-cone mode and hides them
    git -C vendor/external/pdk-sky130 sparse-checkout set --cone rusteda-e7a6777d
    git $allow_file submodule update --quiet vendor/external/pdk-sky130
    exec "$0" status
    ;;
status)
    git submodule status
    for sm in vendor/external/*; do
        [ -f "$sm/.git" ] || continue
        if git -C "$sm" config --get core.sparseCheckout >/dev/null 2>&1; then
            echo "sparse $sm: $(git -C "$sm" sparse-checkout list | tr '\n' ' ')"
        fi
    done
    ;;
*)
    echo "usage: $0 {init|status}" >&2; exit 2 ;;
esac
