#!/bin/sh
# Measures the memory of the assistant: core/test/memory/run.sh [a b c d | speed]     Numbers and what they mean: docs/MEMORY.md
# a, b and c were used while it was built. d wasn't looked at before the weights were final: its number is the honest one. After you
# changed something because of d, write a new set.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
PATH="$root/.tools/blood:$PATH"
# Without clang: ZIG=/path/to/zig, see core/README.md.
[ -z "${ZIG:-}" ] || export BLOOD_CC="${BLOOD_CC:-$root/core/tools/zig/clang}"
work=$(mktemp -d "${TMPDIR:-/tmp}/jarvis-memory.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/pkg" "$work/pkg/src"
echo 'Package { name: "jarvis", version: "0.1.0", entry: "jarvis.main" }' > "$work/pkg/package.blood"
for f in json text facts days recall; do cp "$root/core/src/$f.blood" "$work/pkg/src/"; done
cp "$here/measure.blood" "$work/pkg/src/main.blood"
(cd "$work/pkg" && nice blood build -o ../measure >/dev/null)
if [ "${1:-}" = speed ]; then
    for s in "1 day" "30 month" "1826 five-years"; do
        set -- $s
        python3 "$here/gen.py" "$work/$2" "$1" 200
        nice "$work/measure" speed "$work/$2" "$here/a" 2>&1 >/dev/null | sed "s|$work/||"
    done
    exit
fi
for x in ${*:-a b c d}; do
    for facts in written learned; do
        mkdir "$work/$x-$facts"
        if [ $facts = learned ]; then export LEARN=1; else unset LEARN || :; fi
        nice "$work/measure" replay "$here/$x" "$work/$x-$facts" > "$work/out" 2> "$work/err"
        echo "== $x, facts $facts"
        python3 "$here/score.py" "$here/$x" "$work/out"
    done
    if [ -f "$here/$x/words.txt" ]; then
        nice "$work/measure" recall "$work/$x-learned" "$here/$x" "$here/$x/words.txt" > "$work/out"
        echo "== $x, one recall with other words"
        python3 "$here/score.py" "$here/$x" "$work/out"
    fi
done
