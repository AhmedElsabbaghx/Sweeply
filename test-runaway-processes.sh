#!/bin/zsh
# Stuck-process detection, allowlist, identity checks, auto-stop gate and the stop log.
# SWEEPLY_RUNAWAY_REAL=1 also stops and relaunches an owned CPU-burning test program (about 30 s).
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
swiftc Sources/Sweeply/Core/AppLanguage.swift -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  Sources/Sweeply/Core/RunawayProcesses.swift Sources/Sweeply/Core/PerformanceProcesses.swift Sources/Sweeply/Core/HealthRules.swift \
  Tests/RunawayProcessChecks/FSStub.swift Tests/RunawayProcessChecks/main.swift -o .build/checks/runaway-process-checks
/usr/bin/clang -o .build/checks/sweeply-burner Tests/RunawayProcessChecks/burner.c
SWEEPLY_RUNAWAY_BURNER="$PWD/.build/checks/sweeply-burner" .build/checks/runaway-process-checks
