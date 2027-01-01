#!/bin/sh
set -eu
DIR="$(cd "$(dirname "$0")" && pwd)"
PREFIX="${HOME}/.local"
mkdir -p "$PREFIX/bin" "$PREFIX/share/ferro-capture" "$PREFIX/share/applications" "$PREFIX/share/icons/hicolor/512x512/apps"
cp -R "$DIR/share/ferro-capture/"* "$PREFIX/share/ferro-capture/"
if [ -f "$DIR/share/icons/hicolor/512x512/apps/ferro-capture.png" ]; then
  cp "$DIR/share/icons/hicolor/512x512/apps/ferro-capture.png" "$PREFIX/share/icons/hicolor/512x512/apps/ferro-capture.png"
fi
cat >"$PREFIX/bin/ferro-capture" <<INNER
#!/bin/sh
set -eu
exec python3 "${PREFIX}/share/ferro-capture/ferro_capture_cli.py" "\$@"
INNER
chmod +x "$PREFIX/bin/ferro-capture"
sed "s|^Exec=.*|Exec=${PREFIX}/bin/ferro-capture --gui %F|" "$DIR/share/applications/ferro-capture.desktop" >"$PREFIX/share/applications/ferro-capture.desktop"
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$PREFIX/share/applications" >/dev/null 2>&1 || true
echo "Installed FerroCapture to $PREFIX/bin/ferro-capture"
