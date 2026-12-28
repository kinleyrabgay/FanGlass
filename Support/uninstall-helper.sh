#!/bin/sh
# Run as root. Stopping the helper hands the fans back to macOS first.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
LABEL=com.fanglass.helper
launchctl bootout system/$LABEL 2>/dev/null
rm -f "/Library/LaunchDaemons/$LABEL.plist" "/Library/PrivilegedHelperTools/$LABEL"
