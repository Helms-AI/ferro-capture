#!/bin/sh
# Publishes the Windows command line as one file that uses the installed .NET runtime. Works on any OS.
set -eu
[ "$#" -eq 1 ] || { echo "Usage: build-runtime.sh OUTPUT" >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
# SelfContained must be a property: `--self-contained false` still bundled .NET with SDK 10.0.100-rc.1.
dotnet publish "$HERE/FerroCapture.Windows.Cli.csproj" -c Release -r win-x64 -p:SelfContained=false \
  -p:PublishSingleFile=true -p:DebugType=none --artifacts-path "$WORK/artifacts" -o "$WORK/out"
cp "$WORK/out/ferro-capture-windows-x86_64.exe" "$1"
