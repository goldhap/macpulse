#!/bin/bash
# Removes the MacPulse fan helper daemon. Run as root via the system admin
# dialog from the MacPulse app. Fans are returned to automatic by the
# helper's SIGTERM handler when launchd stops it.
set -euo pipefail
launchctl bootout system/com.prem.macpulse.fanhelper 2>/dev/null || true
rm -f /Library/PrivilegedHelperTools/com.prem.macpulse.fanhelper
rm -f /Library/LaunchDaemons/com.prem.macpulse.fanhelper.plist
echo "MacPulse fan helper removed"
