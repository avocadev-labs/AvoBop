#!/bin/sh
# Builds and runs the AVO BOP app's tests (plain swiftc, no XCTest): shared/fixtures/mapping.json through the Swift
# engine, preset validation, BopPad SysEx, the mapping list. Prints failures and one summary line per suite.
set -e
APP="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$APP/.." && pwd)"
. "$APP/sdk.sh"
mkdir -p "$ROOT/build"
# the UI and App folders are left out (no window); of MIDI only the UMP packing, which opens no ports
swiftc -Onone $SWIFT_FLAGS -module-name AvoBopTests \
  $(find "$APP/Sources/Model" "$APP/Sources/Engine" "$APP/Sources/BopPad" "$APP/Sources/Mapping" "$APP/tests" -name '*.swift' | sort) \
  "$APP/Sources/MIDI/UMP.swift" \
  -o "$ROOT/build/avobop-app-tests"
"$ROOT/build/avobop-app-tests" "$ROOT"
