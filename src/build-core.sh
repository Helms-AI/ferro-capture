#!/bin/sh
# Builds the Ferro core with the ferro-ui checkout that sits beside this repository.
set -eu
[ "$#" -eq 2 ] || { echo "Usage: src/build-core.sh PLATFORM OUTPUT" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UI="$(cd "${FERRO_UI_ROOT:-$ROOT/../ferro-ui}" && pwd)"
mkdir -p "$ROOT/.build" "$(dirname "$2")"
sed "s|<FERRO_UI_ROOT>|$UI|g" "$ROOT/plugger.lock.example" > "$ROOT/plugger.lock"
MACOSX_DEPLOYMENT_TARGET=14.0 "${FERRO_BIN:-ferro}" build --plugger "$ROOT/plugger.lock" --target "$1" "$ROOT/src/main.ferro" -o "$2"
