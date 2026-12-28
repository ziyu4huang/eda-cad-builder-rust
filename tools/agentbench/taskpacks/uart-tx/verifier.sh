#!/bin/bash
# taskpack uart-tx — FUNCTIONAL oracle: the flow's `sim` step (RustSim, gate-level,
# zero-delay) runs a HIDDEN testbench against the routed netlist. PASS requires the
# default positive contract AND sim completed with 0 failed assertions / 0 timing
# violations (judge.py required_steps). Dropping the `simulation` block from design.json
# removes the sim step -> STEP_MISSING_OR_FAILED; a wrong transmitter (MSB-first bit
# order, off-by-one bit durations, early busy deassertion, an accepted start-during-busy)
# fails the hidden testbench -> STEP_MISSING_OR_FAILED too.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
exec bash "$here/../../run-flow.sh" "$1" ihp "$here/expect.json"
