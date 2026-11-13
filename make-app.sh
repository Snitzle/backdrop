#!/bin/bash
# Builds build/Backdrop.app (menu bar only, ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP=build/Backdrop.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Backdrop "$APP/Contents/MacOS/Backdrop"

cat >"$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>        <string>local.backdrop</string>
    <key>CFBundleName</key>              <string>Backdrop</string>
    <key>CFBundleDisplayName</key>       <string>Backdrop</string>
    <key>CFBundleExecutable</key>        <string>Backdrop</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key>           <string>1</string>
    <key>LSMinimumSystemVersion</key>    <string>14.0</string>
    <key>LSUIElement</key>               <true/>
    <key>NSHighResolutionCapable</key>   <true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $APP"
