#!/bin/bash
# Builds build/Underplay.app (menu bar only, ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP=build/Underplay.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Underplay "$APP/Contents/MacOS/Underplay"

cat >"$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>        <string>local.underplay</string>
    <key>CFBundleName</key>              <string>Underplay</string>
    <key>CFBundleDisplayName</key>       <string>Underplay</string>
    <key>CFBundleExecutable</key>        <string>Underplay</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key>           <string>1</string>
    <key>LSMinimumSystemVersion</key>    <string>14.0</string>
    <key>LSUIElement</key>               <true/>
    <key>NSHighResolutionCapable</key>   <true/>
</dict>
</plist>
PLIST

# System wallpaper extension: lets macOS draw Underplay's videos on the desktop and lock screen.
# It builds against Apple's private WallpaperExtensionKit/WallpaperTypes frameworks using the
# hand-written interfaces in Extensions/UnderplayWallpaper/PrivateSDK. Link stubs (.tbd) are
# generated from the frameworks installed on this Mac, so they match the running macOS.
STUBS=build/stubs
for fw in WallpaperExtensionKit WallpaperTypes; do
  dir="$STUBS/$fw.framework"
  mkdir -p "$dir"
  {
    echo '--- !tapi-tbd'
    echo 'tbd-version: 4'
    echo 'targets: [ arm64-macos, arm64e-macos ]'
    echo "install-name: '/System/Library/PrivateFrameworks/$fw.framework/Versions/A/$fw'"
    echo 'exports:'
    echo '  - targets: [ arm64-macos, arm64e-macos ]'
    echo '    symbols: ['
    dyld_info -exports "/System/Library/PrivateFrameworks/$fw.framework/$fw" \
      | awk '$1 ~ /^0x/ && $2 != "" { printf "      \x27%s\x27,\n", $2 }' | sed '$ s/,$//'
    echo '    ]'
    echo '...'
  } > "$dir/$fw.tbd"
done

EXT="$APP/Contents/Extensions/UnderplayWallpaper.appex"
mkdir -p "$EXT/Contents/MacOS"
cp Extensions/UnderplayWallpaper/Info.plist "$EXT/Contents/Info.plist"
xcrun swiftc -O -parse-as-library -target arm64-apple-macos26 \
  -I Extensions/UnderplayWallpaper/PrivateSDK -F "$STUBS" \
  -framework WallpaperExtensionKit -framework WallpaperTypes \
  -framework ExtensionFoundation -framework AVFoundation -framework AppKit \
  -module-cache-path build/module-cache \
  -Xlinker -e -Xlinker _NSExtensionMain \
  Extensions/UnderplayWallpaper/main.swift Extensions/UnderplayWallpaper/SteadyVideoWallpaper.swift \
  -o "$EXT/Contents/MacOS/UnderplayWallpaper"
# ^ Entry point NSExtensionMain, as Xcode sets for extension targets (and as Apple's own
#   wallpaper extensions use): it reads the host's launch arguments, then runs the @main type.
#   Starting at a plain `main` crashes in ExtensionFoundation before the extension is set up.

# Sign inside-out: the extension (sandboxed, as ExtensionKit requires), then the app.
codesign --force --sign - --entitlements Extensions/UnderplayWallpaper/UnderplayWallpaper.entitlements "$EXT"
codesign --force --sign - "$APP"
echo "Built $APP"
