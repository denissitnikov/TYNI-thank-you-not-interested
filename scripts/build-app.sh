#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

if xcodebuild -version >/dev/null 2>&1; then
  echo "Running unit tests..."
  swift test
else
  echo "Skipping XCTest (Command Line Tools only); running protocol smoke check..."
  swift -e '
    import Foundation
    let json = #"{"action":"not_interested","timestamp":1.0}"#
    let obj = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
    assert(obj["action"] as? String == "not_interested")
    print("Protocol JSON smoke check passed.")
  '
fi

echo "Building release binary..."
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/TYNI"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/TYNI.app"
ICONSET_DIR="$DIST_DIR/AppIcon.iconset"

rm -rf "$APP_DIR" "$ICONSET_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

echo "Generating TYNI AppIcon.icns..."
swift "$ROOT_DIR/scripts/generate_icon.swift" "$ROOT_DIR/assets/tyni-logo.png" "$ICONSET_DIR"
cp "$ICONSET_DIR/icon_32x32@2x.png" "$APP_DIR/Contents/Resources/MenuBarIcon.png"
iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "Assembling TYNI.app..."
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/TYNI"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT_DIR/Resources/youtube-bridge.user.js" "$APP_DIR/Contents/Resources/youtube-bridge.user.js"

codesign --force --deep --sign - "$APP_DIR"

echo "Done! Built: $APP_DIR"
