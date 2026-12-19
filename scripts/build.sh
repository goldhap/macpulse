#!/bin/bash
# Build MacPulse.app (universal Intel + Apple Silicon, ad-hoc signed, personal use).
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> Building release (arm64 + x86_64)…"
swift build -c release --arch arm64 --arch x86_64

BIN=".build/apple/Products/Release/MacPulse"
APP="dist/MacPulse.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MacPulse"
cp Resources/Info.plist "$APP/Contents/Info.plist"

echo "==> Ad-hoc signing…"
codesign --force --deep --sign - "$APP"
codesign --verify --verbose "$APP" || true

echo "==> Done: $APP"
echo "Run:  open $APP"
echo "Test: swift test"
