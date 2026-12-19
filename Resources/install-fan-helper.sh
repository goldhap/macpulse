#!/bin/bash
# Installs the MacPulse fan helper as a launchd daemon. Run as root via the
# system admin dialog (osascript "with administrator privileges") from the
# MacPulse app — never directly with a password typed in chat.
# $1 = path to MacPulse.app/Contents
set -euo pipefail
CONTENTS="$1"
HELPER_SRC="$CONTENTS/Library/PrivilegedHelperTools/com.prem.macpulse.fanhelper"
PLIST_SRC="$CONTENTS/Library/LaunchDaemons/com.prem.macpulse.fanhelper.plist"
HELPER_DST="/Library/PrivilegedHelperTools/com.prem.macpulse.fanhelper"
PLIST_DST="/Library/LaunchDaemons/com.prem.macpulse.fanhelper.plist"

[ -f "$HELPER_SRC" ] && [ -f "$PLIST_SRC" ] || { echo "helper files missing in app bundle" >&2; exit 1; }

mkdir -p /Library/PrivilegedHelperTools
launchctl bootout system/com.prem.macpulse.fanhelper 2>/dev/null || true
cp "$HELPER_SRC" "$HELPER_DST"
chown root:wheel "$HELPER_DST"
chmod 755 "$HELPER_DST"
cp "$PLIST_SRC" "$PLIST_DST"
chown root:wheel "$PLIST_DST"
chmod 644 "$PLIST_DST"
launchctl bootstrap system "$PLIST_DST"
launchctl kickstart -k system/com.prem.macpulse.fanhelper
echo "MacPulse fan helper installed"
