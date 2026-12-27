#!/bin/bash
# taskpack sky130-counter — the SKY130A first-chip flow as a pack (gate G8's run, judged).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
exec bash "$here/../../run-flow.sh" "$1" sky130 "$here/expect.json"
