#!/usr/bin/env bash
# Compiles the Objective-C++ files for Apple Silicon on any system, against stand-in headers (inc/), without linking.
#   ZIG="python -m ziglang" LLAMA=<checkout of llama.cpp at the pinned commit> tests/mac_compile/check.sh [FILE...]
# It finds typing and type errors; only a Mac can say more.
set -uo pipefail
cd "$(dirname "$0")/../.."; ZIG=${ZIG:-zig}; I=tests/mac_compile/inc; O=${OUT:-build-tests/mac_compile}; mkdir -p "$O"
[ -f "${LLAMA:-/nowhere}/include/llama.h" ] || { echo "Set LLAMA to a checkout of llama.cpp (scripts/versions.sh has the commit)"; exit 2; }
[ $# -gt 0 ] || set -- src/core/engine.mm src/archs/qwen4exp/qwen4exp_backend.mm src/archs/inkling2/inkling2_backend.mm tools/smol_bench.mm tools/smol_server.mm tools/smol_kvcheck.mm tests/metal_smoke.mm
pids=()
for f in "$@"; do (
  b=$(basename "$f"); timeout 150 $ZIG c++ -target aarch64-macos.13.0 -mcpu=apple_m1 -std=c++17 -fobjc-arc -fblocks -c -o "$O/$b.o" -Wall -Wno-unused-function \
    -Wno-deprecated-declarations -Wno-nullability-completeness -DSMOL_SHADER_DIR='"x"' -isystem "$I" -Iinclude -Isrc -Isrc/archs/inkling2 \
    -I"$LLAMA/include" -I"$LLAMA/common" -I"$LLAMA/ggml/include" -I"$LLAMA/vendor" "$f" > "$O/$b.log" 2>&1; r=$?
  echo "$f exit $r errors $(grep -c 'error:' "$O/$b.log")"; [ $r = 0 ] || grep -m5 'error:' "$O/$b.log"; exit $r ) & pids+=($!); done
bad=0; for p in "${pids[@]}"; do wait "$p" || bad=1; done; exit $bad
