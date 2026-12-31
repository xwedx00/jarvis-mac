#!/bin/sh
# All checks that need neither a Mac nor a model: test/run.sh [PATH_TO_BINARY]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
blood=${BLOOD:-$root/.tools/blood/blood}
if [ -z "${BLOOD_CC:-}" ] && ! command -v clang >/dev/null 2>&1; then BLOOD_CC=$here/../tools/zig/clang; export BLOOD_CC; fi
cd "$here/.."
python3 -I "$here/check_settings.py"
nice -n 10 "$blood" check
nice -n 10 "$blood" test
[ $# -gt 0 ] && binary=$1 || binary=$("$root/scripts/build_core.sh" --dev | tail -1)
nice -n 10 python3 -I "$here/e2e.py" "$binary"
nice -n 10 python3 -I "$here/e2e_jobs.py" "$binary"
