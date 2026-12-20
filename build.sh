#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP="AppLocker.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/AppLocker" "$APP/Contents/MacOS/AppLocker"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppLocker.icns "$APP/Contents/Resources/AppLocker.icns"
codesign --force --sign - "$APP"
echo "Built: $(pwd)/$APP"
