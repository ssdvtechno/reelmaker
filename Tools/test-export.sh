#!/bin/zsh
# Builds the headless export checker from the app's non-UI sources and runs it.
# Usage: Tools/test-export.sh [work-dir]
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="${1:-${TMPDIR:-/tmp}/ReelMakerTest}"
BIN="$WORK/ExportCheck"
mkdir -p "$WORK"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
  ReelMaker/Model/*.swift ReelMaker/Waveform/*.swift ReelMaker/Rendering/*.swift ReelMaker/Export/*.swift \
  Tools/ExportCheck/main.swift -o "$BIN"

"$BIN" "$WORK"
