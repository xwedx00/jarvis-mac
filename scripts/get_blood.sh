#!/usr/bin/env bash
# The Blood compiler in the pinned version, in .tools/blood (about 150 MB). Prints its path.
set -euo pipefail
cd "$(dirname "$0")/.."; . scripts/versions.sh
D=$PWD/.tools/blood
if [ -x "$D/blood" ] && "$D/blood" --version 2>/dev/null | grep -qF "$BLOOD_VERSION"; then echo "$D/blood"; exit; fi
case "$(uname -sm)" in
  "Darwin arm64") A=macos-arm64; S=$BLOOD_SHA256_MACOS; sum() { shasum -a 256 "$1"; };;
  "Linux x86_64") A=linux-x86_64; S=6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b; sum() { sha256sum "$1"; };;
  *) echo "No Blood compiler for $(uname -sm)" >&2; exit 1;;
esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
curl -fsSL --retry 5 -o "$T/b.tar.gz" "https://github.com/anomalyco/blood/releases/download/v$BLOOD_VERSION/blood-$BLOOD_VERSION-$A.tar.gz"
[ "$(sum "$T/b.tar.gz" | cut -d' ' -f1)" = "$S" ] || { echo "The Blood download is damaged" >&2; exit 1; }
mkdir "$T/x"; tar -xzf "$T/b.tar.gz" -C "$T/x"
F=$(find "$T/x" -type f -name blood -perm -u+x | head -1); [ -n "$F" ] || { echo "No compiler in the archive" >&2; exit 1; }
mkdir -p .tools; rm -rf "$D"; mv "$(dirname "$F")" "$D"; echo "$D/blood"
