#!/usr/bin/env bash
# Moves Jarvis to the Trash, so that nothing is lost until you empty it. Conversations and memories stay unless you say otherwise.
set -euo pipefail
H=$HOME/.jarvis; T=$HOME/.Trash/Jarvis-$(date +%Y%m%d-%H%M%S)
[ -d "$H" ] || { echo "Nothing is installed in $H"; exit 0; }
osascript -e 'quit app "Jarvis"' >/dev/null 2>&1 || true
i=0; while pgrep -x jarvis-core >/dev/null 2>&1 && [ $i -lt 60 ]; do [ $i != 5 ] || pkill -TERM -x jarvis-core || true; sleep 1; i=$((i + 1)); done
mkdir -p "$T"
trash() { for f in "$@"; do if [ -e "$f" ] || [ -L "$f" ]; then mv "$f" "$T/"; fi; done; }
yes() { local a; printf '%s [y/N] ' "$1"; read -r a; case $a in y|Y|yes|Yes) return 0;; *) return 1;; esac; }
for d in /opt/homebrew/bin /usr/local/bin; do if [ -L "$d/jarvis" ] && [ "$(readlink "$d/jarvis")" = "$H/bin/jarvis" ]; then rm "$d/jarvis"; fi; done
trash "$HOME/Library/Preferences/local.jarvis.app.plist" "$HOME/Applications/Jarvis.app" "$HOME/.local/bin/jarvis" "$H/bin" "$H/source" "$H/logs" "$H/kv"
if yes "Remove the downloaded models too ($(du -sh "$H/models" 2>/dev/null | cut -f1))?"; then
  trash "$H/models" "$HOME/Library/Application Support/FluidAudio" "$HOME/Library/Application Support/Jarvis"; fi
if yes "Remove conversations, memories and settings too?"; then trash "$H"; else echo "They stay in $H"; fi
[ ! -d "$HOME/Jarvis" ] || echo "Your files in ~/Jarvis were not touched."
echo "Moved to $T. The space is free when you empty the Trash."
