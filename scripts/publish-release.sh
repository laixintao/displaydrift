#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tag="${RELEASE_TAG:?Missing RELEASE_TAG}"
dir="${ARTIFACT_DIR:-dist/releases}"
version="${tag#v}"
notes="docs/releases/$tag.md"
if draft=$(gh release view "$tag" --json isDraft --jq '.isDraft' 2>/dev/null); then
    if [[ "$draft" != true ]]; then echo "$tag is already public"; exit 0; fi
    gh release edit "$tag" --notes-file "$notes"
else
    gh release create "$tag" --verify-tag --draft --title "DisplayDrift $version" --notes-file "$notes"
fi
gh release upload "$tag" "$dir/DisplayDrift-$version-macos-universal.dmg" "$dir/DisplayDrift-$version-macos-universal.zip" "$dir/SHA256SUMS" --clobber
gh release edit "$tag" --draft=false --latest
