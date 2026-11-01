#!/bin/zsh
# Read-only observations; pass an owned synthetic home, not production data.
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# != 1 ]]; then
  print -u2 'Usage: zsh benchmark-browser-io.sh /absolute/path/to/owned-fixture-home'
  exit 64
fi
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
sources=(${(f)"$(sed -n 's/^ *\(Sources\/Sweeply\/Core\/.*\) \\$/\1/p' test.sh | tr ' ' '\n')"})
swiftc -O -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" $sources Tests/BrowserIOBenchmark/main.swift -o .build/checks/browser-io-benchmark
.build/checks/browser-io-benchmark "$1"
