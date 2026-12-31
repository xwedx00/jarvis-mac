#!/usr/bin/env bash
# Tests install.sh, setup.sh and uninstall.sh on any computer, with stand-ins for macOS and for the long builds.
set -euo pipefail
cd "$(dirname "$0")/.."; W=$(mktemp -d); BASHX=${BASHX:-bash}
mkdir -p "$W/fake" "$W/home" "$W/repo"; find scripts install.sh uninstall.sh -type f | tar -cf - -T - | tar -xf - -C "$W/repo"
mkdir -p "$W/repo/screen" "$W/repo/app"; echo page > "$W/repo/screen/index.html"; mkdir -p "$W/repo/core" "$W/repo/docs"; cp core/settings.schema.json "$W/repo/core/"; cp docs/SETTINGS.md "$W/repo/docs/"
f() { cat > "$W/fake/$1"; chmod +x "$W/fake/$1"; }
f uname <<<'#!/bin/sh
echo "Darwin arm64"'
f sw_vers <<<'#!/bin/sh
echo "${FAKE_OS:-15.6}"'
f sysctl <<<'#!/bin/sh
case $2 in hw.memsize) echo 8589934592;; machdep*) echo "Apple M1";; *) echo 4;; esac'
f xcode-select <<<'#!/bin/sh
exit 0'
f df <<<'#!/bin/sh
printf "Filesystem 1G-blocks Used Available\n/dev/disk 228 100 %s\n" "${FAKE_FREE:-90}"'
f cmake <<<'#!/bin/sh
exit 0'
f osascript <<<'#!/bin/sh
exit 0'
f shasum <<<'#!/bin/sh
shift 2; exec sha256sum "$@"'
f stat <<<'#!/bin/sh
exit 0'
f pgrep <<<'#!/bin/sh
exit 1'
f swift <<<'#!/bin/sh
echo "Apple Swift version ${FAKE_SWIFT:-6.2.1} (swiftlang)"'
missing=$(grep -oE '(scripts|app)/[a-z_]+\.sh' scripts/setup.sh | sort -u | while read -r x; do [ -f "$x" ] || echo "$x"; done)
step() { printf '#!/usr/bin/env bash\nset -e\ncd "$(dirname "$0")/.."\n[ "${FAKE_FAIL:-}" != "%s" ] || { echo "compiler says no"; exit 1; }\n%s\n' "$1" "$2" > "$W/repo/$3"; chmod +x "$W/repo/$3"; }
step engine 'mkdir -p build/dist/engine/bin; echo x > build/dist/engine/bin/smol-server' scripts/build_engine.sh
step dory 'mkdir -p build/dist/dory; echo x > build/dist/dory/llama-server' scripts/build_dory.sh
step blood 'true' scripts/get_blood.sh
step core 'mkdir -p build/dist; printf "#!/bin/sh\necho \"\$@\" >> \$HOME/calls\n" > build/dist/jarvis-core; chmod +x build/dist/jarvis-core' scripts/build_core.sh
step app 'M=build/dist/Jarvis.app/Contents/MacOS; mkdir -p $M; printf "#!/bin/sh\necho app \"\$@\" >> \$HOME/calls\n" > $M/Jarvis; chmod +x $M/Jarvis' app/build.sh
step doctor 'echo "  all fine"' scripts/doctor.sh
run() { (cd "$W/home" && env HOME="$W/home" PATH="$W/fake:$PATH" "$BASHX" "$W/repo/$@" 2>&1); }
ok() { echo "ok   $1"; }; bad() { echo "BAD  $1"; echo "$2" | tail -20; exit 1; }
has() { case "$2" in *"$3"*) ok "$1";; *) bad "$1" "$2";; esac; }
o=$(FAKE_FREE=5 run install.sh --yes) && bad "a full disk must stop it" "$o"; has "a full disk stops it with the reason" "$o" "12 GB of free disk"
o=$(FAKE_OS=14.7 run install.sh --yes) && bad "an old macOS must stop it" "$o"; has "an old macOS stops it with the reason" "$o" "macOS 15 or newer"
o=$(FAKE_FAIL=dory run install.sh --yes) && bad "a failed build must stop it" "$o"; has "a failed build shows its last lines" "$o" "compiler says no"
o=$(run install.sh --yes --big qwen4) || bad "the whole way" "$o"; has "the whole way" "$o" "Ready."
o=$(FAKE_SWIFT=6.1 run install.sh --yes) && bad "old command line tools must stop it" "$o"; has "old command line tools stop it at once" "$o" "Swift 6.2 is needed, this is 6.1"
mkdir -p "$W/home/.jarvis/setup.lock"; echo $$ > "$W/home/.jarvis/setup.lock/pid"
o=$(run install.sh --yes) && bad "two at once" "$o"; has "a second setup at the same time is refused" "$o" "another setup is running"
echo 999999 > "$W/home/.jarvis/setup.lock/pid"
c=$(cat "$W/home/calls"); has "voice models" "$c" "app --get-models"; has "small model" "$c" "2p0GB.gguf --as small"; has "large model" "$c" "IQ1_M.gguf --as big"; has "it is prepared" "$c" "models prepare"
o=$(run install.sh --yes --small none --no-voice --big none) || bad "a second time" "$o"; has "a second time" "$o" "Ready."
o=$(printf '3\n/tmp/my model.gguf\n' | run install.sh) || bad "own file" "$o"; has "own file with a blank in its name" "$(tail -3 "$W/home/calls")" "models add /tmp/my model.gguf --as big"
o=$(run install.sh < /dev/null) || bad "nobody there to answer" "$o"; has "nobody there to answer: no large model, no silent end" "$o" "Ready."
o=$(FAKE_FREE=25 run install.sh --yes --big qwen4) && bad "too little space for Qwen" "$o"; has "too little space for Qwen is said at the start" "$o" "40 GB of free disk"
o=$(run install.sh --help) || bad help "$o"; has "help names the options" "$o" "--no-voice"
o=$(run install.sh --big) && bad "--big alone" "$o"; has "--big without a value" "$o" "needs a value"
o=$(printf '5\n' | run install.sh) || bad "no large model" "$o"; has "no large model" "$o" "none"
[ -x "$W/home/.jarvis/bin/jarvis" ] && [ -d "$W/home/.jarvis/bin/old/engine" ] && ok "programs in place, the former ones kept" || bad "programs" "$(ls -R "$W/home/.jarvis/bin")"
echo kept > "$W/home/.jarvis/facts"; o=$(printf 'n\nn\n' | run uninstall.sh) || bad "uninstall" "$o"
[ -f "$W/home/.jarvis/facts" ] && [ ! -e "$W/home/.jarvis/bin" ] && [ ! -e "$W/home/Applications/Jarvis.app" ] && ok "uninstall keeps what is personal" || bad "uninstall" "$o"
[ -z "$missing" ] && ok "every script that setup.sh calls exists" || echo "MISSING $missing"
echo "all passed; files of this test: $W"
