#!/usr/bin/env bash
# CI runner for FerroCapture monotonic ratchet gate.
# Safe in shallow GitHub Actions checkouts (fetches origin main/develop before running).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  git fetch --no-tags --depth=200 origin \
    +refs/heads/main:refs/remotes/origin/main \
    +refs/heads/develop:refs/remotes/origin/develop >/dev/null 2>&1 || true
fi

CEILING="$(python3 -c 'import json; print(json.load(open(".ratchet/full-implementation.json"))["ratchet"]["currentCeiling"])')"
echo "Ratchet ceiling: $CEILING"
OUTPUT="$(bash scripts/ratchet-completeness.sh --verbose)"
echo "$OUTPUT"
ACTUAL="$(echo "$OUTPUT" | tail -n 1)"
echo "Measured gaps: $ACTUAL (ceiling: $CEILING)"
if [ "$ACTUAL" -gt "$CEILING" ]; then
  echo "ERROR: Ratchet regression: actual ($ACTUAL) > currentCeiling ($CEILING)" >&2
  exit 1
fi
