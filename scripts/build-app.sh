#!/bin/sh
# Builds build/SessionBar.app: a release binary in a minimal, ad-hoc signed app bundle.
set -eu
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.1.0}"
APP=build/SessionBar.app

swift build -c release --product SessionBar
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/SessionBar" "$APP/Contents/MacOS/SessionBar"

cat >"$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dev.sessionbar.SessionBar</string>
  <key>CFBundleName</key><string>SessionBar</string>
  <key>CFBundleDisplayName</key><string>SessionBar</string>
  <key>CFBundleExecutable</key><string>SessionBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>SessionBar brings forward the iTerm2 tab of the session you click.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null
echo "built $APP"
