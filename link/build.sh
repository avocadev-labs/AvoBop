#!/bin/sh
# Builds AVO BOP Link and its test stand-in into build/: avobop-link (the helper) and boppad-sim (link/tests/e2e.js).
# Command Line Tools only: swiftc directly (SwiftPM is broken here); MacOSX26.5.sdk when present, else the default SDK.
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
[ -d "$SDK" ] || SDK="$(xcrun --sdk macosx --show-sdk-path)"
mkdir -p "$ROOT/build"
swiftc -O -sdk "$SDK" -parse-as-library -warnings-as-errors "$ROOT/link/main.swift" -o "$ROOT/build/avobop-link"
swiftc -O -sdk "$SDK" -parse-as-library "$ROOT/link/tests/boppad_sim.swift" -o "$ROOT/build/boppad-sim"
echo "built -> build/avobop-link, build/boppad-sim"
