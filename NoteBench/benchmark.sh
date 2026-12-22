#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $(uname -s) != Darwin ]]; then
  echo "AppKit requires macOS. Run this script from Terminal on your Mac." >&2
  exit 1
fi
if ! xcrun --find swiftc >/dev/null 2>&1 || ! command -v python3 >/dev/null; then
  echo "Install Apple Command Line Tools (xcode-select --install) and Python 3.9+." >&2
  exit 1
fi
case "${1:-}" in
  --help|-h|search) exec python3 run.py "$@" ;;
  cold|warm|idle|typing|quick|full|demo|build|"") ;;
  *) exec python3 run.py "$@" ;;
esac
if [[ ${1:-} != cold ]]; then
  mkdir -p build
  for variant in Window Editor; do
    echo "Compiling $variant (release)"
    xcrun swiftc -swift-version 5 -O -whole-module-optimization -D "$variant" \
      -import-objc-header Sources/Footprint.h Sources/main.swift -o "build/$variant"
  done
  xcrun swiftc --version > build/compiler.txt
  [[ ${1:-} != build ]] || exit 0
fi
exec python3 run.py "$@"
