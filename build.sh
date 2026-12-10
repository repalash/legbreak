#!/bin/bash
# Builds QuickClip.app (Apple Silicon + Intel) into ./build. Needs Xcode or its Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/QuickClip.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for arch in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 -parse-as-library \
    -target "$arch-apple-macos14.0" \
    -framework AVKit Sources/*.swift -o "build/QuickClip-$arch"
done
lipo -create build/QuickClip-arm64 build/QuickClip-x86_64 -output "$APP/Contents/MacOS/QuickClip"
rm build/QuickClip-arm64 build/QuickClip-x86_64

cp Info.plist "$APP/Contents/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Built $APP"
