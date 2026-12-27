#!/bin/bash
# taskpack first-chip-counter — receipt-driven judge (tools/agentbench/judge.py via run-flow.sh).
# $1 = workdir; PASS iff exit 0. Contract: expect.json (17/17, corners met, DRC clean with
# rules, LVS 0 mismatches, LEC equivalent, GDS bound, stage sequence, config/SDC period consistent).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
exec bash "$here/../../run-flow.sh" "$1" ihp "$here/expect.json"
