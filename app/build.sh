#!/bin/sh
# Builds build/AVO BOP.app with swiftc (Command Line Tools only: SwiftPM is broken here). Does not install.
# Usage: sh app/build.sh [--debug]
set -e
APP_SRC="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$APP_SRC/.." && pwd)"
. "$APP_SRC/sdk.sh"
OPT="-O"
[ "$1" = "--debug" ] && OPT="-Onone -g"
echo "using SDK $SDK"

mkdir -p "$ROOT/build"
BIN="$ROOT/build/avobop-app"
swiftc $OPT $SWIFT_FLAGS -module-name AVOBOP \
  -framework AppKit -framework SwiftUI -framework CoreMIDI -framework AVFoundation -framework AudioToolbox \
  $(find "$APP_SRC/Sources" -name '*.swift' | sort) -o "$BIN"

APP="$ROOT/build/AVO BOP.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AVO BOP"
cp "$APP_SRC/Resources/Info.plist" "$APP/Contents/Info.plist"
# the parameter databases are the shared contract (docs/MAPPING.md), copied as they are
cp "$ROOT/shared/params/rytm_params.json" "$ROOT/shared/params/dthing_params.json" "$APP/Contents/Resources/"
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --deep --sign "${SIGN_IDENTITY:--}" --identifier com.avocado.avobop "$APP"
echo "built $APP"
