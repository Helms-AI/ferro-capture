#!/bin/sh
# Portable POSIX sh packager and user-local installer for FerroCapture Linux (GTK4 / Wayland + X11).
# Usage:
#   sh scripts/package-linux.sh --install [--set-default-editor]
#   sh scripts/package-linux.sh --tarball [output_dir]
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
HOST_DIR="$ROOT/hosts/linux-gtk4-wayland"
BRAND_ICON="$ROOT/branding/ferro-capture-icon-512.png"
VERSION="0.4.0"

MODE="${1:---tarball}"
SET_DEFAULT=0
OUT_DIR="$ROOT/dist"

shift || true
while [ "$#" -gt 0 ]; do
  case "$1" in
    --set-default-editor) SET_DEFAULT=1 ;;
    *) OUT_DIR="$1" ;;
  esac
  shift
done

write_desktop_file() {
  target_path="$1"
  exec_bin="$2"
  mkdir -p "$(dirname "$target_path")"
  cat >"$target_path" <<EOF
[Desktop Entry]
Type=Application
Name=FerroCapture
GenericName=Screen Capture & Image Editor
Comment=Capture, annotate, edit images/videos, and run local OCR
Exec=${exec_bin} --gui %F
Icon=ferro-capture
Terminal=false
Categories=Graphics;Utility;Photography;AudioVideo;
MimeType=image/png;image/jpeg;image/webp;image/gif;image/tiff;image/bmp;image/heic;video/mp4;video/quicktime;video/webm;video/x-matroska;
StartupWMClass=ai.helms.ferro-capture
StartupNotify=true
EOF
}

write_launcher() {
  target_bin="$1"
  app_share_dir="$2"
  mkdir -p "$(dirname "$target_bin")"
  cat >"$target_bin" <<EOF
#!/bin/sh
set -eu
exec python3 "${app_share_dir}/ferro_capture_cli.py" "\$@"
EOF
  chmod +x "$target_bin"
}

if [ "$MODE" = "--install" ]; then
  PREFIX="${HOME}/.local"
  SHARE_DIR="${PREFIX}/share/ferro-capture"
  BIN_PATH="${PREFIX}/bin/ferro-capture"
  DESKTOP_PATH="${PREFIX}/share/applications/ferro-capture.desktop"
  ICON_DIR="${PREFIX}/share/icons/hicolor/512x512/apps"

  mkdir -p "$SHARE_DIR" "$ICON_DIR"
  cp "$HOST_DIR"/ferro_capture_gtk4.py \
     "$HOST_DIR"/ferro_capture_state.py \
     "$HOST_DIR"/ferro_capture_cli.py \
     "$HOST_DIR"/hotkeys_and_tray.py \
     "$HOST_DIR"/storage_providers.py \
     "$SHARE_DIR/"
  chmod +x "$SHARE_DIR/ferro_capture_gtk4.py" "$SHARE_DIR/ferro_capture_cli.py"
  if [ -f "$BRAND_ICON" ]; then
    cp "$BRAND_ICON" "$ICON_DIR/ferro-capture.png"
  fi
  write_launcher "$BIN_PATH" "$SHARE_DIR"
  write_desktop_file "$DESKTOP_PATH" "$BIN_PATH"

  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "${PREFIX}/share/applications" >/dev/null 2>&1 || true
  fi
  if [ "$SET_DEFAULT" -eq 1 ] && command -v xdg-mime >/dev/null 2>&1; then
    for mime in image/png image/jpeg image/webp image/gif image/tiff image/bmp image/heic; do
      xdg-mime default ferro-capture.desktop "$mime"
    done
    echo "Registered ferro-capture.desktop as default image editor."
  fi
  echo "Installed FerroCapture ${VERSION} to ${BIN_PATH}"
  exit 0
fi

if [ "$MODE" = "--tarball" ]; then
  ARCH="$(uname -m)"
  STAGE_NAME="ferro-capture-${VERSION}-linux-${ARCH}"
  STAGE_ROOT="${OUT_DIR}/.stage-${STAGE_NAME}"
  BUNDLE_DIR="${STAGE_ROOT}/${STAGE_NAME}"
  rm -rf "$STAGE_ROOT"
  mkdir -p "$BUNDLE_DIR/share/ferro-capture" "$BUNDLE_DIR/bin" "$BUNDLE_DIR/share/applications" "$BUNDLE_DIR/share/icons/hicolor/512x512/apps"

  cp "$HOST_DIR"/ferro_capture_gtk4.py \
     "$HOST_DIR"/ferro_capture_state.py \
     "$HOST_DIR"/ferro_capture_cli.py \
     "$HOST_DIR"/hotkeys_and_tray.py \
     "$HOST_DIR"/storage_providers.py \
     "$HOST_DIR"/README.md \
     "$BUNDLE_DIR/share/ferro-capture/"
  if [ -f "$BRAND_ICON" ]; then
    cp "$BRAND_ICON" "$BUNDLE_DIR/share/icons/hicolor/512x512/apps/ferro-capture.png"
  fi

  cat >"$BUNDLE_DIR/bin/ferro-capture" <<'EOF'
#!/bin/sh
set -eu
DIR="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$DIR/../share/ferro-capture/ferro_capture_cli.py" "$@"
EOF
  chmod +x "$BUNDLE_DIR/bin/ferro-capture"
  write_desktop_file "$BUNDLE_DIR/share/applications/ferro-capture.desktop" "ferro-capture"

  cat >"$BUNDLE_DIR/install.sh" <<'EOF'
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
EOF
  chmod +x "$BUNDLE_DIR/install.sh"

  mkdir -p "$OUT_DIR"
  ARCHIVE="${OUT_DIR}/${STAGE_NAME}.tar.gz"
  tar -czf "$ARCHIVE" -C "$STAGE_ROOT" "$STAGE_NAME"
  rm -rf "$STAGE_ROOT"
  echo "Created ${ARCHIVE}"
  exit 0
fi

echo "Usage: $0 [--install [--set-default-editor] | --tarball [output_dir]]" >&2
exit 2
