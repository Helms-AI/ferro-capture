#!/bin/sh
# Builds the Windows CLI/MCP runtime exactly as it ships in plugin/runtime/:
# one win-x64 file that uses the installed .NET runtime. Works on macOS, Linux and Windows.
#
#   sh scripts/build-windows-runtime.sh                 # refresh plugin/runtime/
#   sh scripts/build-windows-runtime.sh <output_dir>    # build somewhere else
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${1:-$ROOT/plugin/runtime}"
EXE="ferro-capture-windows-x86_64.exe"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ferro-capture-win.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# SelfContained must be a property: `--self-contained false` still bundled .NET (68 MB) with SDK 10.0.100-rc.1.
dotnet publish "$ROOT/hosts/windows-winui3/Cli/FerroCapture.Windows.Cli.csproj" \
  --nologo -c Release -r win-x64 \
  -p:SelfContained=false -p:PublishSingleFile=true -p:DebugType=none \
  --artifacts-path "$WORK/artifacts" -o "$WORK/out"

mkdir -p "$OUT_DIR"
cp "$WORK/out/$EXE" "$OUT_DIR/$EXE"
chmod 755 "$OUT_DIR/$EXE"
echo "Built $OUT_DIR/$EXE"
