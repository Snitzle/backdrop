#!/bin/bash
# Runs the wallpaper extension's player through three locks and unlocks, without locking the Mac.
# Run ./make-app.sh first: it generates the link stubs.
set -euo pipefail
video="${1:?usage: ./test-lock-cycle.sh /path/to/video.mp4 [steady|original]}"
cd "$(dirname "$0")"
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
xcrun swiftc -O -parse-as-library -target arm64-apple-macos26 \
  -I Extensions/UnderplayWallpaper/PrivateSDK -F build/stubs \
  -framework WallpaperExtensionKit -framework WallpaperTypes -framework AppKit \
  -module-cache-path build/module-cache \
  Extensions/UnderplayWallpaper/SteadyVideoWallpaper.swift Extensions/LockCycleTest/main.swift \
  -o "$OUT/lock-cycle-test"
"$OUT/lock-cycle-test" "${2:-steady}" "$video"
