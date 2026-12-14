#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/DisplayDrift.app
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
stem="DisplayDrift-$version-macos-universal"
out=dist/releases
mkdir -p "$out"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/DisplayDrift.app"
ditto -c -k --keepParent "$stage/DisplayDrift.app" "$out/$stem.zip"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -format UDZO -fs HFS+ -volname DisplayDrift -srcfolder "$stage" "$out/$stem.dmg"
RELEASE_TAG="v$version" ARTIFACT_DIR="$out" ./scripts/verify-package.sh
