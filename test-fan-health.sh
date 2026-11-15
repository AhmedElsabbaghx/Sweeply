#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
swiftc Sources/Sweeply/Core/AppLanguage.swift -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  Sources/FanCore/FanPolicy.swift Sources/Sweeply/Core/HealthRules.swift Sources/Sweeply/Core/LoginLaunch.swift Sources/Sweeply/Core/BatteryInfo.swift \
  Tests/FanHealthChecks/main.swift -o .build/checks/fan-health-checks
.build/checks/fan-health-checks
