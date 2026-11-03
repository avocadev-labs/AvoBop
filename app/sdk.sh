# Sourced by build.sh and test.sh: picks the SDK and the shared compiler flags.
# The macOS 27 SDK turns SwiftUI property wrappers into macros that need Xcode's plugin, so 26.x is preferred.
SDK_DIR=/Library/Developer/CommandLineTools/SDKs
SDK="${SDKROOT:-}"
if [ -z "$SDK" ]; then
  for candidate in MacOSX26.5.sdk MacOSX26.sdk MacOSX15.2.sdk MacOSX.sdk; do
    if [ -d "$SDK_DIR/$candidate" ]; then SDK="$SDK_DIR/$candidate"; break; fi
  done
fi
[ -n "$SDK" ] || SDK="$(xcrun --sdk macosx --show-sdk-path)"   # Xcode-only machines (CI)
SWIFT_FLAGS="-swift-version 5 -sdk $SDK -target arm64-apple-macos14.0 -warnings-as-errors"
