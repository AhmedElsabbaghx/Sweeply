#!/bin/zsh
# Explicit opt-in endurance run; never part of the quick regression suite.
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# -ne 3 ]]; then
  echo "usage: zsh test-longrun.sh owned-fixture-manifest output-directory seconds" >&2
  exit 2
fi
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
sources=(${(f)"$(sed -n 's/^ *\(Sources\/Sweeply\/Core\/.*\) \\$/\1/p' test.sh | tr ' ' '\n')"})
swiftc Sources/Sweeply/Core/AppLanguage.swift -O -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" $sources Tests/LongRunAcceptance/main.swift -o .build/checks/longrun-acceptance
owned_root=$(python3 -c 'import json,sys;from pathlib import Path;m=json.load(open(sys.argv[1]));r=Path(m["home"])/"Documents";assert m["workload"]["count"]==12000 and len(list((r/"Load").glob("unique-*.dat")))==12000;print(r)' "$1")
.build/checks/longrun-acceptance "$owned_root" "$2" "$3"
