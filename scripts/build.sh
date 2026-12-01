#!/bin/bash
# Baut "RigLab Sync.app" (Universal: Apple Silicon + Intel) und packt sie als ZIP.
# Benötigt: macOS mit Xcode oder den Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-1.0.0}"
APP="build/RigLab Sync.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for ARCH in arm64 x86_64; do
  swiftc -O -parse-as-library \
    -target "$ARCH-apple-macos13.0" \
    -o "build/RigLabSync-$ARCH" \
    Sources/*.swift
done
lipo -create -output "$APP/Contents/MacOS/RigLabSync" build/RigLabSync-arm64 build/RigLabSync-x86_64

sed "s/__VERSION__/$VERSION/g" Resources/Info.plist > "$APP/Contents/Info.plist"

# Icon
ICONSET=build/AppIcon.iconset
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/AppIcon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d Resources/AppIcon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signieren (nötig auf Apple Silicon)
codesign --force --deep --sign - "$APP"

ditto -c -k --keepParent "$APP" "build/RigLab-Sync-$VERSION.zip"
echo "Fertig: build/RigLab-Sync-$VERSION.zip"
