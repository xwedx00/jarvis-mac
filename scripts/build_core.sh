#!/bin/sh
# Builds the core: build/dist/jarvis-core. On a Mac with Apple's clang; elsewhere with clang 16 or newer, or with Zig.
#
#   scripts/build_core.sh [--mac] [--dev]     --mac: for Apple Silicon, also from another system (needs Zig there)
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
blood=${BLOOD:-}
[ -n "$blood" ] || blood=$root/.tools/blood/blood
[ -x "$blood" ] || { "$root/scripts/get_blood.sh" >&2; }
[ -x "$blood" ] || { echo "The Blood compiler isn't at $blood. Run scripts/get_blood.sh, or set BLOOD." >&2; exit 1; }
out=$root/build/dist/jarvis-core how= target=
for a in "$@"; do
    case "$a" in
        --mac) target="--target macos-arm64" ;;
        --dev) how=--dev ;;
        *) echo "I don't know $a" >&2; exit 2 ;;
    esac
done
if [ -z "${BLOOD_CC:-}" ]; then
    if [ -n "$target" ] && [ "$(uname)" != Darwin ] || ! command -v clang >/dev/null 2>&1; then
        command -v "${ZIG:-zig}" >/dev/null 2>&1 || { echo "Neither clang nor zig is here. Install clang 16 or newer, or set ZIG." >&2; exit 1; }
        BLOOD_CC=$root/core/tools/zig-clang.sh
        export BLOOD_CC
    fi
fi
mkdir -p "$root/build/dist"
cd "$root/core"
# Several jobs at once take more memory than an 8 GB Mac has to spare.
[ -n "${BLOOD_JOBS:-}" ] || { [ "$(uname)" = Darwin ] && export BLOOD_JOBS=4; } || true
nice -n 10 "$blood" build jarvis.main $how $target -o "$out"
echo "$out"
