#!/bin/bash
# Builds build/MonitorVolume.app (menu bar app, no Dock icon). Ad-hoc signed, local only.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/MonitorVolume.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O -swift-version 5 -parse-as-library \
  -target arm64-apple-macos14.0 \
  Sources/*.swift \
  -o "$APP/Contents/MacOS/MonitorVolume"

cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"

echo "Built $APP"
echo "Run:     open $APP"
echo "Install: cp -R $APP /Applications/"
