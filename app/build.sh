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

# macOS remembers the permission for the microphone by the signature. Without a certificate every build is a stranger and asks again.
# So one certificate is made on this Mac, once, in a keychain of its own: ~/.jarvis/signing. It is trusted by nobody, it never leaves
# this Mac, and deleting the folder removes it. JARVIS_ADHOC=1 does without.
KEYS=${JARVIS_HOME:-$HOME/.jarvis}/signing; CHAIN=$KEYS/signing.keychain-db
make_certificate() (
  # `set -e` does not work where the caller looks at the result, so every step says it itself.
  umask 077; mkdir -p "$KEYS" && work=$(mktemp -d) || exit 1; trap 'rm -rf "$work"' EXIT
  password=$(openssl rand -hex 24) || exit 1
  printf '%s\n' '[req]' 'distinguished_name=name' 'x509_extensions=ext' 'prompt=no' '[name]' 'CN=Jarvis on this Mac' '[ext]' \
    'basicConstraints=critical,CA:false' 'keyUsage=critical,digitalSignature' 'extendedKeyUsage=critical,codeSigning' > "$work/cnf" || exit 1
  openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 7300 -config "$work/cnf" -keyout "$work/key" -out "$work/cert" 2>/dev/null || exit 1
  openssl pkcs12 -export -inkey "$work/key" -in "$work/cert" -name "Jarvis on this Mac" -passout "pass:$password" -out "$work/p12" || exit 1
  security create-keychain -p "$password" "$CHAIN" || exit 1
  security unlock-keychain -p "$password" "$CHAIN" || exit 1
  security import "$work/p12" -k "$CHAIN" -f pkcs12 -P "$password" -T /usr/bin/codesign >/dev/null || exit 1
  # Without this macOS would open a window and ask whether codesign may use the key.
  security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$CHAIN" >/dev/null || exit 1
  openssl x509 -in "$work/cert" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' > "$KEYS/fingerprint" || exit 1
  printf '%s' "$password" > "$KEYS/password" || exit 1
)
sign() {
  if [ -z "${JARVIS_ADHOC:-}" ]; then
    # Only a finished one counts; half of one is made again.
    [ -s "$KEYS/password" ] || { rm -rf "$KEYS"; make_certificate || rm -rf "$KEYS"; }
    if [ -s "$KEYS/password" ] && security unlock-keychain -p "$(cat "$KEYS/password")" "$CHAIN" 2>/dev/null &&
      codesign --force --keychain "$CHAIN" --sign "$(cat "$KEYS/fingerprint")" --entitlements Jarvis.entitlements "$1"; then
      echo "Signed with this Mac's own certificate: the permissions stay when Jarvis is built again."
      return
    fi
  fi
  codesign --force --sign - --entitlements Jarvis.entitlements "$1"
  echo "Signed without a certificate: after every new build macOS asks for the microphone again."
}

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
  cp "$ROOT/core/settings.schema.json" "$NEW/Contents/Resources/settings.schema.json"
  mkdir -p "$NEW/Contents/Resources/screen/docs"; cp "$ROOT/docs/SETTINGS.md" "$NEW/Contents/Resources/screen/docs/SETTINGS.md"
  codesign --force --sign - "$NEW/Contents/Resources/jarvis-core"
fi

# The app works without an icon too.
if swift icon.swift "$WORK/Jarvis.iconset" && iconutil -c icns -o "$NEW/Contents/Resources/Jarvis.icns" "$WORK/Jarvis.iconset"; then :; else
  echo "No icon: drawing it failed." >&2
fi

plutil -lint "$NEW/Contents/Info.plist" >/dev/null
sign "$NEW"
codesign --verify --strict "$NEW"
rm -rf "$OUT"; mv "$NEW" "$OUT"
echo "$OUT, $(du -sh "$OUT" | cut -f1)"
