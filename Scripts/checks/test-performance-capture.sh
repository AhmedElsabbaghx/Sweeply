#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/../.."
source Scripts/sdk.sh
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
sources=(${(f)"$(sed -n 's/^ *\(Sources\/Sweeply\/Core\/.*\) \\$/\1/p' test.sh | tr ' ' '\n')"})
swiftc Sources/Sweeply/Core/AppLanguage.swift -parse-as-library -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" $sources Tests/PerformanceCaptureChecks/main.swift -o .build/checks/performance-capture-checks
.build/checks/performance-capture-checks
