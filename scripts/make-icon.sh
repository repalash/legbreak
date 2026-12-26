#!/bin/bash
# Makes the built icon files from the layers that scripts/make-icon.py writes. Needs Xcode 26 or later.
#   Resources/Assets.car    the Liquid Glass icon, for macOS 26 and later
#   Resources/AppIcon.icns  the same icon drawn flat, for macOS 14 and 15
#   docs/icon.png           for the README
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd /   # actool keeps a helper running, which breaks later if the folder it started in is gone
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
xcrun actool "$root/Resources/AppIcon.icon" --compile "$out" --app-icon AppIcon --platform macosx \
  --minimum-deployment-target 14.0 --output-partial-info-plist "$out/info.plist" --errors --warnings
[ -s "$out/Assets.car" ] && [ -s "$out/AppIcon.icns" ]
cp "$out/Assets.car" "$out/AppIcon.icns" "$root/Resources/"
"$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" "$root/Resources/AppIcon.icon" --export-image \
  --output-file "$root/docs/icon.png" --platform macOS --rendition Default --width 512 --height 512 --scale 1 >/dev/null
echo "Wrote Resources/Assets.car, Resources/AppIcon.icns and docs/icon.png"
