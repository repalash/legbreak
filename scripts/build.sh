#!/bin/bash
# Builds Legbreak.app (Apple Silicon + Intel) into ./build. Needs Xcode or its Command Line Tools.
#   scripts/build.sh            # universal release build
#   scripts/build.sh --native   # only this Mac's architecture (faster, for development)
#   VERSION=1.2.0 scripts/build.sh
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}"
VERSION="${VERSION:-1.1.0}"
BUILD="${BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
APP="build/Legbreak.app"

archs=(arm64 x86_64)
[ "${1:-}" = "--native" ] && archs=("$(uname -m)")

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

bins=()
for arch in "${archs[@]}"; do
  flags=(-c release --product Legbreak --triple "$arch-apple-macosx14.0")
  swift build "${flags[@]}"
  # Copy it out: some SwiftPM versions use the same folder for every architecture
  cp "$(swift build "${flags[@]}" --show-bin-path)/Legbreak" "build/Legbreak-$arch"
  bins+=("build/Legbreak-$arch")
done
lipo -create "${bins[@]}" -output "$APP/Contents/MacOS/Legbreak"
rm "${bins[@]}"

sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/Assets.car "$APP/Contents/Resources/"
codesign --force --options runtime --sign - "$APP"
echo "Built $APP ($VERSION, build $BUILD, ${archs[*]})"
