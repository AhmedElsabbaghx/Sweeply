#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
mkdir -p .build/checks
swiftc -sdk "$SDKROOT" -module-cache-path "$PWD/.build/check-module-cache" \
  Sources/Sweeply/Core/AppLanguage.swift Tests/AppLanguageChecks/main.swift -o .build/checks/app-language-checks
.build/checks/app-language-checks
