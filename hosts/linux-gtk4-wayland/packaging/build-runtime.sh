#!/bin/sh
# Packs every host module into one file that python3 runs on any processor.
# Fixed timestamps and modes keep the file unchanged when the sources are unchanged.
set -eu
[ "$#" -eq 1 ] || { echo "Usage: build-runtime.sh OUTPUT" >&2; exit 2; }
HOST="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
mkdir "$WORK/app"
for FILE in "$HOST"/*.py; do
  case "${FILE##*/}" in test_*) ;; *) cp "$FILE" "$WORK/app/" ;; esac
done
printf 'from ferro_capture_cli import main\n\nraise SystemExit(main())\n' > "$WORK/app/__main__.py"
chmod 644 "$WORK"/app/*.py
TZ=UTC touch -t 202001010000 "$WORK"/app/*.py
TZ=UTC python3 -m zipapp "$WORK/app" -p '/usr/bin/env python3' -o "$1"
chmod 755 "$1"
