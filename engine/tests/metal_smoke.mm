// On a real Mac: do the shaders compile, and do the new attention kernels give the same numbers as the old ones?
// Needs no model.  clang++ -std=c++17 -fobjc-arc -framework Metal -framework Foundation tests/metal_smoke.mm -o metal_smoke
//   metal_smoke SHADER_DIR        (the build/shaders folder: ggml_mv, smol_common, qwen4exp, qsa_paged)
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <dispatch/dispatch.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <string>
#include <unistd.h>
#include <vector>
#include "../src/core/routing.h"

static id<MTLDevice> dev; static id<MTLLibrary> lib; static id<MTLCommandQueue> queue;
static id<MTLBuffer> mk(size_t n) { return [dev newBufferWithLength:n options:MTLResourceStorageModeShared]; }
static id<MTLBuffer> rnd(size_t n, std::mt19937 & g, float mean = 0, float sd = 1) {
    std::normal_distribution<float> N(mean, sd); id<MTLBuffer> b = mk(n * 4); for (size_t i = 0; i < n; ++i) ((float *) b.contents)[i] = N(g); return b;
}
static id<MTLComputePipelineState> pipe(const char * n) {
    NSError * e = nil; id<MTLFunction> f = [lib newFunctionWithName:@(n)];
    id<MTLComputePipelineState> p = f ? [dev newComputePipelineStateWithFunction:f error:&e] : nil;
    if (!p) { printf("FAIL  pipeline %s: %s\n", n, e ? e.localizedDescription.UTF8String : "missing"); exit(1); }
    return p;
}
// The expert kernels are finished only with constants, as in MetalRuntime::pipe_mv_named(). The engine does that at the
// first token and stops when it fails; here it shows without a model.
static void pipe_mv(const char * n, bool split) {
    MTLFunctionConstantValues * cv = [MTLFunctionConstantValues new]; const int16_t nsg = 2, one = 1;
    [cv setConstantValue:&nsg type:MTLDataTypeShort atIndex:600];
    for (int i : {602, 603, 604}) [cv setConstantValue:&one type:MTLDataTypeShort atIndex:i];
    [cv setConstantValue:&split type:MTLDataTypeBool atIndex:605];
    NSError * e = nil; id<MTLFunction> f = [lib newFunctionWithName:@(n) constantValues:cv error:&e];
    id<MTLComputePipelineState> p = f ? [dev newComputePipelineStateWithFunction:f error:&e] : nil;
    if (!p) { printf("FAIL  pipeline %s: %s\n", n, e ? e.localizedDescription.UTF8String : "missing"); exit(1); }
    if (p.maxTotalThreadsPerThreadgroup < 64) { printf("FAIL  pipeline %s: only %d threads in a group, the engine uses 64\n", n, (int) p.maxTotalThreadsPerThreadgroup); exit(1); }
}
struct Step { const char * name; std::vector<uint8_t> args; std::vector<id<MTLBuffer>> bufs; MTLSize grid, group; bool threads; };
template <class T> static std::vector<uint8_t> raw(const T & t) { return std::vector<uint8_t>((const uint8_t *) &t, (const uint8_t *) &t + sizeof(t)); }
static bool run(const std::vector<Step> & steps) {
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    for (const auto & s : steps) {
        id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        [e setComputePipelineState:pipe(s.name)]; [e setBytes:s.args.data() length:s.args.size() atIndex:0];
        for (size_t i = 0; i < s.bufs.size(); ++i) [e setBuffer:s.bufs[i] offset:0 atIndex:i + 1];
        if (s.threads) [e dispatchThreads:s.grid threadsPerThreadgroup:s.group]; else [e dispatchThreadgroups:s.grid threadsPerThreadgroup:s.group];
        [e endEncoding];
    }
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [cb addCompletedHandler:^(id<MTLCommandBuffer>) { dispatch_semaphore_signal(done); }];
    [cb commit];
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC)) != 0) {
        const bool virt = strstr(dev.name.UTF8String, "Paravirtual") != nullptr; // the test machines of GitHub
        printf("%s  this graphics device (%s) does not finish its work\n", virt ? "SKIP" : "FAIL", dev.name.UTF8String);
        exit(virt ? 77 : 1);
    }
    if (cb.status == MTLCommandBufferStatusError) { printf("FAIL  command buffer: %s\n", cb.error.localizedDescription.UTF8String); exit(1); }
    return true;
}

// The exact mode of the engine keeps one command buffer open for a whole token and lets it wait for the SSD at every layer.
// macOS ends a command buffer that hangs for 5 s: does it add up the waits? 20 waits of 0.4 s are 8 s.
static void many_waits() {
    id<MTLSharedEvent> go = [dev newSharedEvent], done = [dev newSharedEvent];
    go.signaledValue = 0; done.signaledValue = 0;
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    for (uint64_t i = 1; i <= 20; ++i) { [cb encodeSignalEvent:go value:i]; [cb encodeWaitForEvent:done value:i]; }
    [cb commit];
    bool reached = true;
    for (uint64_t i = 1; i <= 20 && reached; ++i) {
        for (int t = 0; go.signaledValue < i && t < 5000; ++t) usleep(1000);
        reached = go.signaledValue >= i;
        usleep(400000);
        done.signaledValue = i;
    }
    done.signaledValue = 20;
    if (!reached && strstr(dev.name.UTF8String, "Paravirtual") != nullptr) { printf("SKIP  this graphics device (%s) does not finish its work\n", dev.name.UTF8String); exit(77); }
    if (!reached) { printf("FAIL  a command buffer with 20 waits of 0.4 s was stopped: %s\n", cb.error ? cb.error.localizedDescription.UTF8String : "no reason given"); exit(1); }
    [cb waitUntilCompleted];
    if (cb.status == MTLCommandBufferStatusError) { printf("FAIL  20 waits of 0.4 s: %s\n", cb.error.localizedDescription.UTF8String); exit(1); }
    printf("PASS  one command buffer may wait 20 times 0.4 s\n");
}

int main(int argc, char ** argv) { @autoreleasepool {
    if (argc < 2) { printf("usage: metal_smoke SHADER_DIR\n"); return 2; }
    dev = MTLCreateSystemDefaultDevice(); if (!dev) { printf("SKIP  no Metal device\n"); return 0; }
    queue = [dev newCommandQueue];
    std::string src; for (const char * f : {"ggml_mv", "smol_common", "qwen4exp", "qsa_paged"}) {
        NSString * s = [NSString stringWithContentsOfFile:[NSString stringWithFormat:@"%s/%s.metal", argv[1], f] encoding:NSUTF8StringEncoding error:nil];
        if (!s) { printf("FAIL  cannot read %s.metal\n", f); return 1; } src += s.UTF8String; src += "\n"; }
    MTLCompileOptions * o = [MTLCompileOptions new]; o.fastMathEnabled = YES; o.preprocessorMacros = @{@"GGML_METAL_EMBED_LIBRARY": @"1"};
    NSError * err = nil; lib = [dev newLibraryWithSource:@(src.c_str()) options:o error:&err];
    if (!lib) { printf("FAIL  shaders: %s\n", err.localizedDescription.UTF8String); return 1; }
    printf("PASS  all shaders compile (%s)\n", dev.name.UTF8String);
    for (const char * n : {"q4_qsa_idx_ring", "q4_qsa_idx_pool", "q4_qsa_idx_prep_q", "q4_qsa_idx_score", "q4_qsa_prep_kv_q8_at", "q4_qsa_attn_q8_sel", "q4_qsa_attn_q8_gqa8_sel", "q4_moe_mv_ind_iq1_m_fast"}) pipe(n);
    for (const char * n : {"q4_moe_mv_ind_iq1_m", "q4_moe_mv_ind_iq2_s", "q4_moe_mv_ind_iq3_s", "q4_moe_mv_ind_iq3_xxs", "q4_moe_mv_ind_iq1_s", "q4_moe_mv_ind_iq2_xxs", "q4_moe_mv_ind_iq2_xs",
                           "q4_moe_mv_ind_iq4_nl", "q4_moe_mv_ind_iq4_xs", "q4_moe_mv_ind_q2_K", "q4_moe_mv_ind_q3_K", "q4_moe_mv_ind_q4_K", "q4_moe_mv_ind_q5_K", "q4_moe_mv_ind_q6_K"}) pipe_mv(n, false);
    for (const char * n : {"q4_moe_mv_ind_iq1_m_split", "q4_moe_mv_ind_iq2_s_split", "q4_moe_mv_ind_iq3_s_split", "q4_moe_mv_ind_iq3_xxs_split"}) pipe_mv(n, true);
    printf("PASS  all new kernels build a pipeline\n");

    std::mt19937 g(4); const int NH = 16, KV = 2, D = 256; bool ok = true;
    for (int T : {5, 40}) {
        id<MTLBuffer> q = rnd((size_t) T * NH * 2 * D, g), k = rnd((size_t) T * KV * D, g), v = rnd((size_t) T * KV * D, g), qn = rnd(D, g, 1, .2f), kn = rnd(D, g, 1, .2f);
        id<MTLBuffer> Q = mk((size_t) T * NH * D * 4), gate = mk((size_t) T * NH * D * 4), out[2] = {mk((size_t) T * NH * D * 4), mk((size_t) T * NH * D * 4)};
        id<MTLBuffer> kc[2], vc[2], ks[2], vs[2]; const int slots = T / 4 + 9;
        for (int i = 0; i < 2; ++i) { kc[i] = mk((size_t) slots * 4 * 512); vc[i] = mk((size_t) slots * 4 * 512); ks[i] = mk((size_t) slots * 4 * 32); vs[i] = mk((size_t) slots * 4 * 32); }
        // The blocks lie in another order than their positions, as in a used pool.
        id<MTLBuffer> rows = mk((size_t) T * 4), list = mk((size_t) slots * 4), meta = mk((size_t) T * 8);
        for (int b = 0; b * 4 < T; ++b) ((int32_t *) list.contents)[b] = (b * 5 + 3) % slots;
        if (slots % 5 == 0) for (int b = 0; b * 4 < T; ++b) ((int32_t *) list.contents)[b] = slots - 1 - b;
        for (int t = 0; t < T; ++t) { ((int32_t *) rows.contents)[t] = ((int32_t *) list.contents)[t / 4] * 4 + t % 4; ((int32_t *) meta.contents)[2 * t] = 0; ((int32_t *) meta.contents)[2 * t + 1] = t + 1; }
        struct { int32_t nh, nkv, D, r, p, T; float base, eps; } pa = {NH, KV, D, 64, 0, T, 1e7f, 1e-6f};
        struct { int32_t nh, nkv, D, p, T; float s; } aa = {NH, KV, D, 0, T, 1.0f / 16};
        struct { int32_t nh, nkv, D, t0; float s; } sa = {NH, KV, D, 0, 1.0f / 16};
        const bool shared = T >= 16; const MTLSize G = MTLSizeMake(shared ? KV : NH, T, 1), W = MTLSizeMake(32, 8, 1), P = MTLSizeMake(256, 1, 1);
        run({{"q4_qsa_prep_q", raw(pa), {q, qn, Q, gate}, MTLSizeMake(NH, T, 1), P, false},
             {"q4_qsa_prep_kv_q8", raw(pa), {k, v, kn, kc[0], vc[0], ks[0], vs[0]}, MTLSizeMake(KV, T, 1), P, false},
             {"q4_qsa_prep_kv_q8_at", raw(pa), {k, v, kn, kc[1], vc[1], ks[1], vs[1], rows}, MTLSizeMake(KV, T, 1), P, false},
             {shared ? "q4_qsa_attn_q8_gqa8" : "q4_qsa_attn_q8", raw(aa), {Q, kc[0], vc[0], ks[0], vs[0], gate, out[0]}, G, W, false},
             {shared ? "q4_qsa_attn_q8_gqa8_sel" : "q4_qsa_attn_q8_sel", raw(sa), {Q, kc[1], vc[1], ks[1], vs[1], gate, out[1], list, meta}, G, W, false}});
        const float * a = (const float *) out[0].contents, * b = (const float *) out[1].contents; double worst = 0, size = 0; bool finite = true;
        for (size_t i = 0; i < (size_t) T * NH * D; ++i) { finite = finite && std::isfinite(a[i]) && std::isfinite(b[i]); worst = std::max(worst, (double) std::fabs(a[i] - b[i])); size = std::max(size, (double) std::fabs(a[i])); }
        const bool same = memcmp(a, b, (size_t) T * NH * D * 4) == 0, good = finite && size > 0 && worst < 1e-3 * size; ok = ok && good;
        printf("%s  attention over the pool, %d tokens: %s (largest difference %.2g of %.2g)\n", good ? "PASS" : "FAIL", T, same ? "the same bits" : "the same numbers", worst, size);
    }
    { // The index: scores against a plain calculation
        const int T = 24, H = 4, N = 128; id<MTLBuffer> rk = rnd((size_t) T * N, g), rq = rnd((size_t) T * H * N, g), kn = rnd(N, g, 1, .2f), qn = rnd(N, g, 1, .2f);
        id<MTLBuffer> ring = mk((size_t) 40 * N * 4), codes = mk((size_t) T / 4 * N), sc = mk((size_t) T / 4 * 8), Q = mk((size_t) T * H * N * 4), out = mk((size_t) T * T / 4 * 4);
        struct { int32_t h, d, r, p, T, ring, bl, b0; float base, eps; } ia = {H, N, 64, 0, T, 40, 4, 0, 1e7f, 1e-6f}; struct { int32_t h, d, t0, st; } sa = {H, N, 0, T / 4};
        run({{"q4_qsa_idx_ring", raw(ia), {rk, ring}, MTLSizeMake(N, T, 1), MTLSizeMake(N, 1, 1), true}, {"q4_qsa_idx_prep_q", raw(ia), {rq, qn, Q}, MTLSizeMake(H, T, 1), MTLSizeMake(N, 1, 1), false},
             {"q4_qsa_idx_pool", raw(ia), {ring, kn, codes, sc}, MTLSizeMake(T / 4, 1, 1), MTLSizeMake(N, 1, 1), false}, {"q4_qsa_idx_score", raw(sa), {Q, codes, sc, out}, MTLSizeMake(T / 4, T, 1), MTLSizeMake(64, 1, 1), true}});
        auto nr = [&](const std::vector<double> & x, id<MTLBuffer> w, double pos) { double s = 0; for (double e : x) s += e * e; s = 1 / std::sqrt(s / N + 1e-6); std::vector<double> y(N), z; for (int i = 0; i < N; ++i) y[i] = x[i] * s * ((float *) w.contents)[i]; z = y;
            for (int i = 0; i < 32; ++i) { const double a = pos * std::pow(1e7, -2.0 * i / 64); z[i] = y[i] * cos(a) - y[i + 32] * sin(a); z[i + 32] = y[i] * sin(a) + y[i + 32] * cos(a); } return z; };
        double worst = 0, size = 0;
        for (int t = 0; t < T; ++t) for (int b = 0; b < T / 4; ++b) { std::vector<double> m(N, 0.0); for (int i = 0; i < 4; ++i) for (int d = 0; d < N; ++d) m[d] += ((float *) rk.contents)[(b * 4 + i) * N + d] / 4.0; const auto key = nr(m, kn, b * 4); double want = 0;
            for (int h = 0; h < H; ++h) { std::vector<double> x(N); for (int d = 0; d < N; ++d) x[d] = ((float *) rq.contents)[(t * H + h) * N + d]; const auto y = nr(x, qn, t); double s = 0; for (int d = 0; d < N; ++d) s += y[d] * key[d]; want += std::max(s, 0.0); }
            worst = std::max(worst, std::fabs(want - ((float *) out.contents)[t * (T / 4) + b])); size = std::max(size, want); }
        const bool good = worst < 0.02 * size; ok = ok && good; printf("%s  block scores against a plain calculation (largest difference %.2g of %.2g)\n", good ? "PASS" : "FAIL", worst, size);
    }
    { // The router of the fast mode against the calculation of the exact mode: what is in memory, and how much of the weight
        const int E = 256, K = 8, LAYERS = 40; double worst = 0; bool same = true;
        std::vector<Step> steps; std::vector<id<MTLBuffer>> lg, map; id<MTLBuffer> slots = mk(K * 4), wts = mk(K * 4), miss = mk(LAYERS * K * 4), hit = mk(LAYERS * K * 4), dom = mk(LAYERS * K * 4), cnt = mk(4), cover = mk(LAYERS * 4);
        for (int il = 0; il < LAYERS; ++il) {
            lg.push_back(rnd(E, g, 0, 0.86f)); map.push_back(mk(E * 4));
            for (int e = 0; e < E; ++e) ((int32_t *) map[(size_t) il].contents)[e] = (int) (g() % 40) < il ? e : -1;
            struct { int32_t ne, topk, il, mh, etop; float dom_r, prior, wsc, top_p; int32_t min_k, eff_topk; } a = {E, K, il, 4, 0, 0, 0.4f, 1, 1, 4, K};
            steps.push_back({"q4_gpu_route_softmax", raw(a), {lg.back(), map.back(), slots, wts, miss, hit, dom, cnt, cover}, MTLSizeMake(1, 1, 1), MTLSizeMake(32, 1, 1), false});
        }
        run(steps);
        for (int il = 0; il < LAYERS; ++il) {
            const int32_t * m = (const int32_t *) map[(size_t) il].contents; int ex[16]; float w[16];
            auto here = [&](int e) { return m[e] >= 0; };
            const float c = smol::route_cover((const float *) lg[(size_t) il].contents, E, K, 0.4f, here, ex, w);
            worst = std::max(worst, (double) std::fabs(c - ((float *) cover.contents)[il]));
            for (int k = 0; k < K; ++k) same = same && ((const int32_t *) (here(ex[k]) ? hit : miss).contents)[il * K + k] == ex[k];
        }
        const bool good = same && worst < 1e-3; ok = ok && good;
        printf("%s  the router of the fast mode: %s experts, covered weight differs by %.2g at most\n", good ? "PASS" : "FAIL", same ? "the same" : "OTHER", worst);
    }
    many_waits();
    printf(ok ? "All checks passed\n" : "FAILED\n"); return ok ? 0 : 1;
} }
