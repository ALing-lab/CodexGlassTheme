#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/CodexGlassTheme.app"
ICONSET="$BUILD_DIR/AppIcon.iconset"
ICNS="$BUILD_DIR/AppIcon.icns"
VERSION="1.1.0"

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR" "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compiling Universal binary (arm64 + x86_64)..."
xcrun swiftc -swift-version 5 -O -target arm64-apple-macosx13.0 \
  -framework AppKit -framework Foundation -framework UniformTypeIdentifiers \
  "$ROOT/Sources/main.swift" -o "$BUILD_DIR/CodexGlassTheme-arm64"

xcrun swiftc -swift-version 5 -O -target x86_64-apple-macosx13.0 \
  -framework AppKit -framework Foundation -framework UniformTypeIdentifiers \
  "$ROOT/Sources/main.swift" -o "$BUILD_DIR/CodexGlassTheme-x86_64"

lipo -create \
  "$BUILD_DIR/CodexGlassTheme-arm64" \
  "$BUILD_DIR/CodexGlassTheme-x86_64" \
  -output "$APP/Contents/MacOS/CodexGlassTheme"
chmod 755 "$APP/Contents/MacOS/CodexGlassTheme"

echo "Generating AppIcon.icns..."
xcrun swift "$ROOT/scripts/generate-icon.swift" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$ICNS"

cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Resources/theme.css" "$APP/Contents/Resources/theme.css"
cp "$ROOT/Resources/white-dragon.jpg" "$APP/Contents/Resources/white-dragon.jpg"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
cp "$ROOT/ASSETS-LICENSE.md" "$APP/Contents/Resources/ASSETS-LICENSE.md"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
  <key>CFBundleDisplayName</key><string>CodexGlassTheme</string>
  <key>CFBundleExecutable</key><string>CodexGlassTheme</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>io.github.aling-lab.codex-glass-theme</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>CodexGlassTheme</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

plutil -lint "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
lipo -info "$APP/Contents/MacOS/CodexGlassTheme"
echo "Built: $APP"
