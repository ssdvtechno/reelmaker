#!/bin/zsh
# Regenerates the README demo media: docs/reel.gif and docs/frame.png, plus the demo song,
# cover video and exported reel in the work dir (open those in the app for docs/app.png).
# Usage: Tools/make-docs.sh [work-dir]
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="${1:-${TMPDIR:-/tmp}/ReelMakerDemo}"
BIN="$WORK/DemoMedia"
mkdir -p "$WORK"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
  ReelMaker/Model/*.swift ReelMaker/Waveform/*.swift ReelMaker/Rendering/*.swift ReelMaker/Export/*.swift \
  Tools/DemoMedia/main.swift -o "$BIN"

"$BIN" "$WORK" docs
echo "Demo files in $WORK"
