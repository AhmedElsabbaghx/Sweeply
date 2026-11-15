#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
swiftc Sources/Sweeply/Core/AppLanguage.swift -parse-as-library -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
 Sources/Sweeply/Core/RunawayProcesses.swift Sources/Sweeply/Core/PerformanceProcesses.swift Sources/Sweeply/Core/HealthRules.swift \
 Sources/Sweeply/Core/SystemMonitor.swift Sources/Sweeply/Core/ManualProcessControl.swift \
 Tests/ManualProcessChecks/Environment.swift Tests/ManualProcessChecks/main.swift -o .build/checks/manual-process-checks
.build/checks/manual-process-checks
