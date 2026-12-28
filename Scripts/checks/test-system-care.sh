#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/../.."
source Scripts/sdk.sh
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
sources=(${(f)"$(sed -n 's/^ *\(Sources\/Sweeply\/Core\/.*\) \\$/\1/p' test.sh | tr ' ' '\n')"})
swiftc Sources/Sweeply/Core/AppLanguage.swift -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" $sources Sources/Sweeply/Core/NetworkSpeed.swift Tests/SystemCareChecks/main.swift -o .build/checks/system-care-checks
.build/checks/system-care-checks
