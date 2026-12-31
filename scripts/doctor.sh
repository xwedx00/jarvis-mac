#!/usr/bin/env bash
# Says what works, what is missing and which command repairs it. Changes nothing. Ends with 1 if something is missing.
# --deep also reads the models completely, speaks and hears a sentence, and asks both models something (some minutes).
set -uo pipefail
cd "$(dirname "$0")/.."; . scripts/versions.sh
H=$HOME/.jarvis; B=$H/bin; A=$HOME/Applications/Jarvis.app/Contents/MacOS/Jarvis; DEEP=${1:-}; bad=0
ok() { printf '  ok    %s\n' "$*"; }
no() { printf '  FAIL  %s\n        repair: %s\n' "$1" "$2"; bad=1; }
hint() { printf '  --    %s\n' "$*"; }
try() { local name=$1 fix=$2 out; shift 2; if out=$("$@" 2>&1); then ok "$name"; else no "$name" "$fix"; printf '%s\n' "$out" | tail -4 | sed 's/^/        /'; fi; }
if [ "$(uname -sm)" = "Darwin arm64" ]; then ok "Apple Silicon, $(( $(sysctl -n hw.memsize) / 1073741824 )) GB, macOS $(sw_vers -productVersion)"; else no "this is not a Mac with Apple Silicon" "none"; fi
free=$(df -g "$H" 2>/dev/null | awk 'NR==2{print $4}'); if [ "${free:-0}" -ge 6 ]; then ok "$free GB of disk space free"; else no "only ${free:-0} GB of disk space free" "make room: 6 GB are needed for conversations and swap"; fi
l=$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null || echo 1); if [ "$l" -lt 4 ]; then ok "the Mac has memory left (level $l)"; else no "the Mac is out of memory right now" "close something large"; fi
try "engine for Qwen 4 starts" "scripts/setup.sh engine" "$B/engine/bin/smol-server" --help
try "engine for the small model starts" "scripts/setup.sh dory" "$B/dory/llama-server" --version
try "core starts" "scripts/setup.sh core" "$B/jarvis-core" --version
if [ -x "$A" ]; then ok "app"; else no "app" "scripts/setup.sh app"; fi
if [ -x "$B/jarvis" ]; then
  if [ "$DEEP" = --deep ]; then try "models are complete and undamaged" "jarvis models list, then add the damaged one again" "$B/jarvis" models check --deep
  else try "models are there" "scripts/setup.sh small big" "$B/jarvis" models check; fi
fi
if [ "$DEEP" = --deep ] && [ -x "$A" ]; then
  if [ -n "$(find "$HOME/Library/Application Support/FluidAudio" "$HOME/Library/Application Support/Jarvis" -type f -print -quit 2>/dev/null)" ]; then
    try "voice: speaks and understands itself" "scripts/setup.sh voice" "$A" --self-test
  else hint "no voice models: Apple's voice speaks (scripts/setup.sh voice fetches them)"; fi
  if pgrep -x jarvis-core >/dev/null 2>&1; then hint "Jarvis is running, so the models are not asked a second time"
  elif [ -n "$("$B/jarvis" models list 2>/dev/null | grep -F '.gguf')" ]; then try "models answer" "jarvis check, and ~/.jarvis/logs" "$B/jarvis" check
  else hint "no model yet: jarvis models add"; fi
fi
if [ -f "$H/token" ] && curl -fsS -m 3 -H "X-Jarvis-Token: $(cat "$H/token")" http://127.0.0.1:4747/state >/dev/null 2>&1; then ok "running"; else hint "not running now (it starts with the app)"; fi
exit $bad
