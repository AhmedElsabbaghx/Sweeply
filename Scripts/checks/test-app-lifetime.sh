#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/../.."
source Scripts/sdk.sh
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
swiftc Sources/Sweeply/Core/AppLanguage.swift -parse-as-library -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  Sources/Sweeply/Core/AppLifetime.swift Sources/Sweeply/Core/LoginLaunch.swift \
  Tests/AppLifetimeChecks/main.swift -o .build/checks/app-lifetime-checks
.build/checks/app-lifetime-checks
