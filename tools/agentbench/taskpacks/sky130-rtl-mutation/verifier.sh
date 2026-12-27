#!/bin/bash
# taskpack sky130-rtl-mutation — NEGATIVE CONTROL for the STA oracle (upstream's own arm:
# examples/first-chip/check.py:193 mutates `count + 24'd1` -> `+ 24'd3` and expects the
# sky130A slow corner to violate max_transition on exactly 4 endpoints, exit 1).
# The pack PASSES iff the flow fails exactly that way; a judge that reports PASS/other
# numbers here is broken and no STA-based score in this sweep may be counted.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
exec bash "$here/../../run-flow.sh" "$1" sky130 "$here/expect.json"
