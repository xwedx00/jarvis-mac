#!/usr/bin/env bash
# Tests that need neither a Mac nor a model. Needs g++ 13 or newer (for _Float16).
# test_moe_kernels also needs the sources of llama.cpp: LLAMA_DIR, or the folder scripts/build_engine.sh has fetched.
set -euo pipefail
cd "$(dirname "$0")/.."
B=${B:-build-tests}; mkdir -p "$B"
L=${LLAMA_DIR:-$(. ../scripts/versions.sh 2>/dev/null && echo "$PWD/../build/src/llama-$LLAMA_COMMIT" || true)}
# Kernel sources as C++: drop the Metal includes, make threadgroup arrays shared between the fibers.
{ sed -n '/^static inline float smol_tg_sum/,/^}/p' kernels/smol_common.metal
  sed -n '/^struct q4_qsa_prep_args/,/^\/\/ ---.*MoE\|^\/\/ ---.*Engram/p' kernels/qwen4exp.metal
  sed -n '/^kernel void q4_qsa_attn_q8_gqa8(/,/^}/p' kernels/qwen4exp.metal
  cat kernels/qsa_paged.metal; } \
  | sed -E 's/^( +)threadgroup +(float|half4) +/\1static \2 /' > "$B/kernels_cpu.h"
# The routers of the fast mode.
awk '/^struct q4_route_args/{f=1} /^struct q4_ind_mv_meta/{f=0} /^struct q4_route_batch_args/{f=1} /^struct q4_ind_mv_batch_meta/{f=0} f' kernels/qwen4exp.metal \
  | sed 's/ \[\[[a-z_]*([0-9]*)\]\]//; s/ \[\[[a-z_]*\]\]//' > "$B/route_kernels_cpu.h"
CXX=${CXX:-g++}; CC=${CC:-gcc}; F="-std=c++17 -O3 -g -Wall -Wno-attributes -Wno-unused-variable -I. -Isrc -Iinclude -I$B"
# Parts of the Objective-C++ files that are plain logic, cut out and run with an invented engine.
Q=src/archs/qwen4exp/qwen4exp_backend.mm
{ sed -n '/^    bool     late = false;/,/^    \/\/ Leave a lost step/p' $Q; sed -n '/^    const float \* eval(const int32_t/,/^    }$/p' $Q; } \
  | sed 's/@autoreleasepool//; s/ override {/ {/' > "$B/late_token.h"
{ sed -n '/^    std::atomic<long> want_cache_mib/,/^    \/\/ After errors macOS may refuse/p' tools/smol_server.mm
  sed -n '/^    smol::StateSnapshot  turn_kv;/,/^    }$/p; /^    bool snapshot_ok/p' tools/smol_server.mm; } > "$B/server_parts.h"
# The check on a real Mac (metal_smoke) has to know every expert kernel that the engine asks for.
for k in $(grep -o '"q4_moe_mv_ind_[A-Za-z0-9_]*"' $Q | grep -v '_batch"' | sort -u); do
  grep -q "$k" tests/metal_smoke.mm || { echo "FAILED: tests/metal_smoke.mm does not build $k"; exit 1; }
done
tests="test_routing test_late_token test_server_parts test_hold test_expert_store test_expert_resize test_kv_pager test_talk_book test_kernels"
pids=()
$CXX $F ${SAN:-} tests/test_kv_pager.cpp -o "$B/test_kv_pager" -lpthread & pids+=($!)
$CXX $F tests/test_expert_resize.cpp -o "$B/test_expert_resize" & pids+=($!)
$CXX $F ${SAN:-} tests/test_expert_store.cpp -o "$B/test_expert_store" -lpthread & pids+=($!)
$CXX $F ${SAN:-} tests/test_late_token.cpp -o "$B/test_late_token" & pids+=($!)
$CXX $F ${SAN:-} tests/test_server_parts.cpp -o "$B/test_server_parts" -lpthread & pids+=($!)
$CXX $F tests/test_routing.cpp -o "$B/test_routing" & pids+=($!)
$CXX $F ${SAN:-} tests/test_hold.cpp -o "$B/test_hold" -lpthread & pids+=($!)
$CXX $F ${SAN:-} tests/test_talk_book.cpp -o "$B/test_talk_book" & pids+=($!)
$CXX $F tests/test_kernels.cpp -o "$B/test_kernels" -lpthread & pids+=($!)
if [ -f "$L/ggml/src/ggml-metal/kernels/mul_mv.metal" ]; then
  G=$L/ggml/src; mkdir -p "$B/metal"; : > "$B/metal/metal_stdlib"
  { sed -n '/^constexpr constant static float kvalues_iq4nl_f/,/^};/p' "$G/ggml-metal/kernels/common.h"
    # from the first matrix kernel for K types to the last one for IQ types
    awk '/^template<int nr0, typename args_t>/{t=$0; next} /^void kernel_mul_mv_q2_K_f32_impl\(/{f=1} t!=""{if(f)print t; t=""} f{print} f&&/^kernel void kernel_mul_mv_iq4_xs_f32\(/{e=1} e&&/^}/{exit}' "$G/ggml-metal/kernels/mul_mv.metal"
    sed -n '/^struct smol_ew_args/,/^}/p; /^struct smol_moe_reduce_args/,/^}/p' kernels/smol_common.metal
    sed -n '/^struct q4_ind_mv_meta/,/^\/\/ ---.*Fused MoE/p' kernels/qwen4exp.metal; } \
    | sed 's/\[\[threadgroup(0)\]\]//' > "$B/moe_kernels_cpu.h"
  # What the engine passes: the struct of the arguments, the sizes of the groups, the names of the kernels.
  { echo 'struct BackendMvArgs {'; awk '/const size_t row = ggml_row_size\(wt, ne00\);/{f=1; getline; next} f&&/} a = {/{exit} f' "$Q"; echo '};'
    awk '/^    struct MVParams/{f=1} f&&/mv_ok\(ggml_type/{s=1} f&&!s{print} s&&/^    }$/{s=0} f&&/static MVParams mv_params/{m=1} m&&/^    }$/{exit}' src/core/metal_runtime.h
    sed -n '/^    static const char \* ind_mv_name(/,/^    }$/p' "$Q"; } > "$B/moe_engine_cpu.h"
  { $CC -O2 -w -ffunction-sections -fdata-sections -I"$L/ggml/include" -I"$G" -I"$G/ggml-cpu" -c "$G/ggml-quants.c" -o "$B/quants.o" &&
    $CXX $F -I"$B/metal" -I"$L/ggml/include" -I"$G" -I"$G/ggml-metal" tests/test_moe_kernels.cpp "$B/quants.o" -Wl,--gc-sections -o "$B/test_moe_kernels" -lm; } & pids+=($!)
  tests="$tests test_moe_kernels"
else
  echo "NOT TESTED: the expert kernels (test_moe_kernels). Set LLAMA_DIR to a copy of llama.cpp."
fi
for p in "${pids[@]}"; do wait "$p"; done
pids=()
for t in $tests; do "$B/$t" & pids+=($!); done
for p in "${pids[@]}"; do wait "$p"; done
