#!/bin/zsh
# Browser cache pane presentation rules. No filesystem fixtures and no moves.
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
sources=(${(f)"$(sed -n 's/^ *\(Sources\/Sweeply\/Core\/.*\) \\$/\1/p' test.sh | tr ' ' '\n')"})
swiftc Sources/Sweeply/Core/AppLanguage.swift -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" $sources Sources/Sweeply/Views/BrowserCachePresentation.swift Tests/BrowserCachePresentationChecks/main.swift -o .build/checks/browser-review-ui-checks
.build/checks/browser-review-ui-checks
