#!/bin/sh
# Deterministic cross-platform verification for FerroCapture.
# Invoked by plugin/vendor.json ("sh ../scripts/verify-crossplatform-ci.sh") from plugin/
# or directly from the repository root.
if [ -n "${BASH_VERSION:-}" ]; then
  set -euo pipefail
else
  set -eu
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "==> [1/4] Checking ferro-capture plugin runtime..."
RUNTIME_WRAPPER="$ROOT/plugin/runtime/ferro-capture"
OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"
HAS_COMPILED_RUNTIME=0
if [ "$OS_NAME" = "Darwin" ] && [ "$ARCH_NAME" = "arm64" ] && [ -x "$ROOT/plugin/runtime/ferro-capture-macos-arm64" ]; then
  HAS_COMPILED_RUNTIME=1
elif [ "$OS_NAME" = "Linux" ] && [ "$ARCH_NAME" = "aarch64" ] && [ -x "$ROOT/plugin/runtime/ferro-capture-linux-aarch64" ]; then
  HAS_COMPILED_RUNTIME=1
elif [ -x "$ROOT/hosts/macos-swiftui/.build/release/ferro-capture" ]; then
  HAS_COMPILED_RUNTIME=1
fi

if [ -x "$RUNTIME_WRAPPER" ] && [ "$HAS_COMPILED_RUNTIME" -eq 1 ]; then
  "$RUNTIME_WRAPPER" --version
  LLMS_BYTES="$("$RUNTIME_WRAPPER" help --llms | wc -c | tr -d ' ')"
  echo "    help --llms bytes: $LLMS_BYTES"
  if [ "$LLMS_BYTES" -le 0 ] || [ "$LLMS_BYTES" -ge 2048 ]; then
    echo "ERROR: ferro-capture help --llms size ($LLMS_BYTES) must be between 1 and 2047 bytes" >&2
    exit 1
  fi
else
  echo "    Skipped runtime smoke check (compiled binary not present yet; built by scripts/bundle-macos.sh in CI)."
fi

echo "==> [2/4] Running macOS SwiftUI host tests (swift test)..."
if [ "$OS_NAME" = "Darwin" ] || command -v swift >/dev/null 2>&1; then
  swift test --package-path "$ROOT/hosts/macos-swiftui"
else
  echo "    Skipped swift test (swift toolchain not available on $OS_NAME)."
fi

echo "==> [3/4] Validating Linux GTK4/Wayland host (py_compile + unittest)..."
python3 -m py_compile "$ROOT"/hosts/linux-gtk4-wayland/*.py
python3 -m unittest discover -s "$ROOT/hosts/linux-gtk4-wayland" -p 'test_*.py'

echo "==> [4/4] Validating Windows WinUI 3 host..."
WIN_DIR="$ROOT/hosts/windows-winui3"
sh "$ROOT/scripts/verify-windows-host.sh"
case "$OS_NAME" in
  MINGW*|MSYS*|CYGWIN*|Windows_NT) dotnet build "$WIN_DIR/FerroCapture.csproj" --nologo ;;
  *) echo "    Not compiled: the WinUI 3 app (needs Windows). Checking its XML and C# syntax only." ;;
esac

python3 - "$WIN_DIR" <<'PY'
import os
import sys
import xml.etree.ElementTree as ET

win_dir = sys.argv[1]



def sources(*extensions: str) -> list[str]:
    found = []
    for folder, subfolders, names in os.walk(win_dir):
        subfolders[:] = [name for name in subfolders if name not in ("bin", "obj")]
        found += [os.path.join(folder, name) for name in names if name.endswith(extensions)]
    return sorted(found)


xml_files = sources(".csproj", ".xaml", ".appxmanifest")
if not xml_files:
    sys.exit(f"ERROR: No .csproj or .xaml files found in {win_dir}")

for path in xml_files:
    try:
        ET.parse(path)
    except ET.ParseError as exc:
        sys.exit(f"ERROR: Malformed XML in {path}: {exc}")

cs_files = sources(".cs")
if not cs_files:
    sys.exit(f"ERROR: No .cs files found in {win_dir}")

MATCH = {"}": "{", ")": "(", "]": "["}


def line_col(text: str, pos: int) -> tuple[int, int]:
    line = text.count("\n", 0, pos) + 1
    last_nl = text.rfind("\n", 0, pos)
    col = pos - last_nl
    return line, col


def check_cs(path: str) -> None:
    with open(path, "r", encoding="utf-8") as f:
        src = f.read()
    n = len(src)
    i = 0
    stack: list[tuple[str, int]] = []
    # Track interpolated string brace nesting: each entry is (verbatim, brace_depth).
    interp_stack: list[tuple[bool, int]] = []

    while i < n:
        ch = src[i]
        nxt = src[i + 1] if i + 1 < n else ""

        # Comments
        if ch == "/" and nxt == "/":
            i += 2
            while i < n and src[i] != "\n":
                i += 1
            continue
        if ch == "/" and nxt == "*":
            start = i
            end = src.find("*/", i + 2)
            if end == -1:
                ln, cl = line_col(src, start)
                sys.exit(f"ERROR: Unclosed block comment in {path}:{ln}:{cl}")
            i = end + 2
            continue

        # Raw string literal: """ ... """
        if ch == '"' and src.startswith('"""', i):
            start = i
            ticks = 0
            while i < n and src[i] == '"':
                ticks += 1
                i += 1
            delim = '"' * ticks
            end = src.find(delim, i)
            if end == -1:
                ln, cl = line_col(src, start)
                sys.exit(f"ERROR: Unclosed raw string in {path}:{ln}:{cl}")
            i = end + ticks
            continue

        # Check string prefixes: $@", @$", @", $", "
        if src.startswith('$@"', i) or src.startswith('@$"', i):
            start = i
            i += 3
            while i < n:
                if src[i] == '"':
                    if i + 1 < n and src[i + 1] == '"':
                        i += 2
                        continue
                    i += 1
                    break
                if src[i] == "{":
                    if i + 1 < n and src[i + 1] == "{":
                        i += 2
                        continue
                    interp_stack.append((True, len(stack)))
                    stack.append(("{", i))
                    i += 1
                    break
                i += 1
            else:
                ln, cl = line_col(src, start)
                sys.exit(f"ERROR: Unclosed verbatim interpolated string in {path}:{ln}:{cl}")
            continue

        if ch == "@" and nxt == '"':
            start = i
            i += 2
            while i < n:
                if src[i] == '"':
                    if i + 1 < n and src[i + 1] == '"':
                        i += 2
                        continue
                    i += 1
                    break
                i += 1
            else:
                ln, cl = line_col(src, start)
                sys.exit(f"ERROR: Unclosed verbatim string in {path}:{ln}:{cl}")
            continue

        if ch == "$" and nxt == '"':
            start = i
            i += 2
            while i < n:
                if src[i] == "\\":
                    i += 2
                    continue
                if src[i] == '"':
                    i += 1
                    break
                if src[i] == "{":
                    if i + 1 < n and src[i + 1] == "{":
                        i += 2
                        continue
                    interp_stack.append((False, len(stack)))
                    stack.append(("{", i))
                    i += 1
                    break
                if src[i] == "\n":
                    ln, cl = line_col(src, start)
                    sys.exit(f"ERROR: Unterminated interpolated string in {path}:{ln}:{cl}")
                i += 1
            else:
                ln, cl = line_col(src, start)
                sys.exit(f"ERROR: Unclosed interpolated string in {path}:{ln}:{cl}")
            continue

        if ch == '"':
            start = i
            i += 1
            while i < n:
                if src[i] == "\\":
                    i += 2
                    continue
                if src[i] == '"':
                    i += 1
                    break
                if src[i] == "\n":
                    ln, cl = line_col(src, start)
                    sys.exit(f"ERROR: Unterminated string literal in {path}:{ln}:{cl}")
                i += 1
            else:
                ln, cl = line_col(src, start)
                sys.exit(f"ERROR: Unclosed string literal in {path}:{ln}:{cl}")
            continue

        # Char literal
        if ch == "'":
            start = i
            i += 1
            if i < n and src[i] == "\\":
                i += 2
            else:
                i += 1
            if i >= n or src[i] != "'":
                # Could be a single-char unicode escape like '\u0000' or '\x00'
                end_sq = src.find("'", start + 1)
                if end_sq == -1 or "\n" in src[start:end_sq]:
                    ln, cl = line_col(src, start)
                    sys.exit(f"ERROR: Unclosed char literal in {path}:{ln}:{cl}")
                i = end_sq + 1
            else:
                i += 1
            continue

        # Closing brace that resumes an interpolated string
        if ch == "}" and interp_stack and len(stack) - 1 == interp_stack[-1][1] and stack[-1][0] == "{":
            verbatim, _ = interp_stack.pop()
            stack.pop()
            start = i
            i += 1
            while i < n:
                if verbatim:
                    if src[i] == '"':
                        if i + 1 < n and src[i + 1] == '"':
                            i += 2
                            continue
                        i += 1
                        break
                    if src[i] == "{":
                        if i + 1 < n and src[i + 1] == "{":
                            i += 2
                            continue
                        interp_stack.append((True, len(stack)))
                        stack.append(("{", i))
                        i += 1
                        break
                    i += 1
                else:
                    if src[i] == "\\":
                        i += 2
                        continue
                    if src[i] == '"':
                        i += 1
                        break
                    if src[i] == "{":
                        if i + 1 < n and src[i + 1] == "{":
                            i += 2
                            continue
                        interp_stack.append((False, len(stack)))
                        stack.append(("{", i))
                        i += 1
                        break
                    if src[i] == "\n":
                        ln, cl = line_col(src, start)
                        sys.exit(f"ERROR: Unterminated interpolated string continuation in {path}:{ln}:{cl}")
                    i += 1
            else:
                ln, cl = line_col(src, start)
                sys.exit(f"ERROR: Unclosed interpolated string continuation in {path}:{ln}:{cl}")
            continue

        if ch in "{([":
            stack.append((ch, i))
        elif ch in "})]":
            if not stack or stack[-1][0] != MATCH[ch]:
                ln, cl = line_col(src, i)
                expected = stack[-1][0] if stack else "none"
                sys.exit(f"ERROR: Unmatched '{ch}' (top='{expected}') in {path}:{ln}:{cl}")
            stack.pop()

        i += 1

    if stack:
        ch, pos = stack[-1]
        ln, cl = line_col(src, pos)
        sys.exit(f"ERROR: Unclosed '{ch}' in {path}:{ln}:{cl}")


for cs_path in cs_files:
    check_cs(cs_path)

print(f"    Validated {len(xml_files)} XML files and {len(cs_files)} C# files.")
PY

echo "Cross-platform CI verification PASSED."
