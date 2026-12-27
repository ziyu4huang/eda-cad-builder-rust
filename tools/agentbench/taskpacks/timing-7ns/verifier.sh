#!/bin/bash
# taskpack timing-7ns — the design must ACTUALLY run at a 7 ns clock and still close 17/17.
# The judge parses create_clock -period from prepare_inputs/design.sdc (the SDC STA used) and
# requires it to be 7; it also requires design.json clock_period_ns == SDC period (F1 guard:
# upstream lab-emi/RustEDA#7 — the config field alone never reaches STA when `sdc` is set).
# Score for ranking = total routed wirelength (µm, lower is better).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
exec bash "$here/../../run-flow.sh" "$1" ihp "$here/expect.json"
