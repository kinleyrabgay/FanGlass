#!/bin/sh
# Run as root by the app: install-helper.sh <helper binary> <uid>
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
LABEL=com.fanglass.helper
BIN=/Library/PrivilegedHelperTools/$LABEL
PLIST=/Library/LaunchDaemons/$LABEL.plist
SOURCE=$1
OWNER=$2
case "$OWNER" in ''|*[!0-9]*) echo "bad uid" >&2; exit 1;; esac

launchctl bootout system/$LABEL 2>/dev/null || true
mkdir -p /Library/PrivilegedHelperTools
install -o root -g wheel -m 755 "$SOURCE" "$BIN"
cat > "$PLIST" <<PLIST_END
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array>
    <string>$BIN</string><string>--uid</string><string>$OWNER</string>
  </array>
  <key>MachServices</key><dict><key>$LABEL</key><true/></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ExitTimeOut</key><integer>20</integer>
</dict></plist>
PLIST_END
chown root:wheel "$PLIST"
chmod 644 "$PLIST"

# bootout finishes in the background, so the first attempts may fail.
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if launchctl bootstrap system "$PLIST" 2>/dev/null; then exit 0; fi
  sleep 1
done
echo "launchd did not accept the helper" >&2
exit 1
