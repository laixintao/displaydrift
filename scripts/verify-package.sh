#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dir="${ARTIFACT_DIR:-dist/releases}"
tag="${RELEASE_TAG:?Missing RELEASE_TAG}"
version="${tag#v}"
stem="DisplayDrift-$version-macos-universal"
stage=$(mktemp -d)
mount="$stage/disk"
mounted=false
cleanup() {
    if "$mounted"; then hdiutil detach -quiet "$mount"; fi
    rm -rf "$stage"
}
trap cleanup EXIT
mkdir "$mount" "$stage/zip"
hdiutil verify "$dir/$stem.dmg"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$dir/$stem.dmg"
mounted=true
ditto -x -k "$dir/$stem.zip" "$stage/zip"
for folder in "$stage/zip" "$mount"; do
    app="$folder/DisplayDrift.app"
    plist="$app/Contents/Info.plist"
    codesign --verify --deep --strict "$app"
    test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist")" = "$version"
    test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$plist")" = local.second-monitor.DisplayDrift
    test -s "$app/Contents/Resources/DisplayDrift.icns"
    test -s "$app/Contents/Resources/Protection.metal"
    case "$(lipo -archs "$app/Contents/MacOS/DisplayDrift")" in
        "arm64 x86_64"|"x86_64 arm64") ;;
        *) echo "Expected arm64 and x86_64 in $app" >&2; exit 1 ;;
    esac
done
diff -qr "$mount/DisplayDrift.app/Contents" "$stage/zip/DisplayDrift.app/Contents"
cd "$dir"
if test -f SHA256SUMS; then shasum -a 256 -c SHA256SUMS; fi
shasum -a 256 "$stem.dmg" "$stem.zip" > SHA256SUMS
