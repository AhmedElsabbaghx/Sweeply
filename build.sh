#!/bin/zsh
# Builds Sweeply.app into ./build (release, ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")"

# The macOS 27 SDK in Command Line Tools needs SwiftUI macro plugins that only ship with full Xcode,
# so build against the newest SDK that works without them unless SDKROOT is already set.
if [[ -z "${SDKROOT:-}" ]] && ! xcodebuild -version >/dev/null 2>&1; then
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk; do
    [[ -d $sdk ]] && export SDKROOT=$sdk && break
  done
fi

swift build -c release "$@"
BIN=$(swift build -c release --show-bin-path "$@")/Sweeply

# Worktree validation can keep an archive without a duplicate application entry.
APP=build/Sweeply.app
if [[ "${SWEEPLY_BUILD_ARCHIVE:-0}" == "1" ]]; then
  APP=build/Sweeply.bundle
fi
rm -rf $APP
mkdir -p $APP/Contents/{MacOS,Resources}
cp "$BIN" $APP/Contents/MacOS/Sweeply
cp Resources/Info.plist $APP/Contents/Info.plist
cp "${BIN:h}/SweeplyFanHelper" $APP/Contents/Resources/SweeplyFanHelper

# Product copy for retained scan/journal messages and localized macOS permission descriptions.
cp Resources/AppTranslations.plist $APP/Contents/Resources/
for language in ar en; do
  mkdir -p "$APP/Contents/Resources/$language.lproj"
  cp "Resources/$language.lproj/InfoPlist.strings" "$APP/Contents/Resources/$language.lproj/"
done

# App icon
ICONSET=build/Sweeply.iconset
if [[ ! -f build/AppIcon.icns ]]; then
  rm -rf $ICONSET && mkdir -p $ICONSET
  swift Scripts/make_icon.swift build/icon_1024.png
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon_1024.png --out $ICONSET/icon_${s}x${s}.png >/dev/null
    sips -z $((s*2)) $((s*2)) build/icon_1024.png --out $ICONSET/icon_${s}x${s}@2x.png >/dev/null
  done
  iconutil -c icns $ICONSET -o build/AppIcon.icns
fi
cp build/AppIcon.icns $APP/Contents/Resources/AppIcon.icns

codesign --force --deep --sign - $APP
echo "✅ $PWD/$APP"
