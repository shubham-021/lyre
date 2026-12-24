#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-debug}"
APP_DIR="$ROOT/build/Lyre.app"
CONTENTS="$APP_DIR/Contents"

echo "Building LyreApp ($CONFIG)..."
swift build --package-path "$ROOT" -c "$CONFIG" --product LyreApp
BIN_DIR="$(swift build --package-path "$ROOT" -c "$CONFIG" --show-bin-path)"

killall Lyre 2>/dev/null || true
rm -rf "$APP_DIR"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
cp "$BIN_DIR/LyreApp" "$CONTENTS/MacOS/Lyre"
if [ -f "$ROOT/Resources/Lyre.icns" ]; then
    cp "$ROOT/Resources/Lyre.icns" "$CONTENTS/Resources/Lyre.icns"
fi

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Lyre</string>
    <key>CFBundleIdentifier</key>
    <string>com.lyre.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Lyre</string>
    <key>CFBundleDisplayName</key>
    <string>Lyre</string>
    <key>CFBundleIconFile</key>
    <string>Lyre</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAccessibilityUsageDescription</key>
    <string>Lyre needs Accessibility access to recognize buttons and replay your recorded moves safely.</string>
</dict>
</plist>
PLIST

echo "Ad-hoc signing $APP_DIR..."
codesign --force --deep --sign - "$APP_DIR"
echo "Built: $APP_DIR"
echo "Launching $APP_DIR..."
open "$APP_DIR"
