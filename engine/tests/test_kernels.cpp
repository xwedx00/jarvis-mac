// The Metal kernels of the paged attention, run on the CPU (tests/msl_cpu.h), with the real pager in between.
#include "tests/msl_cpu.h"
#include "kernels_cpu.h"
#undef kernel
#undef device
#undef constant
#undef threadgroup
#include "src/core/kv_pager.h"
#include <random>
#include <sys/mman.h>

using namespace smol;
static int checks = 0;
#define CHECK(c) do { ++checks; if (!(c)) { fprintf(stderr, "FAILED %s:%d: %s\n", __FILE__, __LINE__, #c); exit(1); } } while (0)

constexpr int NH = 16, NKV = 2, D = 256, R = 64, IH = 4, ID = 128, KVW = NKV * D, KSW = KVW / 32;
constexpr float BASE = 1e7f, EPS = 1e-6f;
using Vec = std::vector<float>;
template <class T> const float4 * f4(const T * p) { return (const float4 *) p; }

static ushort lane() { return (ushort) (msl::cur % 32); }
static ushort sg()   { return (ushort) (msl::cur / 32); }

struct Weights { Vec qn = Vec(D), kn = Vec(D), iqn = Vec(ID), ikn = Vec(ID); };
struct Inputs  { Vec q, k, v, ik, iq; int n; }; // projections of n tokens

static Inputs make_inputs(int n, std::mt19937 & g) {
    std::normal_distribution<float> N(0, 1);
    Inputs x; x.n = n;
    auto f = [&](Vec & a, size_t w) { a.resize((size_t) n * w); for (auto & e : a) e = N(g); };
    f(x.q, NH * 2 * D); f(x.k, KVW); f(x.v, KVW); f(x.ik, ID); f(x.iq, IH * ID);
    return x;
}

// ---- the reference, written from the published Python code, in double precision

static std::vector<double> norm_rope(const float * x, const Vec & w, int dim, double pos) {
    double ss = 0; for (int i = 0; i < dim; ++i) ss += (double) x[i] * x[i];
    const double sc = 1.0 / std::sqrt(ss / dim + EPS);
    std::vector<double> y(dim), o(dim);
    for (int i = 0; i < dim; ++i) o[i] = y[i] = x[i] * sc * w[i];
    for (int i = 0; i < R / 2; ++i) {
        const double a = pos * std::pow((double) BASE, -2.0 * i / R);
        o[i] = y[i] * std::cos(a) - y[i + R / 2] * std::sin(a);
        o[i + R / 2] = y[i] * std::sin(a) + y[i + R / 2] * std::cos(a);
    }
    return o;
}
static std::vector<double> ref_scores(const Inputs & x, const Weights & w, int pos) {
    std::vector<std::vector<double>> q;
    for (int h = 0; h < IH; ++h) q.push_back(norm_rope(&x.iq[(size_t) (pos * IH + h) * ID], w.iqn, ID, pos));
    std::vector<double> s((pos + 1) / 4);
    for (size_t b = 0; b < s.size(); ++b) {
        Vec m(ID, 0.0f);
        for (int i = 0; i < 4; ++i) for (int d = 0; d < ID; ++d) m[d] += x.ik[(b * 4 + i) * ID + d] / 4;
        const auto k = norm_rope(m.data(), w.ikn, ID, (double) b * 4);
        for (int h = 0; h < IH; ++h) { double d = 0; for (int i = 0; i < ID; ++i) d += q[h][i] * k[i]; s[b] += std::max(d, 0.0); }
    }
    return s;
}
static std::vector<double> ref_attention(const Inputs & x, const Weights & w, int pos, const std::vector<int> & seen) {
    std::vector<double> out((size_t) NH * D);
    for (int h = 0; h < NH; ++h) {
        const int g = h / (NH / NKV);
        const auto q = norm_rope(&x.q[((size_t) pos * NH + h) * 2 * D], w.qn, D, pos);
        std::vector<double> l; double mx = -1e300, sum = 0;
        for (int p : seen) {
            const auto k = norm_rope(&x.k[((size_t) p * NKV + g) * D], w.kn, D, p);
            double d = 0; for (int i = 0; i < D; ++i) d += q[i] * k[i];
            l.push_back(d / std::sqrt((double) D)); mx = std::max(mx, l.back());
        }
        for (size_t j = 0; j < seen.size(); ++j) {
            const double e = std::exp(l[j] - mx); sum += e;
            for (int i = 0; i < D; ++i) out[(size_t) h * D + i] += e * x.v[((size_t) seen[j] * NKV + g) * D + i];
        }
        for (int i = 0; i < D; ++i) out[(size_t) h * D + i] *= 1.0 / sum / (1.0 + std::exp(-(double) x.q[((size_t) pos * NH + h) * 2 * D + D + i]));
    }
    return out;
}

// ---- one attention layer, encoded in the order the engine uses

struct LayerSim {
    KvPagerConfig c; KvPager p; int ring_rows, passes = 0;
    std::vector<signed char> kc, vc, ic; std::vector<half> ks, vs, is; Vec ring;
    LayerSim(int slots, int topk, int max_tokens, int ubatch, const std::string & dir) {
        c.n_layers = 1; c.topk_blocks = topk; c.slots = slots; c.max_tokens = max_tokens; c.dir = dir; c.io_threads = 2;
        std::string err; if (!p.open(c, err)) { fprintf(stderr, "%s\n", err.c_str()); exit(1); }
        kc.resize((size_t) slots * 4 * KVW); vc.resize(kc.size()); ks.resize((size_t) slots * 4 * KSW); vs.resize(ks.size());
        const size_t nb = (size_t) max_tokens / 4 + 1; ic.resize(nb * ID); is.resize(nb * 4);
        ring_rows = ubatch + 16; ring.resize((size_t) ring_rows * ID);
        p.bind_kv(0, kc.data(), vc.data(), ks.data(), vs.data()); p.bind_index(0, ic.data(), is.data(), (int) nb);
    }
    // Returns [T, NH, D]. chosen: the token positions each query read.
    Vec eval(const Inputs & x, const Weights & w, int pos0, int T, std::vector<std::vector<int>> * chosen = nullptr) {
        Vec q((size_t) T * NH * D), gate(q.size()), out(q.size()), iq((size_t) T * IH * ID);
        std::vector<int32_t> rows((size_t) T), list((size_t) std::max(128, T) * (c.topk_blocks + 1) + T);
        std::vector<KvSelMeta> meta((size_t) T);
        CHECK(p.begin_eval(pos0, T, rows.data(), T));
        q4_qsa_prep_args qa{NH, NKV, D, R, pos0, T, BASE, EPS};
        const float * xq = &x.q[(size_t) pos0 * NH * 2 * D], * xk = &x.k[(size_t) pos0 * KVW], * xv = &x.v[(size_t) pos0 * KVW];
        for (uint t = 0; t < (uint) T; ++t) for (uint h = 0; h < NH; ++h)
            msl::run_group(D, [&](int i) { q4_qsa_prep_q(qa, xq, w.qn.data(), q.data(), gate.data(), {h, t}, (ushort) i, lane(), sg()); });
        for (uint t = 0; t < (uint) T; ++t) for (uint g = 0; g < NKV; ++g)
            msl::run_group(D, [&](int i) { q4_qsa_prep_kv_q8_at(qa, xk, xv, w.kn.data(), (char *) kc.data(), (char *) vc.data(), ks.data(), vs.data(), rows.data(), {g, t}, (ushort) i, lane(), sg()); });
        qsa_idx_args ia{IH, ID, R, pos0, T, ring_rows, 4, pos0 / 4, BASE, EPS};
        for (uint t = 0; t < (uint) T; ++t) for (uint d = 0; d < ID; ++d) q4_qsa_idx_ring(ia, &x.ik[(size_t) pos0 * ID], ring.data(), {d, t});
        for (uint b = 0; b < (uint) ((pos0 + T) / 4 - pos0 / 4); ++b)
            msl::run_group(ID, [&](int i) { q4_qsa_idx_pool(ia, ring.data(), w.ikn.data(), (char *) ic.data(), is.data(), b, (ushort) i, lane(), sg()); });
        for (uint t = 0; t < (uint) T; ++t) for (uint h = 0; h < IH; ++h)
            msl::run_group(ID, [&](int i) { q4_qsa_idx_prep_q(ia, &x.iq[(size_t) pos0 * IH * ID], w.iqn.data(), iq.data(), {h, t}, (ushort) i, lane(), sg()); });

        const bool all = p.all_visible(pos0, T);
        const int Q = all ? T : p.pass_queries(pos0, T, 128), nb = (pos0 + T) / 4;
        Vec sc((size_t) Q * std::max(nb, 1));
        for (int t0 = 0; t0 < T; t0 += Q) {
            const int n = std::min(Q, T - t0);
            if (all) CHECK(p.list_all(0, pos0, T, list.data(), meta.data()));
            else {
                qsa_score_args sa{IH, ID, t0, nb};
                for (uint i = 0; i < (uint) n; ++i) for (uint b = 0; b < (uint) nb; ++b) q4_qsa_idx_score(sa, f4(iq.data()), (const char4 *) ic.data(), is.data(), sc.data(), {b, i});
                CHECK(p.select(0, pos0, t0, n, sc.data(), nb, list.data(), meta.data()));
            }
            ++passes;
            qsa_sel_args aa{NH, NKV, D, t0, 1.0f / std::sqrt((float) D)};
            const auto * m = (const qsa_sel_meta *) meta.data();
            for (uint t = 0; t < (uint) n; ++t) {
                if (T >= 16) for (uint g = 0; g < NKV; ++g)
                    msl::run_group(256, [&](int) { q4_qsa_attn_q8_gqa8_sel(aa, q.data(), (char *) kc.data(), (char *) vc.data(), ks.data(), vs.data(), gate.data(), out.data(), list.data(), m, {g, t}, lane(), sg()); });
                else for (uint h = 0; h < NH; ++h)
                    msl::run_group(256, [&](int) { q4_qsa_attn_q8_sel(aa, q.data(), (char *) kc.data(), (char *) vc.data(), ks.data(), vs.data(), gate.data(), out.data(), list.data(), m, {h, t}, lane(), sg(), 8); });
            }
        }
        CHECK(p.end_eval());
        if (chosen) { // recompute from the scores what each query should have read
            for (int t = 0; t < T; ++t) {
                const int n = pos0 + t + 1, whole = n / 4;
                Vec s((size_t) std::max(whole, 1)); std::vector<int32_t> o((size_t) c.topk_blocks); Vec tmp;
                qsa_score_args sa{IH, ID, t, whole};
                for (uint b = 0; b < (uint) whole; ++b) q4_qsa_idx_score(sa, f4(iq.data()), (const char4 *) ic.data(), is.data(), s.data(), {b, 0});
                const int k = KvPager::topk(s.data(), whole, c.topk_blocks, tmp, o.data());
                std::vector<int> pos;
                for (int i = 0; i < k; ++i) for (int j = 0; j < 4; ++j) pos.push_back(o[i] * 4 + j);
                for (int j = whole * 4; j < n; ++j) pos.push_back(j);
                chosen->push_back(pos);
            }
        }
        return out;
    }
};

int main() {
    msl::stop_at_walls();
    char tmpl[] = "/tmp/kvkernXXXXXX"; const std::string dir = mkdtemp(tmpl);
    std::mt19937 g(5); std::normal_distribution<float> N(1.0f, 0.2f);
    Weights w; for (auto * a : {&w.qn, &w.kn, &w.iqn, &w.ikn}) for (auto & e : *a) e = N(g);

    // 1. With every block visible the new kernels give the very same bits as the original ones.
    {
        const int T = 21; const Inputs x = make_inputs(T, g);
        LayerSim s(300, 64, 1024, 512, dir);
        for (int chunk : {T, 5}) {
            s.p.reset();
            std::vector<signed char> kc((size_t) T * KVW), vc(kc.size()); std::vector<half> ks((size_t) T * KSW), vs(ks.size());
            Vec q((size_t) T * NH * D), gate(q.size()), want(q.size());
            for (int pos0 = 0; pos0 < T; pos0 += chunk) {
                const int n = std::min(chunk, T - pos0);
                q4_qsa_prep_args qa{NH, NKV, D, R, pos0, n, BASE, EPS}; q4_attn_args aa{NH, NKV, D, pos0, n, 1.0f / std::sqrt((float) D)};
                for (uint t = 0; t < (uint) n; ++t) for (uint h = 0; h < NH; ++h) msl::run_group(D, [&](int i) { q4_qsa_prep_q(qa, &x.q[(size_t) pos0 * NH * 2 * D], w.qn.data(), q.data(), gate.data(), {h, t}, (ushort) i, lane(), sg()); });
                for (uint t = 0; t < (uint) n; ++t) for (uint k = 0; k < NKV; ++k) msl::run_group(D, [&](int i) { q4_qsa_prep_kv_q8(qa, &x.k[(size_t) pos0 * KVW], &x.v[(size_t) pos0 * KVW], w.kn.data(), (char *) kc.data(), (char *) vc.data(), ks.data(), vs.data(), {k, t}, (ushort) i, lane(), sg()); });
                for (uint t = 0; t < (uint) n; ++t) {
                    if (n >= 16) for (uint k = 0; k < NKV; ++k) msl::run_group(256, [&](int) { q4_qsa_attn_q8_gqa8(aa, q.data(), (char *) kc.data(), (char *) vc.data(), ks.data(), vs.data(), gate.data(), want.data(), {k, t}, lane(), sg()); });
                    else for (uint h = 0; h < NH; ++h) msl::run_group(256, [&](int) { q4_qsa_attn_q8(aa, q.data(), (char *) kc.data(), (char *) vc.data(), ks.data(), vs.data(), gate.data(), want.data(), {h, t}, lane(), sg(), 8); });
                }
                const Vec got = s.eval(x, w, pos0, n);
                CHECK(memcmp(got.data(), want.data(), got.size() * 4) == 0);
            }
        }
    }

    // 2. Long run with a real choice of blocks: against the reference, with a small and a large pool, in different chunks.
    {
        const int n = 220, topk = 20; const Inputs x = make_inputs(n, g);
        LayerSim big(200, topk, 1024, 512, dir), small(topk + 18, topk, 1024, 512, dir), other(90, topk, 1024, 512, dir);
        std::vector<std::vector<int>> seen;
        Vec a, b, c;
        auto run = [&](LayerSim & s, std::vector<int> chunks, Vec & out, std::vector<std::vector<int>> * ch) {
            int pos = 0; size_t i = 0;
            while (pos < n) { const int T = std::min(chunks[i++ % chunks.size()], n - pos); const Vec o = s.eval(x, w, pos, T, ch); out.insert(out.end(), o.begin(), o.end()); pos += T; }
        };
        run(big, {30, 1, 1, 7, 33}, a, &seen);
        run(small, {30, 1, 1, 7, 33}, b, nullptr);
        CHECK(memcmp(a.data(), b.data(), a.size() * 4) == 0);        // the pool size changes nothing, not one bit
        printf("  small pool: %llu blocks moved out, %llu read back, %d passes instead of %d\n", (unsigned long long) small.p.stats().evictions, (unsigned long long) small.p.stats().read_blocks, small.passes, big.passes);
        CHECK(small.p.stats().evictions > 20 && small.p.stats().read_blocks > 50 && small.passes > big.passes);
        run(other, {17, 64}, c, nullptr);
        double worst = 0, off = 0, overlap = 0, total = 0, chunk_diff = 0;
        for (size_t i = 0; i < a.size(); ++i) chunk_diff = std::max(chunk_diff, (double) std::fabs(a[i] - c[i]));
        for (int p = 0; p < n; ++p) {
            const int whole = (p + 1) / 4;
            if (whole > topk) {
                const auto s = ref_scores(x, w, p);
                std::vector<int> o(whole); for (int i = 0; i < whole; ++i) o[i] = i;
                std::sort(o.begin(), o.end(), [&](int i, int j) { return s[i] > s[j]; });
                for (int i = 0; i < topk; ++i) { total++; overlap += std::count(seen[p].begin(), seen[p].end(), o[i] * 4) > 0; }
            }
            if (p % 11 && p < n - 2) continue;
            const auto want = ref_attention(x, w, p, seen[p]);
            double num = 0, den = 0;
            for (size_t i = 0; i < want.size(); ++i) { const double d = a[(size_t) p * NH * D + i] - want[i]; num += d * d; den += want[i] * want[i]; }
            off = std::sqrt(num / den); worst = std::max(worst, off);
        }
        printf("  output vs reference: worst relative error %.4f; same blocks chosen: %.2f%%; other chunking: max difference %.4f\n", worst, 100 * overlap / total, chunk_diff);
        CHECK(worst < 0.02);              // 8-bit keys and values against exact ones
        CHECK(overlap / total > 0.97);    // near ties at the cut may fall the other way with 8-bit index keys
        CHECK(chunk_diff < 0.02);
    }

    // 3. Rollback, then other tokens: the same as if the rejected ones had never been there.
    {
        const Inputs x = make_inputs(120, g); Inputs y = make_inputs(120, g);
        Inputs z = x; auto cut = [&](Vec & d, const Vec & s, size_t wdt) { std::copy(s.begin() + 103 * wdt, s.end(), d.begin() + 103 * wdt); };
        cut(z.q, y.q, NH * 2 * D); cut(z.k, y.k, KVW); cut(z.v, y.v, KVW); cut(z.ik, y.ik, ID); cut(z.iq, y.iq, IH * ID);
        LayerSim s(50, 16, 512, 512, dir), t(50, 16, 512, 512, dir);
        s.eval(x, w, 0, 101); s.eval(x, w, 101, 8); s.p.truncate(103);
        const Vec a = s.eval(z, w, 103, 8);
        t.eval(z, w, 0, 101); t.eval(z, w, 101, 2);
        const Vec b = t.eval(z, w, 103, 8);
        CHECK(memcmp(a.data(), b.data(), a.size() * 4) == 0);
    }

    // 4. The largest numbers: a full batch of 512 tokens, blocks at the end of a pool and an index for 1,048,576 tokens.
    {
        constexpr int T = 512, ALL = 1 << 20, LAST = ALL / 4 - 1; const Inputs x = make_inputs(T, g);
        // Only the pages that are used take memory. Behind the end: a crash.
        std::vector<std::pair<char *, size_t>> maps;
        auto space = [&](size_t bytes) {
            const size_t pg = (size_t) getpagesize(), len = (bytes + pg - 1) & ~(pg - 1);
            char * p = (char *) mmap(nullptr, len + pg, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
            CHECK(p != MAP_FAILED && mprotect(p, len, PROT_READ | PROT_WRITE) == 0);
            maps.push_back({p, len + pg}); return p + len - bytes;
        };
        struct Pool { char * kc, * vc; half * ks, * vs; };
        auto pool = [&](size_t rows) { return Pool{space(rows * KVW), space(rows * KVW), (half *) space(rows * KSW * 2), (half *) space(rows * KSW * 2)}; };
        const Pool a = pool(T), b = pool(ALL);
        Vec q((size_t) T * NH * D), gate(q.size()), want(q.size()), got(q.size());
        // The blocks from the end of the pool backwards, with gaps.
        std::vector<int32_t> list, rows((size_t) T); for (int i = 0; i < T / 4; ++i) list.push_back(LAST - i * 3);
        std::vector<qsa_sel_meta> meta; for (int t = 0; t < T; ++t) { rows[t] = list[t / 4] * 4 + t % 4; meta.push_back({0, t + 1}); }
        q4_qsa_prep_args qa{NH, NKV, D, R, 0, T, BASE, EPS};
        for (uint t : {0u, 100u, (uint) T - 1}) for (uint h = 0; h < NH; ++h) msl::run_group(D, [&](int i) { q4_qsa_prep_q(qa, x.q.data(), w.qn.data(), q.data(), gate.data(), {h, t}, (ushort) i, lane(), sg()); });
        for (uint t = 0; t < T; ++t) for (uint k = 0; k < NKV; ++k) {
            msl::run_group(D, [&](int i) { q4_qsa_prep_kv_q8(qa, x.k.data(), x.v.data(), w.kn.data(), a.kc, a.vc, a.ks, a.vs, {k, t}, (ushort) i, lane(), sg()); });
            msl::run_group(D, [&](int i) { q4_qsa_prep_kv_q8_at(qa, x.k.data(), x.v.data(), w.kn.data(), b.kc, b.vc, b.ks, b.vs, rows.data(), {k, t}, (ushort) i, lane(), sg()); });
        }
        q4_attn_args oa{NH, NKV, D, 0, T, 1.0f / 16}; qsa_sel_args na{NH, NKV, D, 0, 1.0f / 16};
        for (uint t : {0u, 100u, (uint) T - 1}) {
            for (bool shared : {true, false}) {
                std::fill(want.begin(), want.end(), 0.0f); std::fill(got.begin(), got.end(), 0.0f);
                for (uint h = 0; h < (uint) (shared ? NKV : NH); ++h) {
                    // The second pass of a batch counts from its first query: t0.
                    na.t0 = t >= 100 ? 100 : 0; const uint y = t - (uint) na.t0;
                    if (shared) {
                        msl::run_group(256, [&](int) { q4_qsa_attn_q8_gqa8(oa, q.data(), a.kc, a.vc, a.ks, a.vs, gate.data(), want.data(), {h, t}, lane(), sg()); });
                        msl::run_group(256, [&](int) { q4_qsa_attn_q8_gqa8_sel(na, q.data(), b.kc, b.vc, b.ks, b.vs, gate.data(), got.data(), list.data(), meta.data(), {h, y}, lane(), sg()); });
                    } else {
                        msl::run_group(256, [&](int) { q4_qsa_attn_q8(oa, q.data(), a.kc, a.vc, a.ks, a.vs, gate.data(), want.data(), {h, t}, lane(), sg(), 8); });
                        msl::run_group(256, [&](int) { q4_qsa_attn_q8_sel(na, q.data(), b.kc, b.vc, b.ks, b.vs, gate.data(), got.data(), list.data(), meta.data(), {h, y}, lane(), sg(), 8); });
                    }
                }
                CHECK(memcmp(got.data(), want.data(), got.size() * 4) == 0 && std::any_of(got.begin(), got.end(), [](float v) { return v != 0; }));
            }
        }
        // The last block of the index: made from a ring that wraps around, then scored as the last of all in the last query of a pass.
        const int ring_rows = T + 16; Vec ring((size_t) ring_rows * ID); char * codes = space((size_t) ALL / 4 * ID); half * scale = (half *) space((size_t) ALL / 4 * 8);
        qsa_idx_args ia{IH, ID, R, ALL - T, T, ring_rows, 4, (ALL - T) / 4, BASE, EPS};
        for (uint t = 0; t < T; ++t) for (uint d = 0; d < ID; ++d) q4_qsa_idx_ring(ia, x.ik.data(), ring.data(), {d, t});
        for (uint i : {0u, (uint) T / 4 - 1}) {
            msl::run_group(ID, [&](int l) { q4_qsa_idx_pool(ia, ring.data(), w.ikn.data(), codes, scale, i, (ushort) l, lane(), sg()); });
            Vec m(ID, 0.0f); for (int j = 0; j < 4; ++j) for (int d = 0; d < ID; ++d) m[d] += x.ik[(size_t) (i * 4 + j) * ID + d] / 4;
            const int at = (ALL - T) / 4 + (int) i; const auto k = norm_rope(m.data(), w.ikn, ID, at * 4.0);
            double num = 0, den = 0; for (int d = 0; d < ID; ++d) { const double e = codes[(size_t) at * ID + d] * (double) (float) scale[(size_t) at * 4 + d / 32] - k[d]; num += e * e; den += k[d] * k[d]; }
            CHECK(std::sqrt(num / den) < 0.03);
        }
        float * sc = (float *) space((size_t) 128 * (LAST + 1) * 4); float one = 0; const Vec iq = make_inputs(T, g).iq;
        qsa_score_args sa{IH, ID, T - 128, LAST + 1}, s1{IH, ID, T - 1, 1};
        q4_qsa_idx_score(sa, f4(iq.data()), (const char4 *) codes, scale, sc, {(uint) LAST, 127});
        q4_qsa_idx_score(s1, f4(iq.data()), (const char4 *) (codes + (size_t) LAST * ID), scale + (size_t) LAST * 4, &one, {0, 0});
        CHECK(sc[(size_t) 128 * (LAST + 1) - 1] == one && one > 0);
        for (auto & [p, n] : maps) munmap(p, n);
    }
    rmdir(dir.c_str());
    printf("kernels: %d checks passed\n", checks);
}
