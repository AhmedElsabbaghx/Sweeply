#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
sources=(${(f)"$(sed -n 's/^ *\(Sources\/Sweeply\/Core\/.*\) \\$/\1/p' test.sh | tr ' ' '\n')"})
swiftc -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" $sources Tests/AdminTrashNative/main.swift -o .build/checks/admin-trash-native
# Build only. Running this harness may display an administrator prompt: ask the user first.

# Package a distinct QA identity so system authentication can identify the requesting app.
qa_app="$PWD/.build/SweeplyAdminQA.app"
mkdir -p "$qa_app/Contents/MacOS"
cp .build/checks/admin-trash-native "$qa_app/Contents/MacOS/SweeplyAdminQA"
python3 - <<'PYTHON'
from pathlib import Path
import plistlib
app=Path('.build/SweeplyAdminQA.app')
(app/'Contents/Info.plist').write_bytes(plistlib.dumps({
 'CFBundleIdentifier':'app.sweeply.admintransfer.qa', 'CFBundleName':'Sweeply Admin QA',
 'CFBundleExecutable':'SweeplyAdminQA','CFBundlePackageType':'APPL',
 'LSMinimumSystemVersion':'14.0',
 'NSAppleEventsUsageDescription':'Owned fixture-only administrator transfer trial.'}))
PYTHON
codesign --force --sign - "$qa_app"
echo "Built only; no fixture ownership/authentication/Trash operation was started."
