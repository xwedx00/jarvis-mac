#!/usr/bin/env bash
# Says what works and what is missing. Changes nothing. Ends with 1 if something is missing.
set -uo pipefail
cd "$(dirname "$0")/.."; . scripts/versions.sh
H=${JARVIS_HOME:-$HOME/.jarvis}; bad=0
ok() { printf '  ok    %s\n' "$*"; }
no() { printf '  FAIL  %s\n        %s\n' "$1" "$2"; bad=1; }
f="$H/models/$MODEL_FILE"
[ "$(uname -sm)" = "Darwin arm64" ] && ok "Apple Silicon, $(( $(sysctl -n hw.memsize) / 1073741824 )) GB, macOS $(sw_vers -productVersion)" || no "not a Mac with Apple Silicon" "the engine needs one"
if [ "$(stat -f %z "$f" 2>/dev/null)" = "$MODEL_BYTES" ]; then ok "model"; else no "model is missing or not complete" "scripts/setup.sh model"; fi
[ -f "${f%.gguf}-hot128.q4pack" ] && ok "expert pack" || no "expert pack is missing (the start is slower)" "scripts/setup.sh pack"
if "$H/bin/engine/bin/smol-server" --help >/dev/null 2>&1; then ok "engine starts"; else no "engine is missing or does not start" "scripts/setup.sh engine"; fi
[ -x "$H/bin/jarvis-core" ] && ok "core" || no "core is missing" "scripts/setup.sh core"
[ -d "$HOME/Applications/Jarvis.app" ] && ok "app" || no "app is missing" "scripts/setup.sh app"
free=$(df -g "$H" 2>/dev/null | awk 'NR==2{print $4}'); [ "${free:-0}" -ge 6 ] && ok "$free GB of disk space free" || no "only ${free:-0} GB of disk space free" "6 GB are needed for conversations and swap"
l=$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null || echo 1); [ "$l" -lt 4 ] && ok "memory pressure level $l" || no "the Mac is out of memory right now" "close something large"
if [ -f "$H/token" ]; then
  if curl -fsS -m 3 -H "X-Jarvis-Token: $(cat "$H/token")" http://127.0.0.1:4747/state >/dev/null 2>&1; then ok "core answers on port 4747"; else echo "  --    core is not running (it starts with the app)"; fi
fi
exit $bad
