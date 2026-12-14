#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/module-cache
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.2" -module-cache-path .build/module-cache \
    Sources/Canvas.swift Sources/WindowCapture.swift Tests/RenderCheck.swift -o .build/render-check
.build/render-check "$@"
