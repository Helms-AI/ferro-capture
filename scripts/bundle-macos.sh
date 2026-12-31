#!/bin/sh
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FERRO_COMPILER="${FERRO_BIN:-/Users/ryan/GitHub/helms-ai/ferro/target/release/ferro}"
if [ -z "${FERRO_BIN:-}" ] && [ ! -x "$FERRO_COMPILER" ] && command -v ferro >/dev/null 2>&1; then
  FERRO_COMPILER="$(command -v ferro)"
fi
PKG="$ROOT/hosts/macos-swiftui"
APP="$ROOT/dist/FerroCapture.app"
CONTENTS="$APP/Contents"

echo "==> [1/4] Compiling pure-Ferro MVU core (ferro-capture-core)..."
mkdir -p "$ROOT/.build" "$ROOT/dist" "$ROOT/plugin/runtime"
NEED_PLUGGER_LOCK=1
if [ -f "$ROOT/plugger.lock" ]; then
  VERSION_FERRO_PATH="$(sed -n 's/^[[:space:]]*"\([^"]*\/src\/ui\/version\.ferro\)".*/\1/p' "$ROOT/plugger.lock" | head -n 1)"
  if [ -n "$VERSION_FERRO_PATH" ] && [ -f "$VERSION_FERRO_PATH" ]; then
    NEED_PLUGGER_LOCK=0
  fi
fi
if [ "$NEED_PLUGGER_LOCK" -eq 1 ]; then
  FERRO_UI_CACHE="$ROOT/.build/ferro-ui-v0.4.0"
  if [ ! -f "$FERRO_UI_CACHE/src/ui/version.ferro" ]; then
    echo "    Fetching pinned ferro-ui v0.4.0 for plugger.lock..."
    rm -rf "$FERRO_UI_CACHE"
    git clone --depth 1 --branch v0.4.0 https://github.com/Helms-AI/ferro-ui.git "$FERRO_UI_CACHE"
  fi
  sed "s|<FERRO_UI_ROOT>|$FERRO_UI_CACHE|g" "$ROOT/plugger.lock.example" > "$ROOT/plugger.lock"
fi
"$FERRO_COMPILER" build --plugger "$ROOT/plugger.lock" --target macos-arm64 "$ROOT/src/main.ferro" -o "$ROOT/.build/ferro-capture-core"

echo "==> [2/4] Building SwiftUI 6 app + AI-native CLI/MCP (release)..."
swift build -c release --package-path "$PKG"

echo "==> [3/4] Assembling dist/FerroCapture.app..."
rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

cp "$PKG/.build/release/FerroCapture" "$CONTENTS/MacOS/FerroCapture"
cp "$ROOT/.build/ferro-capture-core" "$CONTENTS/Resources/ferro-capture-core"
cp "$PKG/.build/release/ferro-capture" "$CONTENTS/Resources/ferro-capture"
cp "$ROOT/branding/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"
if [ -d "$PKG/.build/release/FerroCapture_FerroCapture.bundle" ]; then
  cp -R "$PKG/.build/release/FerroCapture_FerroCapture.bundle" "$CONTENTS/Resources/"
fi

# Refresh universal plugin macOS runtime binary
cp "$PKG/.build/release/ferro-capture" "$ROOT/plugin/runtime/ferro-capture-macos-arm64"
chmod +x "$ROOT/plugin/runtime/ferro-capture-macos-arm64" "$CONTENTS/MacOS/FerroCapture" "$CONTENTS/Resources/ferro-capture-core" "$CONTENTS/Resources/ferro-capture"

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleDisplayName</key>
	<string>FerroCapture</string>
	<key>CFBundleExecutable</key>
	<string>FerroCapture</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>ai.helms.ferrocapture</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>FerroCapture</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>0.2.1</string>
	<key>CFBundleVersion</key>
	<string>2</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
	<key>NSScreenCaptureUsageDescription</key>
	<string>FerroCapture needs Screen Recording access to capture screenshots, video, and offline OCR locally.</string>
	<key>NSMicrophoneUsageDescription</key>
	<string>FerroCapture uses the microphone only when you enable voice recording.</string>
	<key>NSCameraUsageDescription</key>
	<string>FerroCapture uses the camera only when you enable the webcam overlay bubble.</string>
	<key>NSSpeechRecognitionUsageDescription</key>
	<string>FerroCapture uses on-device Speech Recognition only when you generate video captions.</string>
	<key>CFBundleDocumentTypes</key>
	<array>
		<dict>
			<key>CFBundleTypeName</key>
			<string>Image Document</string>
			<key>CFBundleTypeRole</key>
			<string>Editor</string>
			<key>LSHandlerRank</key>
			<string>Alternate</string>
			<key>LSItemContentTypes</key>
			<array>
				<string>public.png</string>
				<string>public.jpeg</string>
				<string>public.webp</string>
				<string>public.tiff</string>
				<string>com.compuserve.gif</string>
				<string>public.heic</string>
				<string>public.bmp</string>
			</array>
		</dict>
		<dict>
			<key>CFBundleTypeName</key>
			<string>Video Document</string>
			<key>CFBundleTypeRole</key>
			<string>Editor</string>
			<key>LSHandlerRank</key>
			<string>Alternate</string>
			<key>LSItemContentTypes</key>
			<array>
				<string>public.mpeg-4</string>
				<string>com.apple.quicktime-movie</string>
			</array>
		</dict>
	</array>
</dict>
</plist>
PLIST

# Zero-config OAuth credential injection into Info.plist (never echoes values).
read_env_file_value() {
  _key="$1"
  _file="$ROOT/.env.oauth.local"
  [ -f "$_file" ] || return 0
  awk -v k="$_key" '
    BEGIN { FS="=" }
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    {
      name=$1
      sub(/^[[:space:]]+/, "", name)
      sub(/[[:space:]]+$/, "", name)
      if (name == k) {
        val=substr($0, index($0, "=") + 1)
        sub(/\r$/, "", val)
        sub(/^[[:space:]]+/, "", val)
        sub(/[[:space:]]+$/, "", val)
        if ((substr(val, 1, 1) == "\"" && substr(val, length(val), 1) == "\"") ||
            (substr(val, 1, 1) == "\047" && substr(val, length(val), 1) == "\047")) {
          val=substr(val, 2, length(val) - 2)
        }
        print val
        exit
      }
    }
  ' "$_file"
}

resolve_oauth_var() {
  _key="$1"
  eval "_current=\${$_key:-}"
  if [ -n "$_current" ]; then
    printf '%s' "$_current"
  else
    read_env_file_value "$_key"
  fi
}

PLIST_PATH="$CONTENTS/Info.plist"
PLIST_BUDDY="/usr/libexec/PlistBuddy"
INJECTED_KEYS=""

inject_oauth_provider() {
  _plist_key="$1"
  _id_var="$2"
  _secret_var="$3"

  _cid="$(resolve_oauth_var "$_id_var")"
  [ -n "$_cid" ] || return 0
  _csecret="$(resolve_oauth_var "$_secret_var")"

  if [ -z "$INJECTED_KEYS" ]; then
    "$PLIST_BUDDY" -c "Add :FerroOAuthApps dict" "$PLIST_PATH" >/dev/null 2>&1 || true
  fi
  "$PLIST_BUDDY" -c "Add :FerroOAuthApps:${_plist_key} dict" "$PLIST_PATH" >/dev/null 2>&1 || true
  "$PLIST_BUDDY" -c "Add :FerroOAuthApps:${_plist_key}:clientId string" "$PLIST_PATH" >/dev/null 2>&1 || true
  "$PLIST_BUDDY" -c "Set :FerroOAuthApps:${_plist_key}:clientId ${_cid}" "$PLIST_PATH" >/dev/null
  if [ -n "$_csecret" ]; then
    "$PLIST_BUDDY" -c "Add :FerroOAuthApps:${_plist_key}:clientSecret string" "$PLIST_PATH" >/dev/null 2>&1 || true
    "$PLIST_BUDDY" -c "Set :FerroOAuthApps:${_plist_key}:clientSecret ${_csecret}" "$PLIST_PATH" >/dev/null
  fi
  if [ -z "$INJECTED_KEYS" ]; then
    INJECTED_KEYS="$_plist_key"
  else
    INJECTED_KEYS="$INJECTED_KEYS $_plist_key"
  fi
}

inject_oauth_provider "google" "FERRO_OAUTH_GOOGLE_CLIENT_ID" "FERRO_OAUTH_GOOGLE_CLIENT_SECRET"
inject_oauth_provider "onedrive" "FERRO_OAUTH_ONEDRIVE_CLIENT_ID" "FERRO_OAUTH_ONEDRIVE_CLIENT_SECRET"
inject_oauth_provider "dropbox" "FERRO_OAUTH_DROPBOX_CLIENT_ID" "FERRO_OAUTH_DROPBOX_CLIENT_SECRET"
inject_oauth_provider "box" "FERRO_OAUTH_BOX_CLIENT_ID" "FERRO_OAUTH_BOX_CLIENT_SECRET"

if [ -n "$INJECTED_KEYS" ]; then
  echo "    Injected FerroOAuthApps config for: $INJECTED_KEYS"
else
  echo "    No FERRO_OAUTH_* client IDs provided; app will use BYO overrides or env vars."
fi

SIGN_ID="${FERRO_CODESIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ] && [ "${FERRO_AUTO_DEV_SIGN:-0}" = "1" ]; then
  SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development:/{print $2; exit}' || true)"
fi
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="-"
fi

USE_HARDENED_RUNTIME=0
if [ "$SIGN_ID" != "-" ]; then
  case "$SIGN_ID" in
    "Developer ID Application"*)
      USE_HARDENED_RUNTIME=1
      ;;
    *)
      if security find-identity -v -p codesigning 2>/dev/null | grep -F "$SIGN_ID" | grep -q "Developer ID Application"; then
        USE_HARDENED_RUNTIME=1
      fi
      ;;
  esac
fi

if [ "$SIGN_ID" = "-" ]; then
  echo "==> [4/4] Ad-hoc signing dist/FerroCapture.app..."
  codesign --force --deep --sign - "$APP" >/dev/null
elif [ "$USE_HARDENED_RUNTIME" -eq 1 ]; then
  echo "==> [4/4] Signing inner binaries and dist/FerroCapture.app with Developer ID hardened runtime..."
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$CONTENTS/Resources/ferro-capture-core" >/dev/null
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$CONTENTS/Resources/ferro-capture" >/dev/null
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_ID" "$APP" >/dev/null
else
  echo "==> [4/4] Signing inner binaries and dist/FerroCapture.app with configured identity..."
  codesign --force --sign "$SIGN_ID" "$CONTENTS/Resources/ferro-capture-core" >/dev/null
  codesign --force --sign "$SIGN_ID" "$CONTENTS/Resources/ferro-capture" >/dev/null
  codesign --force --deep --sign "$SIGN_ID" "$APP" >/dev/null
fi

codesign --verify --deep --strict "$APP"
echo "BUNDLED OK: $APP"
ls -lh "$CONTENTS/MacOS/FerroCapture" "$CONTENTS/Resources/ferro-capture-core" "$ROOT/plugin/runtime/ferro-capture-macos-arm64"
