#!/bin/bash
# Build MacPulse.app (universal Intel + Apple Silicon, ad-hoc signed, personal use).
# Embeds the fan helper daemon + launchd plist + install/uninstall scripts;
# the helper is only installed to /Library after the user's admin approval
# in the system dialog (Fans -> Install Fan Helper).
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> Building release (arm64 + x86_64)..."
swift build -c release --arch arm64 --arch x86_64

BIN=".build/apple/Products/Release/MacPulse"
HELPER=".build/apple/Products/Release/MacPulseFanHelper"
APP="${MACPULSE_APP_DIR:-dist/MacPulse.app}"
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
echo "==> Building app icon (asset catalog + .icns)..."
# Icon PNGs are generated, not committed: regenerate if missing (needs Pillow).
if [ ! -f Resources/AppIcon.iconset/icon_512x512@2x.png ] || [ ! -f Resources/MenuBarIcon.png ]; then
  echo "    icon PNGs missing, generating with scripts/make-icon.py (pip3 install pillow if this fails)"
  python3 scripts/make-icon.py
fi
# actool-compiled catalog is what modern macOS (Tahoe) uses for the Dock
# icon without the legacy grey plate; .icns remains as fallback.
CATALOG="$(mktemp -d)/Assets.xcassets"
mkdir -p "$CATALOG/AppIcon.appiconset"
cp Resources/AppIcon.iconset/*.png "$CATALOG/AppIcon.appiconset/"
cat > "$CATALOG/AppIcon.appiconset/Contents.json" <<'JSON'
{"images":[
{"idiom":"mac","scale":"1x","size":"16x16","filename":"icon_16x16.png"},
{"idiom":"mac","scale":"2x","size":"16x16","filename":"icon_16x16@2x.png"},
{"idiom":"mac","scale":"1x","size":"32x32","filename":"icon_32x32.png"},
{"idiom":"mac","scale":"2x","size":"32x32","filename":"icon_32x32@2x.png"},
{"idiom":"mac","scale":"1x","size":"128x128","filename":"icon_128x128.png"},
{"idiom":"mac","scale":"2x","size":"128x128","filename":"icon_128x128@2x.png"},
{"idiom":"mac","scale":"1x","size":"256x256","filename":"icon_256x256.png"},
{"idiom":"mac","scale":"2x","size":"256x256","filename":"icon_256x256@2x.png"},
{"idiom":"mac","scale":"1x","size":"512x512","filename":"icon_512x512.png"},
{"idiom":"mac","scale":"2x","size":"512x512","filename":"icon_512x512@2x.png"}],
"info":{"author":"xcode","version":1}}
JSON
if ! xcrun actool "$CATALOG" --compile "$APP/Contents/Resources" \
      --platform macosx --minimum-deployment-target 14.0 \
      --app-icon AppIcon --output-partial-info-plist "$(mktemp)" >/dev/null 2>&1; then
  echo "    actool unavailable, falling back to iconutil"
  iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
fi
cp Resources/MenuBarIcon.png "$APP/Contents/Resources/"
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
