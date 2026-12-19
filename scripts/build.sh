#!/bin/bash
# Build MacPulse.app (universal Intel + Apple Silicon, ad-hoc signed, personal use).
# Embeds the fan helper daemon + launchd plist + install/uninstall scripts;
# the helper is only installed to /Library after the user's admin approval
# in the system dialog (Sensors & Fans -> Install Fan Helper).
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> Building release (arm64 + x86_64)..."
swift build -c release --arch arm64 --arch x86_64

BIN=".build/apple/Products/Release/MacPulse"
HELPER=".build/apple/Products/Release/MacPulseFanHelper"
APP="dist/MacPulse.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" \
         "$APP/Contents/Library/PrivilegedHelperTools" \
         "$APP/Contents/Library/LaunchDaemons"
cp "$BIN" "$APP/Contents/MacOS/MacPulse"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$HELPER" "$APP/Contents/Library/PrivilegedHelperTools/com.prem.macpulse.fanhelper"
cp Resources/com.prem.macpulse.fanhelper.plist \
   "$APP/Contents/Library/LaunchDaemons/com.prem.macpulse.fanhelper.plist"
cp Resources/install-fan-helper.sh Resources/uninstall-fan-helper.sh \
   "$APP/Contents/Resources/"
chmod +x "$APP/Contents/Resources/install-fan-helper.sh" \
         "$APP/Contents/Resources/uninstall-fan-helper.sh"

echo "==> Ad-hoc signing (helper first, then app)..."
codesign --force --sign - --identifier com.prem.macpulse.fanhelper \
  "$APP/Contents/Library/PrivilegedHelperTools/com.prem.macpulse.fanhelper"
codesign --force --sign - --identifier com.prem.macpulse "$APP"
codesign --verify --verbose "$APP" || true

echo "==> Done: $APP"
echo "Run:  open $APP"
echo "Test: swift test"
