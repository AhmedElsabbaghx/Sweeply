#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
mkdir -p .build/checks
swiftc Sources/Sweeply/Core/AppLanguage.swift -sdk "$SDKROOT" -module-cache-path "$PWD/.build/check-module-cache" \
  Sources/Sweeply/Core/HostsComparison.swift Tests/HostsComparisonChecks/main.swift \
  -o .build/checks/hosts-comparison-checks
.build/checks/hosts-comparison-checks
