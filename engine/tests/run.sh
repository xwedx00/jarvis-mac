#!/usr/bin/env bash
# Tests that need neither a Mac nor a model. Needs g++ 13 or newer (for _Float16).
set -euo pipefail
cd "$(dirname "$0")/.."
B=${B:-build-tests}; mkdir -p "$B"
# Kernel sources as C++: drop the Metal includes, make threadgroup arrays shared between the fibers.
{ sed -n '/^static inline float smol_tg_sum/,/^}/p' kernels/smol_common.metal
  sed -n '/^struct q4_qsa_prep_args/,/^\/\/ ---.*MoE\|^\/\/ ---.*Engram/p' kernels/qwen4exp.metal
  sed -n '/^kernel void q4_qsa_attn_q8_gqa8(/,/^}/p' kernels/qwen4exp.metal
  cat kernels/qsa_paged.metal; } \
  | sed -E 's/^( +)threadgroup +(float|half4) +/\1static \2 /' > "$B/kernels_cpu.h"
CXX=${CXX:-g++}; F="-std=c++17 -O3 -g -Wall -Wno-attributes -Wno-unused-variable -I. -Isrc -Iinclude -I$B"
pids=()
$CXX $F ${SAN:-} tests/test_kv_pager.cpp -o "$B/test_kv_pager" -lpthread & pids+=($!)
$CXX $F tests/test_expert_resize.cpp -o "$B/test_expert_resize" & pids+=($!)
$CXX $F ${SAN:-} tests/test_expert_store.cpp -o "$B/test_expert_store" -lpthread & pids+=($!)
$CXX $F ${SAN:-} tests/test_hold.cpp -o "$B/test_hold" -lpthread & pids+=($!)
$CXX $F ${SAN:-} tests/test_talk_book.cpp -o "$B/test_talk_book" & pids+=($!)
$CXX $F tests/test_kernels.cpp -o "$B/test_kernels" -lpthread & pids+=($!)
for p in "${pids[@]}"; do wait "$p"; done
pids=()
for t in test_hold test_expert_store test_expert_resize test_kv_pager test_talk_book test_kernels; do "$B/$t" & pids+=($!); done
for p in "${pids[@]}"; do wait "$p"; done
