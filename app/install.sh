#!/bin/bash
# builds Hub.app on this mac, puts it in /Applications and opens it.
# usage: ./install.sh [address of your server]
# needs apple's command line tools only, not xcode. safe to run again after an update.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcode-select -p >/dev/null 2>&1; then
  echo "apple's command line tools are missing. a window opens now: click install, then run this again."
  xcode-select --install || true
  exit 1
fi

APP="$(mktemp -d)/Hub.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
echo "building..."
xcrun swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos15.0" Sources/*.swift -o "$APP/Contents/MacOS/Hub"
cp Info.plist "$APP/Contents/Info.plist"
cp Hub.icns "$APP/Contents/Resources/Hub.icns"
xattr -cr "$APP"
codesign --force --sign - "$APP"

OLD="$(defaults read /Applications/Hub.app/Contents/Info CFBundleIdentifier 2>/dev/null || true)"
if [ -e /Applications/Hub.app ] && [ "$OLD" != "com.dogukanurker.hub" ]; then
  echo "another app named Hub is already in /Applications ($OLD). stopped, nothing was changed."
  exit 1
fi
osascript -e 'quit app id "com.dogukanurker.hub"' >/dev/null 2>&1 || true
pkill -x Hub 2>/dev/null || true
sleep 1
rm -rf /Applications/Hub.app
ditto "$APP" /Applications/Hub.app
if [ -n "${1:-}" ]; then defaults write com.dogukanurker.hub address "$1"; fi
open /Applications/Hub.app
echo "done: hub is in your menu bar."
