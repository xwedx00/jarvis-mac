#!/usr/bin/env bash
# Installs Jarvis on a Mac with Apple Silicon:
#   curl -fsSL https://raw.githubusercontent.com/xwedx00/jarvis-mac/main/install.sh | bash
# or, from a clone:  ./install.sh
# Options: --yes (ask nothing)  --big qwen4|none|<hugging face repo:file>|<file>  --small dory|none  --no-voice  --from-source
set -euo pipefail
REPO=${JARVIS_REPO:-https://github.com/xwedx00/jarvis-mac}; H=${JARVIS_HOME:-$HOME/.jarvis}
[ "$(uname -sm)" = "Darwin arm64" ] || { echo "STOP: Jarvis needs a Mac with Apple Silicon." >&2; exit 1; }
here=$(cd "$(dirname "${BASH_SOURCE[0]:-/nowhere}")" 2>/dev/null && pwd || true)
if [ -n "$here" ] && [ -f "$here/scripts/setup.sh" ]; then exec "$here/scripts/setup.sh" "$@"; fi
if ! xcode-select -p >/dev/null 2>&1; then
  echo "macOS opens a window now to install Apple's command line tools. Click Install; this goes on by itself afterwards."
  xcode-select --install >/dev/null 2>&1 || true
  until xcode-select -p >/dev/null 2>&1; do sleep 10; done
fi
mkdir -p "$H"; chmod 700 "$H"; S=$H/source
if [ -d "$S/.git" ]; then git -C "$S" pull -q --ff-only; else git clone -q --depth 1 "$REPO" "$S"; fi
if [ -t 1 ] && (: </dev/tty) 2>/dev/null; then exec "$S/scripts/setup.sh" "$@" </dev/tty; else exec "$S/scripts/setup.sh" --yes "$@"; fi
