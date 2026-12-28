#!/bin/sh
# Builds FanGlass.app and installs it in ~/Applications (or $INSTALL_DIR).
set -eu
cd "$(dirname "$0")"
swift build -c release
BIN=$(swift build -c release --show-bin-path)
APP=.build/FanGlass.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/FanGlass" "$BIN/fanglassd" "$APP/Contents/MacOS/"
cp Support/Info.plist "$APP/Contents/"
cp Support/install-helper.sh Support/uninstall-helper.sh "$APP/Contents/Resources/"
if [ ! -f .build/AppIcon.icns ]; then
  swift Support/make-icon.swift .build/AppIcon.iconset
  iconutil -c icns .build/AppIcon.iconset -o .build/AppIcon.icns
fi
cp .build/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP/Contents/MacOS/fanglassd"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
DIR="${INSTALL_DIR:-$HOME/Applications}"
DEST="$DIR/FanGlass.app"
mkdir -p "$DIR"
rm -rf "$DEST"
ditto "$APP" "$DEST"
echo "Installed $DEST"
echo "If FanGlass is already running, quit it from its menu bar panel and open it again."
