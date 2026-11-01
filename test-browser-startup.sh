#!/bin/zsh
# Browser cache and startup item checks. Fixtures only; every move in these checks uses a stand-in mover.
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
sources=(${(f)"$(sed -n 's/^ *\(Sources\/Sweeply\/Core\/.*\) \\$/\1/p' test.sh | tr ' ' '\n')"})
swiftc -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" $sources Sources/Sweeply/Core/BrowserCacheScanner.swift Tests/BrowserCacheChecks/main.swift -o .build/checks/browser-startup-checks
.build/checks/browser-startup-checks
