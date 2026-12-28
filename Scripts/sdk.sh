# Sourced by the check scripts. The macOS 27 SDK in the Command Line Tools lacks SwiftUI's macro plugins,
# so an installed 26.5 SDK is preferred; otherwise the active toolchain's own SDK is used.
if [[ -z "${SDKROOT:-}" ]]; then
  SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
  [[ -d $SDKROOT ]] || SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
fi
export SDKROOT
