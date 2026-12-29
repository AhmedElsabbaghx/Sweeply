#!/bin/zsh
# Builds a release zip into output/. Signed locally, not notarized.
set -euo pipefail
cd "$(dirname "$0")/.."
SWEEPLY_BUILD_ARCHIVE=1 zsh build.sh "$@"
version=$(plutil -extract CFBundleShortVersionString raw build/Sweeply.bundle/Contents/Info.plist)
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto build/Sweeply.bundle "$stage/Sweeply.app"
# Debug entries name the folders of the Mac that built the app. A download does not need them.
strip -S "$stage/Sweeply.app/Contents/MacOS/Sweeply" "$stage/Sweeply.app/Contents/Resources/SweeplyFanHelper" 2>/dev/null
codesign --force --deep --sign - "$stage/Sweeply.app"
codesign --verify --deep --strict "$stage/Sweeply.app"
mkdir -p output
zip="output/Sweeply-$version-AppleSilicon.zip"
rm -f "$zip"
ditto -c -k --keepParent "$stage/Sweeply.app" "$zip"
echo "✅ $PWD/$zip"
