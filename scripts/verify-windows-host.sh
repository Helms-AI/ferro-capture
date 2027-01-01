#!/bin/sh
# Compiles and tests the parts of the Windows host that build on any OS, and checks the shipped runtime.
# CI must have dotnet. Elsewhere a missing dotnet skips the compile steps.
# Not covered: the WinUI 3 app (FerroCapture.csproj, Views/) compiles only on Windows.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WIN_DIR="$ROOT/hosts/windows-winui3"
EXE="ferro-capture-windows-x86_64.exe"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
MAX_BYTES=1048576

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ferro-capture-win.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

fail() {
  echo "ERROR: $1" >&2
  exit 1
}

# The .NET file version is stored as UTF-16LE text in the executable.
check_runtime() {
  python3 - "$1" "$VERSION" "$MAX_BYTES" <<'PY' || exit 1
import re
import sys

path, version, max_bytes = sys.argv[1], sys.argv[2], int(sys.argv[3])
with open(path, "rb") as handle:
    data = handle.read()
if data[:2] != b"MZ":
    sys.exit(f"ERROR: {path} is not a Windows executable")
if len(data) > max_bytes:
    sys.exit(f"ERROR: {path} is {len(data)} bytes (limit {max_bytes}); was the .NET runtime bundled?")
key = "FileVersion".encode("utf-16-le")
found = re.search(re.escape(key) + rb"\x00\x00(?:\x00\x00)?((?:[0-9.]\x00)+)", data)
actual = found.group(1).decode("utf-16-le") if found else "unknown"
if actual != f"{version}.0":
    sys.exit(
        f"ERROR: {path} reports version {actual}, expected {version}.0. "
        "Run: sh scripts/build-windows-runtime.sh"
    )
print(f"    {path.rsplit('/', 1)[-1]}: version {actual}, {len(data)} bytes")
PY
}

echo "    Checking the shipped Windows runtime..."
check_runtime "$ROOT/plugin/runtime/$EXE"

if ! command -v dotnet >/dev/null 2>&1; then
  if [ "${CI:-}" = "true" ]; then
    fail "dotnet is required in CI to compile and test the Windows host."
  fi
  echo "    Skipped Windows compile and tests (dotnet not installed)."
  exit 0
fi
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1

echo "    Running Windows host tests (dotnet $(dotnet --version))..."
dotnet test "$WIN_DIR/Tests/FerroCapture.Windows.Tests.csproj" --artifacts-path "$WORK/tests"

echo "    Building the Windows runtime..."
sh "$ROOT/scripts/build-windows-runtime.sh" "$WORK/runtime"
check_runtime "$WORK/runtime/$EXE"

echo "    Running the Windows CLI..."
dotnet build "$WIN_DIR/Cli/FerroCapture.Windows.Cli.csproj" --nologo -c Release --artifacts-path "$WORK/cli" >"$WORK/cli.log" 2>&1 \
  || { cat "$WORK/cli.log" >&2; fail "Windows CLI build failed."; }
DLL="$(find "$WORK/cli/bin" -name ferro-capture-windows-x86_64.dll | head -n 1)"
[ -n "$DLL" ] || fail "Windows CLI build produced no ferro-capture-windows-x86_64.dll."
dotnet "$DLL" help --llms > "$WORK/llms.txt"
grep -Fq "(v$VERSION)" "$WORK/llms.txt" || fail "Windows help --llms does not report v$VERSION."
LLMS_BYTES="$(wc -c < "$WORK/llms.txt" | tr -d ' ')"
[ "$LLMS_BYTES" -lt 2048 ] || fail "Windows help --llms is $LLMS_BYTES bytes (limit 2047)."
echo "    Windows CLI reports v$VERSION (help --llms: $LLMS_BYTES bytes)."
