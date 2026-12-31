// Qwen Sparse Attention over a pool of K/V blocks (src/core/kv_pager.h).
//
// The model has an indexer beside each attention layer. It keeps one small key per block of 4 tokens, scores
// all blocks for a query and lets the query read only the best 512 of them, plus its own unfinished block.
//   score(q, block) = sum over 4 heads of max(0, dot(q_head, key_block))      (the constant factor is left out)
//   key_block       = rope(rmsnorm(mean of the block's 4 raw keys), position of its first token)
// Reference: QSAIndexer in mlx-lm (qwen4_exp/layers.py) and build_qsa_sel in llama.cpp (qwen4exp.cpp).

struct qsa_idx_args {
    int32_t n_heads;   // 4
    int32_t dim;       // 128
    int32_t rope_dim;  // 64
    int32_t pos0;
    int32_t T;
    int32_t ring;      // rows of raw keys kept: the running chunk and the block before it
    int32_t block;     // 4
    int32_t block0;    // first block that this chunk completes
    float   rope_base;
    float   eps;
};

// Raw index keys of the new tokens -> ring. Grid: (dim, T)
kernel void q4_qsa_idx_ring(
        constant qsa_idx_args & a [[buffer(0)]],
        device const float * raw  [[buffer(1)]],
        device float *       ring [[buffer(2)]],
        uint2 p [[thread_position_in_grid]]) {
    if ((int) p.x >= a.dim || (int) p.y >= a.T) return;
    ring[((a.pos0 + (int) p.y) % a.ring) * a.dim + (int) p.x] = raw[(int) p.y * a.dim + (int) p.x];
}

// One key per finished block, int8 with one scale per 32 numbers. Grid: (blocks, 1, 1) groups of (128, 1, 1)
kernel void q4_qsa_idx_pool(
        constant qsa_idx_args & a  [[buffer(0)]],
        device const float * ring  [[buffer(1)]],
        device const float * norm  [[buffer(2)]],
        device char *        codes [[buffer(3)]],
        device half *        scale [[buffer(4)]],
        uint   tg    [[threadgroup_position_in_grid]],
        ushort tid   [[thread_index_in_threadgroup]],
        ushort tiisg [[thread_index_in_simdgroup]],
        ushort sgitg [[simdgroup_index_in_threadgroup]]) {
    threadgroup float sh[8];
    threadgroup float sh_k[128];
    const int b = a.block0 + (int) tg;
    float v = 0.0f;
    for (int i = 0; i < a.block; ++i) v += ring[((b * a.block + i) % a.ring) * a.dim + (int) tid];
    v /= (float) a.block;
    const float ss = smol_tg_sum(v * v, sh, tiisg, sgitg, (a.dim + 31) / 32);
    sh_k[tid] = v * rsqrt(ss / (float) a.dim + a.eps) * norm[tid];
    threadgroup_barrier(mem_flags::mem_threadgroup);

    float k = sh_k[tid];
    const int half_r = a.rope_dim >> 1;
    if ((int) tid < a.rope_dim) {
        const int i = ((int) tid < half_r) ? (int) tid : ((int) tid - half_r);
        const float ang = (float) (b * a.block) * pow(a.rope_base, -2.0f * (float) i / (float) a.rope_dim);
        const float cs = cos(ang), sn = sin(ang);
        const float x0 = sh_k[i], x1 = sh_k[i + half_r];
        k = ((int) tid < half_r) ? (x0 * cs - x1 * sn) : (x0 * sn + x1 * cs);
    }
    const float amax = simd_max(fabs(k));
    const float inv  = amax > 0.0f ? (127.0f / amax) : 0.0f;
    codes[(int64_t) b * a.dim + tid] = (char) clamp(rint(k * inv), -127.0f, 127.0f);
    if (tiisg == 0) scale[(int64_t) b * (a.dim >> 5) + sgitg] = (half) (amax / 127.0f);
}

// Index queries: rmsnorm + rope. Grid: (n_heads, T, 1) groups of (128, 1, 1)
kernel void q4_qsa_idx_prep_q(
        constant qsa_idx_args & a [[buffer(0)]],
        device const float * raw  [[buffer(1)]],
        device const float * norm [[buffer(2)]],
        device float *       out  [[buffer(3)]],
        uint2  tg    [[threadgroup_position_in_grid]],
        ushort tid   [[thread_index_in_threadgroup]],
        ushort tiisg [[thread_index_in_simdgroup]],
        ushort sgitg [[simdgroup_index_in_threadgroup]]) {
    threadgroup float sh[8];
    threadgroup float sh_q[128];
    const int64_t row = ((int64_t) tg.y * a.n_heads + tg.x) * a.dim;
    const float v  = raw[row + tid];
    const float ss = smol_tg_sum(v * v, sh, tiisg, sgitg, (a.dim + 31) / 32);
    sh_q[tid] = v * rsqrt(ss / (float) a.dim + a.eps) * norm[tid];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float q = sh_q[tid];
    const int half_r = a.rope_dim >> 1;
    if ((int) tid < a.rope_dim) {
        const int i = ((int) tid < half_r) ? (int) tid : ((int) tid - half_r);
        const float ang = (float) (a.pos0 + (int) tg.y) * pow(a.rope_base, -2.0f * (float) i / (float) a.rope_dim);
        const float cs = cos(ang), sn = sin(ang);
        const float x0 = sh_q[i], x1 = sh_q[i + half_r];
        q = ((int) tid < half_r) ? (x0 * cs - x1 * sn) : (x0 * sn + x1 * cs);
    }
    out[row + tid] = q;
}

struct qsa_score_args { int32_t n_heads; int32_t dim; int32_t t0; int32_t stride; };

// Score of every block for the queries t0, t0 + 1, ... Grid: (blocks, queries), one thread per block
kernel void q4_qsa_idx_score(
        constant qsa_score_args & a [[buffer(0)]],
        device const float4 * q     [[buffer(1)]],
        device const char4 *  codes [[buffer(2)]],
        device const half *   scale [[buffer(3)]],
        device float *        out   [[buffer(4)]],
        uint2 p [[thread_position_in_grid]]) {
    const int n4 = a.dim >> 2;
    device const char4 *  k  = codes + (int64_t) p.x * n4;
    device const half *   ks = scale + (int64_t) p.x * (a.dim >> 5);
    device const float4 * qt = q + (int64_t) (a.t0 + (int) p.y) * a.n_heads * n4;
    float score = 0.0f;
    for (int h = 0; h < a.n_heads; ++h) {
        float s = 0.0f;
        for (int g = 0; g < n4; g += 8) {
            float d = 0.0f;
            for (int i = 0; i < 8; ++i) d += dot(qt[h * n4 + g + i], float4(k[g + i]));
            s += d * (float) ks[g >> 3];
        }
        score += max(s, 0.0f);
    }
    out[(int64_t) p.y * a.stride + p.x] = score;
}

// q4_qsa_prep_kv_q8 with one difference: rows[t] says where the token goes, its position only turns the key.
kernel void q4_qsa_prep_kv_q8_at(
        constant q4_qsa_prep_args & a [[buffer(0)]],
        device const float * k_in     [[buffer(1)]],
        device const float * v_in     [[buffer(2)]],
        device const float * k_norm   [[buffer(3)]],
        device char *        kc       [[buffer(4)]],
        device char *        vc       [[buffer(5)]],
        device half *        ks       [[buffer(6)]],
        device half *        vs       [[buffer(7)]],
        device const int32_t * rows   [[buffer(8)]],
        uint2  tg    [[threadgroup_position_in_grid]],
        ushort tid   [[thread_index_in_threadgroup]],
        ushort tiisg [[thread_index_in_simdgroup]],
        ushort sgitg [[simdgroup_index_in_threadgroup]]) {
    threadgroup float sh[8];
    threadgroup float sh_k[256];
    const int g = (int) tg.x;
    const int t = (int) tg.y;
    const int D = a.head_dim;
    const int kvw = a.n_kv_heads * D;
    const int ksw = kvw >> 5;
    const int64_t row = rows[t];

    device const float * kr = k_in + ((int64_t) t * a.n_kv_heads + g) * D;
    device const float * vr = v_in + ((int64_t) t * a.n_kv_heads + g) * D;
    const float kv = kr[tid];
    const float ss = smol_tg_sum(kv * kv, sh, tiisg, sgitg, (D + 31) / 32);
    const float sc = rsqrt(ss / (float) D + a.eps);
    sh_k[tid] = kv * sc * k_norm[tid];
    threadgroup_barrier(mem_flags::mem_threadgroup);

    float k_rot = sh_k[tid];
    const int half_r = a.rope_dim >> 1;
    if ((int) tid < a.rope_dim) {
        const int i = ((int) tid < half_r) ? (int) tid : ((int) tid - half_r);
        const float freq = pow(a.rope_base, -2.0f * (float) i / (float) a.rope_dim);
        const float ang = (float) (a.pos0 + t) * freq;
        const float cs = cos(ang), sn = sin(ang);
        const float x0 = sh_k[i], x1 = sh_k[i + half_r];
        k_rot = ((int) tid < half_r) ? (x0 * cs - x1 * sn) : (x0 * sn + x1 * cs);
    }

    const int blk = g * (D >> 5) + (int) sgitg;
    {
        const float amax = simd_max(fabs(k_rot));
        const float inv  = amax > 0.0f ? (127.0f / amax) : 0.0f;
        kc[row * kvw + g * D + tid] = (char) clamp(rint(k_rot * inv), -127.0f, 127.0f);
        if (tiisg == 0) ks[row * ksw + blk] = (half) (amax > 0.0f ? (amax / 127.0f) : 0.0f);
    }
    {
        const float vv   = vr[tid];
        const float amax = simd_max(fabs(vv));
        const float inv  = amax > 0.0f ? (127.0f / amax) : 0.0f;
        vc[row * kvw + g * D + tid] = (char) clamp(rint(vv * inv), -127.0f, 127.0f);
        if (tiisg == 0) vs[row * ksw + blk] = (half) (amax > 0.0f ? (amax / 127.0f) : 0.0f);
    }
}

struct qsa_sel_args {
    int32_t n_head;
    int32_t n_kv_heads;
    int32_t head_dim; // 256
    int32_t t0;       // first query of this pass
    float   scale;
};
struct qsa_sel_meta { int32_t off; int32_t n_rows; };

// q4_qsa_attn_q8 over a list of blocks: row j is list[off + j / 4] * 4 + j % 4.
kernel void q4_qsa_attn_q8_sel(
        constant qsa_sel_args & a [[buffer(0)]],
        device const float * Q    [[buffer(1)]],
        device const char *  kc   [[buffer(2)]],
        device const char *  vc   [[buffer(3)]],
        device const half *  ks   [[buffer(4)]],
        device const half *  vs   [[buffer(5)]],
        device const float * gate [[buffer(6)]],
        device float *       out  [[buffer(7)]],
        device const int32_t *      list [[buffer(8)]],
        device const qsa_sel_meta * meta [[buffer(9)]],
        uint2  tg    [[threadgroup_position_in_grid]],
        ushort tiisg [[thread_index_in_simdgroup]],
        ushort sgitg [[simdgroup_index_in_threadgroup]],
        ushort nsg   [[simdgroups_per_threadgroup]]) {
    threadgroup float sh_m[8], sh_s[8];
    threadgroup float sh_acc[8 * 256];

    const int h = (int) tg.x;
    const int t = a.t0 + (int) tg.y;
    const int D = a.head_dim;
    const int g = h / (a.n_head / a.n_kv_heads);
    const int kvw = a.n_kv_heads * D;
    const int ksw = kvw >> 5;
    const int n_rows = meta[t].n_rows;
    device const int32_t * ls = list + meta[t].off;
    const float LOG2E = 1.4426950408889634f;
    const float sc2 = a.scale * LOG2E;

    device const float4 * qp = (device const float4 *) (Q + ((int64_t) t * a.n_head + h) * D);
    const half4 q0 = half4(qp[tiisg]      * sc2);
    const half4 q1 = half4(qp[tiisg + 32] * sc2);

    const int sb0 = g * 8 + (tiisg >> 3);
    const int sb1 = g * 8 + 4 + (tiisg >> 3);

    float m = -INFINITY, s = 0.0f;
    float4 acc0 = 0.0f, acc1 = 0.0f;

    for (int j = (int) sgitg; j < n_rows; j += (int) nsg) {
        const int64_t row = (int64_t) ls[j >> 2] * 4 + (j & 3);
        device const char4 * kp = (device const char4 *) (kc + row * kvw + g * D);
        device const char4 * vp = (device const char4 *) (vc + row * kvw + g * D);
        const half sk0 = ks[row * ksw + sb0];
        const half sk1 = ks[row * ksw + sb1];
        const half sv0 = vs[row * ksw + sb0];
        const half sv1 = vs[row * ksw + sb1];

        const half4 hk0 = half4(kp[tiisg]) * sk0;
        const half4 hk1 = half4(kp[tiisg + 32]) * sk1;
        const float l = simd_sum(float(dot(q0, hk0)) + float(dot(q1, hk1)));

        const float4 v0 = float4(vp[tiisg]) * float(sv0);
        const float4 v1 = float4(vp[tiisg + 32]) * float(sv1);
        if (l > m) {
            const float cp = (m == -INFINITY) ? 0.0f : exp2(m - l);
            acc0 = acc0 * cp + v0;
            acc1 = acc1 * cp + v1;
            s = s * cp + 1.0f;
            m = l;
        } else {
            const float cj = exp2(l - m);
            acc0 += v0 * cj;
            acc1 += v1 * cj;
            s += cj;
        }
    }

    if (tiisg == 0) { sh_m[sgitg] = m; sh_s[sgitg] = s; }
    for (int c = 0; c < 4; ++c) {
        sh_acc[(int) sgitg * 256 + tiisg * 4 + c]        = acc0[c];
        sh_acc[(int) sgitg * 256 + (tiisg + 32) * 4 + c] = acc1[c];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (sgitg == 0) {
        float M = -INFINITY;
        for (int i = 0; i < (int) nsg; ++i) M = max(M, sh_m[i]);
        float S = 0.0f;
        float4 A0 = 0.0f, A1 = 0.0f;
        for (int i = 0; i < (int) nsg; ++i) {
            const float c = (sh_m[i] == -INFINITY) ? 0.0f : exp2(sh_m[i] - M);
            S += sh_s[i] * c;
            A0 += float4(sh_acc[i * 256 + tiisg * 4 + 0], sh_acc[i * 256 + tiisg * 4 + 1],
                         sh_acc[i * 256 + tiisg * 4 + 2], sh_acc[i * 256 + tiisg * 4 + 3]) * c;
            A1 += float4(sh_acc[i * 256 + (tiisg + 32) * 4 + 0], sh_acc[i * 256 + (tiisg + 32) * 4 + 1],
                         sh_acc[i * 256 + (tiisg + 32) * 4 + 2], sh_acc[i * 256 + (tiisg + 32) * 4 + 3]) * c;
        }
        const float inv_s = S > 0.0f ? (1.0f / S) : 0.0f;
        device const float4 * gp = (device const float4 *) (gate + ((int64_t) t * a.n_head + h) * D);
        device float4 *       op = (device float4 *)       (out  + ((int64_t) t * a.n_head + h) * D);
        op[tiisg]      = (A0 * inv_s) * (1.0f / (1.0f + exp(-gp[tiisg])));
        op[tiisg + 32] = (A1 * inv_s) * (1.0f / (1.0f + exp(-gp[tiisg + 32])));
    }
}

// q4_qsa_attn_q8_gqa8 over a list of blocks: the 8 heads of a group share one load of each row.
kernel void q4_qsa_attn_q8_gqa8_sel(
        constant qsa_sel_args & a [[buffer(0)]],
        device const float * Q    [[buffer(1)]],
        device const char *  kc   [[buffer(2)]],
        device const char *  vc   [[buffer(3)]],
        device const half *  ks   [[buffer(4)]],
        device const half *  vs   [[buffer(5)]],
        device const float * gate [[buffer(6)]],
        device float *       out  [[buffer(7)]],
        device const int32_t *      list [[buffer(8)]],
        device const qsa_sel_meta * meta [[buffer(9)]],
        uint2  tg    [[threadgroup_position_in_grid]],
        ushort tiisg [[thread_index_in_simdgroup]],
        ushort sgitg [[simdgroup_index_in_threadgroup]]) {
    threadgroup half4 sh_k[64];
    threadgroup half4 sh_v[64];

    const int g = (int) tg.x;
    const int t = a.t0 + (int) tg.y;
    const int D = a.head_dim;
    const int h = g * 8 + (int) sgitg;
    const int kvw = a.n_kv_heads * D;
    const int ksw = kvw >> 5;
    const int n_rows = meta[t].n_rows;
    device const int32_t * ls = list + meta[t].off;
    const float LOG2E = 1.4426950408889634f;
    const float sc2 = a.scale * LOG2E;

    device const float4 * qp = (device const float4 *)(Q + ((int64_t) t * a.n_head + h) * D);
    const half4 q0 = half4(qp[tiisg]      * sc2);
    const half4 q1 = half4(qp[tiisg + 32] * sc2);

    const int tid = (int) sgitg * 32 + (int) tiisg;

    float m = -INFINITY, s = 0.0f;
    float4 acc0 = 0.0f, acc1 = 0.0f;

    for (int j = 0; j < n_rows; ++j) {
        if (tid < 64) {
            const int64_t row = (int64_t) ls[j >> 2] * 4 + (j & 3);
            device const char4 * kp = (device const char4 *)(kc + row * kvw + g * D);
            device const char4 * vp = (device const char4 *)(vc + row * kvw + g * D);
            const int sb = g * 8 + (tid >> 3);
            sh_k[tid] = half4(kp[tid]) * ks[row * ksw + sb];
            sh_v[tid] = half4(vp[tid]) * vs[row * ksw + sb];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        const float l = simd_sum(float(dot(q0, sh_k[tiisg])) + float(dot(q1, sh_k[tiisg + 32])));
        const float4 v0 = float4(sh_v[tiisg]);
        const float4 v1 = float4(sh_v[tiisg + 32]);
        if (l > m) {
            const float cp = (m == -INFINITY) ? 0.0f : exp2(m - l);
            acc0 = acc0 * cp + v0;
            acc1 = acc1 * cp + v1;
            s = s * cp + 1.0f;
            m = l;
        } else {
            const float cj = exp2(l - m);
            acc0 += v0 * cj;
            acc1 += v1 * cj;
            s += cj;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    const float inv_s = s > 0.0f ? (1.0f / s) : 0.0f;
    device const float4 * gp = (device const float4 *)(gate + ((int64_t) t * a.n_head + h) * D);
    device float4 *       op = (device float4 *)      (out  + ((int64_t) t * a.n_head + h) * D);
    op[tiisg]      = (acc0 * inv_s) * (1.0f / (1.0f + exp(-gp[tiisg])));
    op[tiisg + 32] = (acc1 * inv_s) * (1.0f / (1.0f + exp(-gp[tiisg + 32])));
}
