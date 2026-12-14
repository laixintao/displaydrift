#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="dist/DisplayDrift.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/module-cache
archs=("$(uname -m)")
case "${1:-}" in
    --universal) archs=(arm64 x86_64) ;;
    "") ;;
    *) echo "Usage: $0 [--universal]" >&2; exit 2 ;;
esac
slices=()
for arch in "${archs[@]}"; do
    slice=".build/DisplayDrift-$arch"
    swiftc -swift-version 5 -O -target "$arch-apple-macos14.2" -module-cache-path .build/module-cache \
        Sources/*.swift -o "$slice"
    slices+=("$slice")
done
lipo -create "${slices[@]}" -output .build/DisplayDrift
mv -f .build/DisplayDrift "$app/Contents/MacOS/DisplayDrift"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/Protection.metal Resources/DisplayDrift.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
