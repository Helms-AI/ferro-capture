#!/bin/sh
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FERRO_COMPILER="${FERRO_BIN:-/Users/ryan/GitHub/helms-ai/ferro/ferro/target/release/ferro}"
PKG="$ROOT/hosts/macos-swiftui"
APP="$ROOT/dist/FerroCapture.app"
CONTENTS="$APP/Contents"

echo "==> [1/4] Compiling pure-Ferro MVU core (ferro-capture-core)..."
mkdir -p "$ROOT/.build" "$ROOT/dist" "$ROOT/plugin/runtime"
"$FERRO_COMPILER" build --plugger "$ROOT/plugger.lock" --target macos-arm64 "$ROOT/src/main.ferro" -o "$ROOT/.build/ferro-capture-core"

echo "==> [2/4] Building SwiftUI 6 app + AI-native CLI/MCP (release)..."
swift build -c release --package-path "$PKG"

echo "==> [3/4] Assembling dist/FerroCapture.app..."
rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

cp "$PKG/.build/release/FerroCapture" "$CONTENTS/MacOS/FerroCapture"
cp "$ROOT/.build/ferro-capture-core" "$CONTENTS/Resources/ferro-capture-core"
cp "$ROOT/branding/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"
if [ -d "$PKG/.build/release/FerroCapture_FerroCapture.bundle" ]; then
  cp -R "$PKG/.build/release/FerroCapture_FerroCapture.bundle" "$CONTENTS/Resources/"
fi

# Refresh universal plugin macOS runtime binary
cp "$PKG/.build/release/ferro-capture" "$ROOT/plugin/runtime/ferro-capture-macos-arm64"
chmod +x "$ROOT/plugin/runtime/ferro-capture-macos-arm64" "$CONTENTS/MacOS/FerroCapture" "$CONTENTS/Resources/ferro-capture-core"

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
	<string>0.2.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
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
</dict>
</plist>
PLIST

echo "==> [4/4] Ad-hoc signing dist/FerroCapture.app..."
codesign --force --deep --sign - "$APP" >/dev/null
echo "BUNDLED OK: $APP"
ls -lh "$CONTENTS/MacOS/FerroCapture" "$CONTENTS/Resources/ferro-capture-core" "$ROOT/plugin/runtime/ferro-capture-macos-arm64"
