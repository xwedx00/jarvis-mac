#!/usr/bin/env bash
# Installs everything into ~/.jarvis and ~/Applications/Jarvis.app. Safe to run again: finished steps are skipped,
# an interrupted download goes on where it stopped. One step alone: scripts/setup.sh engine
set -euo pipefail
cd "$(dirname "$0")/.."; ROOT=$PWD; . scripts/versions.sh
H=${JARVIS_HOME:-$HOME/.jarvis}; M=$H/models; B=$H/bin
say() { printf '\n== %s\n' "$*"; }
die() { printf 'STOP: %s\n' "$*" >&2; exit 1; }

check() {
  say "Checking this Mac"
  [ "$(uname -sm)" = "Darwin arm64" ] || die "this needs a Mac with Apple Silicon"
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || die "macOS 15 or newer is needed, this is $(sw_vers -productVersion)"
  xcode-select -p >/dev/null 2>&1 || die "the command line tools are missing: run  xcode-select --install  and start again"
  command -v cmake >/dev/null || { command -v brew >/dev/null && brew install cmake; } || die "cmake is missing: brew install cmake"
  mkdir -p "$M" "$B"; chmod 700 "$H"
  local need=30 have; [ -f "$M/$MODEL_FILE" ] && need=8
  have=$(df -g "$H" | awk 'NR==2{print $4}')
  [ "$have" -ge "$need" ] || die "$need GB of free disk space are needed, $have GB are free"
  echo "$(sysctl -n machdep.cpu.brand_string), $(( $(sysctl -n hw.memsize) / 1073741824 )) GB, macOS $(sw_vers -productVersion), $have GB free"
}

model() {
  say "Model: $MODEL_FILE (21.8 GB)"
  local f="$M/$MODEL_FILE" u="https://huggingface.co/$MODEL_REPO/resolve/main/$MODEL_FILE"
  if [ ! -f "$f" ]; then
    for try in 1 2 3 4 5 6 7 8; do
      curl -fL --retry 5 --connect-timeout 20 -C - -o "$f.part" "$u" && break
      [ "$(stat -f %z "$f.part" 2>/dev/null || echo 0)" = "$MODEL_BYTES" ] && break
      [ "$try" = 8 ] && die "the download failed eight times; run this again, it goes on where it stopped"
      sleep 10
    done
    echo "Checking the file"
    [ "$(shasum -a 256 "$f.part" | cut -d' ' -f1)" = "$MODEL_SHA256" ] || { mv "$f.part" "$f.bad"; die "the file is damaged (kept as $f.bad); delete it and run this again"; }
    mv "$f.part" "$f"
  fi
  tmutil addexclusion "$M" 2>/dev/null || true   # Time Machine need not copy it
  echo "$f"
}

engine() {
  say "Engine"
  scripts/build_engine.sh
  rm -rf "$B/engine.new"; cp -R build/dist/engine "$B/engine.new"; rm -rf "$B/engine"; mv "$B/engine.new" "$B/engine"
}

pack() {
  # The experts that are used most, side by side in one file: faster start and faster reading.
  say "Expert pack"
  local f="$M/$MODEL_FILE" p; p="${f%.gguf}-hot128.q4pack"
  [ -f "$p" ] && { echo "$p"; return; }
  [ -f "$f" ] || die "the model is missing: scripts/setup.sh model"
  echo "Measuring which experts are used, then writing them. Close large programs; this takes some minutes."
  "$B/engine/bin/smol-bench" "$f" --mode calib --calib-out "$M/calib.bin" --cache-mib 2800
  "$B/engine/bin/smol-repack" "$f" --calib "$M/calib.bin" --top-k 128 --out "$p.part"
  mv "$p.part" "$p"
}

core() {
  say "Core"
  scripts/get_blood.sh >/dev/null
  scripts/build_core.sh
  mkdir -p "$B"; cp build/dist/jarvis-core "$B/jarvis-core.new"; mv -f "$B/jarvis-core.new" "$B/jarvis-core"
  rm -rf "$B/screen.new"; cp -R screen "$B/screen.new"; rm -rf "$B/screen"; mv "$B/screen.new" "$B/screen"
}

app() {
  say "App"
  app/build.sh
  mkdir -p "$HOME/Applications"; rm -rf "$HOME/Applications/Jarvis.app.new"
  cp -R build/dist/Jarvis.app "$HOME/Applications/Jarvis.app.new"
  rm -rf "$HOME/Applications/Jarvis.app"; mv "$HOME/Applications/Jarvis.app.new" "$HOME/Applications/Jarvis.app"
}

if [ $# -gt 0 ]; then for s in "$@"; do case $s in check|model|engine|pack|core|app) "$s";; *) die "unknown step $s";; esac; done
else check; engine; core; app; model; pack; scripts/doctor.sh; echo; echo "Ready: open ~/Applications/Jarvis.app and press Option-Space."; fi
