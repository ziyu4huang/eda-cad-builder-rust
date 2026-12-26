#!/bin/bash
# tools/verify-gates.sh — gate registry introspection (count is the single truth consumer)
set -euo pipefail
REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
TSV="$REPO_ROOT/tools/verify-gates.tsv"
case "${1:-count}" in
    count) awk 'NR>2 && $0 !~ /^#/ {print $1}' "$TSV" | wc -l | tr -d ' ' ;;
    list)  awk 'NR>2 && $0 !~ /^#/ {printf "%s\t%s\t%s\n", $1, $3, $4}' "$TSV" ;;
    *) echo "usage: verify-gates.sh count|list" >&2; exit 2 ;;
esac
