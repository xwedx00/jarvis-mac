#!/usr/bin/env bash
# Builds build/dist/Jarvis.app with the Command Line Tools, Xcode is not needed.
set -euo pipefail
cd "$(dirname "$0")"; ROOT=$(cd .. && pwd)
OUT=$ROOT/build/dist/Jarvis.app; NEW=$ROOT/build/dist/Jarvis.app.new; WORK=$ROOT/build/app
die() { printf 'STOP: %s\n' "$*" >&2; exit 1; }

[ "$(uname -sm)" = "Darwin arm64" ] || die "the app can only be built on a Mac with Apple Silicon"
command -v swift >/dev/null || die "the command line tools are missing: xcode-select --install"
new_enough() {
  local v major minor
  v=$(swift --version 2>/dev/null | sed -nE 's/.*Swift version ([0-9]+)\.([0-9]+).*/\1 \2/p' | head -1)
  read -r major minor <<<"${v:-0 0}"
  [ "$major" -gt 6 ] || { [ "$major" -eq 6 ] && [ "$minor" -ge 2 ]; }
}
# GitHub's Macs have several Xcodes and an older one switched on.
if ! new_enough; then
  for xcode in /Applications/Xcode*.app; do
    [ -d "$xcode/Contents/Developer" ] || continue
    export DEVELOPER_DIR=$xcode/Contents/Developer
    new_enough && { echo "Using $xcode"; break; }
    unset DEVELOPER_DIR
  done
fi
new_enough || die "Swift 6.2 or newer is needed: update the Command Line Tools in System Settings, General, Software Update"

# Two jobs: more need more memory than a small Mac has left.
swift build -c release --arch arm64 --jobs "${JOBS:-2}" --scratch-path "$WORK"
BIN=$(swift build -c release --arch arm64 --scratch-path "$WORK" --show-bin-path)

rm -rf "$NEW"; mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources"
cp "$BIN/Jarvis" "$NEW/Contents/MacOS/Jarvis"
strip -x "$NEW/Contents/MacOS/Jarvis" 2>/dev/null || true
cp Info.plist "$NEW/Contents/Info.plist"
for bundle in "$BIN"/*.bundle; do [ -e "$bundle" ] && cp -R "$bundle" "$NEW/Contents/Resources/"; done

# For an app that brings everything: put the core and the page into it when they have been built.
if [ -x "$ROOT/build/dist/jarvis-core" ]; then
  cp "$ROOT/build/dist/jarvis-core" "$NEW/Contents/Resources/"
  cp -R "$ROOT/screen" "$NEW/Contents/Resources/screen"
  codesign --force --sign - "$NEW/Contents/Resources/jarvis-core"
fi

# The app works without an icon too.
if swift icon.swift "$WORK/Jarvis.iconset" && iconutil -c icns -o "$NEW/Contents/Resources/Jarvis.icns" "$WORK/Jarvis.iconset"; then :; else
  echo "No icon: drawing it failed." >&2
fi

plutil -lint "$NEW/Contents/Info.plist" >/dev/null
codesign --force --sign - --entitlements Jarvis.entitlements "$NEW"
codesign --verify --strict "$NEW"
rm -rf "$OUT"; mv "$NEW" "$OUT"
echo "$OUT, $(du -sh "$OUT" | cut -f1)"
