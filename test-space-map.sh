#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
swiftc -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  Sources/Sweeply/Views/SpaceTreemapLayout.swift Tests/SpaceMapChecks/main.swift -o .build/checks/space-map-checks
.build/checks/space-map-checks

# test.sh runs this script, so the space engine checks stay in the standard validation path.
zsh test-space-engine.sh
