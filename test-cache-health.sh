#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
swiftc Sources/Sweeply/Core/AppLanguage.swift -parse-as-library -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  Sources/Sweeply/Core/BackgroundCacheSizer.swift Sources/Sweeply/Core/HealthRules.swift Sources/Sweeply/Core/CacheHealthRefresh.swift \
  Tests/CacheHealthChecks/main.swift -o .build/checks/cache-health-checks
.build/checks/cache-health-checks
