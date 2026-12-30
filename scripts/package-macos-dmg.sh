#!/bin/sh
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION_FILE="$ROOT/VERSION"
if [ ! -f "$VERSION_FILE" ]; then
  echo "ERROR: VERSION file missing at $VERSION_FILE" >&2
  exit 1
fi
VERSION="$(tr -d ' \t\r\n' < "$VERSION_FILE")"
if [ -z "$VERSION" ]; then
  echo "ERROR: VERSION file is empty" >&2
  exit 1
fi

APP="$ROOT/dist/FerroCapture.app"
if [ ! -d "$APP" ]; then
  echo "ERROR: $APP not found. Run scripts/bundle-macos.sh first." >&2
  exit 1
fi

DMG="$ROOT/dist/FerroCapture-${VERSION}-macos-arm64.dmg"
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ferro-capture-dmg.XXXXXX")"
trap 'rm -rf "$STAGE_DIR"' EXIT

echo "==> [1/3] Staging FerroCapture ${VERSION} into DMG folder..."
cp -R "$APP" "$STAGE_DIR/FerroCapture.app"
ln -s /Applications "$STAGE_DIR/Applications"

echo "==> [2/3] Creating $DMG..."
rm -f "$DMG"
hdiutil create -volname "FerroCapture" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG" >/dev/null

SIGN_ID="${FERRO_CODESIGN_IDENTITY:-}"
if [ -n "$SIGN_ID" ] && [ "$SIGN_ID" != "-" ]; then
  IS_DEVELOPER_ID=0
  case "$SIGN_ID" in
    "Developer ID Application"*)
      IS_DEVELOPER_ID=1
      ;;
    *)
      if security find-identity -v -p codesigning 2>/dev/null | grep -F "$SIGN_ID" | grep -q "Developer ID Application"; then
        IS_DEVELOPER_ID=1
      fi
      ;;
  esac
  if [ "$IS_DEVELOPER_ID" -eq 1 ]; then
    echo "==> [3/3] Signing DMG with Developer ID + timestamp..."
    codesign --force --timestamp --sign "$SIGN_ID" "$DMG" >/dev/null
  else
    echo "==> [3/3] Signing DMG with configured identity..."
    codesign --force --sign "$SIGN_ID" "$DMG" >/dev/null
  fi
else
  echo "==> [3/3] Skipping DMG signature (FERRO_CODESIGN_IDENTITY unset or ad-hoc)."
fi

if [ -n "${FERRO_NOTARY_PROFILE:-}" ]; then
  echo "==> Submitting DMG for Apple notarization..."
  xcrun notarytool submit "$DMG" --keychain-profile "$FERRO_NOTARY_PROFILE" --wait
  echo "==> Stapling notarization ticket..."
  xcrun stapler staple "$DMG"
else
  echo "    Optional notarization: xcrun notarytool store-credentials \"ferro-notary\" --apple-id <id> --team-id <team> --password <app-password> && FERRO_NOTARY_PROFILE=ferro-notary sh scripts/package-macos-dmg.sh"
fi

echo "DMG READY: $DMG"
ls -lh "$DMG"
