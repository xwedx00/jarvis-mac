#!/usr/bin/env bash
# Installs everything into ~/.jarvis and ~/Applications/Jarvis.app. Safe to run again: what is there and right is skipped,
# downloads go on where they stopped. Single steps:  scripts/setup.sh engine core
# Written for the bash 3.2 and the BSD tools of macOS.
set -euo pipefail
cd "$(dirname "$0")/.."; . scripts/versions.sh
H=$HOME/.jarvis; B=$H/bin; A=$HOME/Applications/Jarvis.app; LOG=$H/logs/setup.log
YES=0; BIG=; SMALL=dory; VOICE=1; SOURCE=0; STEPS=
while [ $# -gt 0 ]; do case $1 in
  --yes|-y) YES=1;; --big) [ $# -gt 1 ] || { echo "--big needs a value, see --help" >&2; exit 2; }; BIG=$2; shift;;
  --small) [ $# -gt 1 ] || { echo "--small needs a value, see --help" >&2; exit 2; }; SMALL=$2; shift;; --no-voice) VOICE=0;; --from-source) SOURCE=1;;
  -h|--help) sed -n '2,4p' "$0"; cat <<'T'

  --yes               ask nothing (then no large model, unless --big says which)
  --big WHICH         qwen4, none, a Hugging Face address (owner/name:file.gguf), a link or a file
  --small WHICH       dory (usual), none, or an address as above
  --no-voice          without the voice models; Apple's voice speaks then
  --from-source       build everything here, also when a finished build could be fetched
  STEP ...            only these: check engine dory core app voice small big pack selftest
T
    exit 0;; -*) echo "Unknown option $1" >&2; exit 2;; *) STEPS="$STEPS $1";; esac; shift; done
mkdir -p "$B" "$H/models" "$H/logs"; chmod 700 "$H"
# One setup at a time: two downloads into the same file would spoil it.
if ! mkdir "$H/setup.lock" 2>/dev/null; then
  if kill -0 "$(cat "$H/setup.lock/pid" 2>/dev/null || echo 999999)" 2>/dev/null; then echo "STOP: another setup is running" >&2; exit 1; fi
fi
echo $$ > "$H/setup.lock/pid"; trap 'rm -f "$H/setup.lock/pid"; rmdir "$H/setup.lock" 2>/dev/null || true' EXIT
say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
die() { printf '\nSTOP: %s\n' "$*" >&2; exit 1; }
# Runs a long step quietly; its whole output is in the log, the end of it is shown when it fails.
quiet() { local name=$1; shift; printf '  %s ... ' "$name"; local t=$SECONDS
  if "$@" >>"$LOG" 2>&1; then echo "done ($((SECONDS - t)) s)"; else echo "failed"; tail -25 "$LOG" >&2; die "$name failed. The whole log: $LOG"; fi; }
# Puts a new folder or file in place in one step; what was there before goes to ~/.jarvis/bin/old until the next time.
place() { local from=$1 to=$2 old; old=$B/old/$(basename "$to"); mkdir -p "$B/old"
  rm -rf "${old:?}" "${to:?}.new"; cp -R "$from" "$to.new"; [ ! -e "$to" ] || mv "$to" "$old"; mv "$to.new" "$to"; }

check() {
  say "1. Checking this Mac"
  local os free ram; os=$(sw_vers -productVersion); ram=$(( $(sysctl -n hw.memsize) / 1073741824 ))
  [ "$(uname -sm)" = "Darwin arm64" ] || die "this needs a Mac with Apple Silicon"
  [ "${os%%.*}" -ge 15 ] || die "macOS 15 or newer is needed, this is $os"
  xcode-select -p >/dev/null 2>&1 || die "Apple's command line tools are missing. Run  xcode-select --install  and start this again"
  local need=12; [ ! -x "$B/dory/llama-server" ] || need=5
  free=$(df -g "$H" | awk 'NR==2{print $4}')
  [ "$free" -ge "$need" ] || die "$need GB of free disk space are needed (a large model comes on top), $free GB are free"
  if [ "$SOURCE" = 1 ] || [ ! -f scripts/release.txt ]; then
    local v; v=$(swift --version 2>/dev/null | sed -nE 's/.*Swift version ([0-9]+)\.([0-9]+).*/\1 \2/p' | head -1); set -- ${v:-0 0}
    [ "$1" -gt 6 ] || { [ "$1" -eq 6 ] && [ "$2" -ge 2 ]; } ||
      die "Swift 6.2 is needed, this is $1.$2. 
      First macOS 15.6 or newer, then the Command Line Tools 26: System Settings, General, Software Update. If nothing is offered there:
      https://developer.apple.com/download/all/?q=command%20line%20tools%2026 (free, with your Apple account)"
  fi
  echo "  $(sysctl -n machdep.cpu.brand_string), $ram GB of memory, macOS $os, $free GB of disk space free"
  case $BIG in qwen4) [ "$free" -ge 40 ] || [ -n "$(find "$H/models" -name '*Qwen4*' -print -quit 2>/dev/null)" ] ||
    die "Qwen 4 needs about 40 GB of free disk space while it is installed, $free GB are free. Make room, or start again with --big none";; esac
  if ! command -v cmake >/dev/null; then
    if command -v brew >/dev/null; then quiet "Installing cmake" brew install cmake
    else quiet "Fetching cmake" scripts/get_cmake.sh; fi
  fi
}
PATH0=$PATH; PATH=$PWD/.tools/cmake/bin:$PATH:/opt/homebrew/bin

# A finished build from GitHub saves about 15 minutes of compiling. It is only used when its checksum is right.
ready() {
  [ "$SOURCE" = 0 ] && [ -f scripts/release.txt ] || return 1
  local url sum f=$H/logs/ready.tar.gz; read -r url sum < scripts/release.txt
  if curl -fsSL --retry 3 -o "$f" "$url" && [ "$(shasum -a 256 "$f" | cut -d' ' -f1)" = "$sum" ]; then
    mkdir -p build/dist; tar -xzf "$f" -C build/dist; rm -f "$f"; return 0; fi
  echo "  no finished build could be fetched, building here instead"; return 1
}

engine() { [ -n "${READY:-}" ] || quiet "Building the engine for Qwen 4 (about 5 min)" scripts/build_engine.sh; place build/dist/engine "$B/engine"; }
dory()   { [ -n "${READY:-}" ] || quiet "Building the engine for the small model (about 6 min)" scripts/build_dory.sh; place build/dist/dory "$B/dory"; }
# `jarvis` in the terminal: into a folder that is on the PATH already, if one can be written to.
link_command() {
  local d; for d in /opt/homebrew/bin /usr/local/bin "$HOME/.local/bin"; do case ":$PATH0:" in *":$d:"*)
    if [ -d "$d" ] && [ -w "$d" ] && { [ ! -e "$d/jarvis" ] || [ -L "$d/jarvis" ]; }; then ln -sf "$B/jarvis" "$d/jarvis"; COMMAND=jarvis; return 0; fi;; esac; done
  COMMAND=$B/jarvis
}
COMMAND=$B/jarvis
core() {
  if [ -z "${READY:-}" ]; then
    quiet "Fetching the Blood compiler (150 MB)" scripts/get_blood.sh
    quiet "Building the core" scripts/build_core.sh
  fi
  place build/dist/jarvis-core "$B/jarvis-core"; place screen "$B/screen"; cp core/settings.schema.json "$B/settings.schema.json"
  mkdir -p "$B/screen/docs"; cp docs/SETTINGS.md "$B/screen/docs/SETTINGS.md"; ln -sf jarvis-core "$B/jarvis"
  link_command
}
app() { [ -n "${READY:-}" ] || quiet "Building the app (about 4 min)" app/build.sh; mkdir -p "$HOME/Applications"; place build/dist/Jarvis.app "$A"; }
programs() { say "2. Programs"; if ready; then READY=1; echo "  finished build fetched and checked"; fi; engine; dory; core; app; }

voice() {
  [ "$VOICE" = 1 ] || return 0
  say "3. Voice models (about 580 MB)"; "$A/Contents/MacOS/Jarvis" --get-models || die "the voice models are not complete; run  scripts/setup.sh voice  again"
}
small() {
  [ "$SMALL" != none ] || return 0
  [ "$SMALL" != dory ] || SMALL=$SMALL_MODEL
  say "4. Small model: NVIDIA Dory 2.0 4B (2.2 GB)"; "$B/jarvis" models add "$SMALL" --as small
}
# Asked at the start, so that nobody has to wait for the question.
ask_big() {
  [ -z "$BIG" ] || return 0
  if [ "$YES" = 1 ]; then BIG=none; return 0; fi
  say "Which large model?"
  cat <<'T'
  1  Qwen 4 35B-A3B, 21.8 GB: the choice for 8 GB
  2  another file from Hugging Face, for example a fine-tuned Qwen 4 (owner/name:file.gguf)
  3  a file that is on this Mac already
  4  none now, but show a text for a coding agent that finds one for me
  5  none now (Jarvis starts with the small model; add one later in the app)
T
  local c=5; printf '  Your choice [1]: '; if read -r c; then c=${c:-1}; else c=5; echo; fi
  case $c in 1) BIG=qwen4;; 2|3) printf '  Address or file: '; read -r BIG || BIG=none;; 4) BIG=prompt;; *) BIG=none;; esac
}
big() {
  say "5. Large model"
  case ${BIG:-none} in none) echo "  none; add one later in the app or with: jarvis models add"; return 0;; prompt) "$B/jarvis" models prompt; return 0;; qwen4) BIG=$BIG_MODEL;; esac
  "$B/jarvis" models add "$BIG" --as big
  pack
}
# The experts that are used most, side by side in one file: faster start and reading. Needs the large model once.
pack() { quiet "Preparing the large model (some minutes, please close large programs)" "$B/jarvis" models prepare; }
selftest() { say "6. Checking everything"; scripts/doctor.sh --deep || echo "  Something is missing, see above. Everything else is installed."; }
# An update must not run beside the old version.
quit_running() {
  pgrep -x Jarvis >/dev/null 2>&1 || pgrep -x jarvis-core >/dev/null 2>&1 || return 0
  echo "  Jarvis is running; it saves its talk and ends now."; AGAIN=1
  osascript -e 'quit app "Jarvis"' >/dev/null 2>&1 || true; pkill -TERM -x jarvis-core 2>/dev/null || true
  local i=0; while pgrep -x jarvis-core >/dev/null 2>&1 && [ $i -lt 60 ]; do sleep 1; i=$((i + 1)); done
}

if [ -n "$STEPS" ]; then for s in $STEPS; do case $s in check|programs|engine|dory|core|app|voice|small|big|pack|selftest) $s;; *) die "unknown step $s";; esac; done; exit 0; fi
ask_big; check; quit_running; programs; voice; small; big; selftest
say "Ready."; echo "  Open ~/Applications/Jarvis.app${AGAIN:+ again} and press space twice, or Option-Space anywhere. In the terminal: $COMMAND --help"
