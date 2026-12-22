#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != Darwin ]]; then echo 'Run on macOS with Apple Command Line Tools.' >&2; exit 1; fi
export MACOSX_DEPLOYMENT_TARGET=13.0
app="$PWD/build/Everyday.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
xcrun swiftc -O -whole-module-optimization -swift-version 5 Sources/*.swift -o "$app/Contents/MacOS/Everyday"
codesign --force --sign - "$app"
if [[ ${1:-} == test ]]; then
  xcrun swiftc -swift-version 5 Sources/Notes.swift Sources/History.swift Tests/Store.swift -o build/store-tests
  build/store-tests
  "$app/Contents/MacOS/Everyday" --smoke-test
elif [[ ${1:-} != build ]]; then
  open "$app"
fi
