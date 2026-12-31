// The kernels that compute all chosen experts in one dispatch (q4_moe_mv_ind_*), run on the CPU (tests/msl_cpu.h):
// the same bits as the kernels they replace (kernel_mul_mv_*_f32 of llama.cpp, one dispatch an expert), and the same
// numbers as llama.cpp's own dequantisation with a plain sum in double precision.
// The names, the arguments and the sizes of the groups are cut out of the engine's source by tests/run.sh.
#include "tests/msl_cpu.h"
#include "ggml-metal-impl.h"
#define thread
#define FOR_UNROLL(x) for (x)
static short FC_mul_mv_nsg = 2, FC_mul_mv_ne12 = 1, FC_mul_mv_r2 = 1, FC_mul_mv_r3 = 1;
static bool  FC_mul_mv_split = false;
#define GGML_COMMON_DECL_METAL
#define GGML_COMMON_IMPL_METAL
#include "ggml-common.h"
#include "moe_kernels_cpu.h"
#undef kernel
#undef device
#undef constant
#undef threadgroup
#undef thread
#include "ggml.h"
#include <algorithm>
#include <cstddef>
#include <random>
#include <string>
#include <sys/mman.h>
#include <unistd.h>
#include "moe_engine_cpu.h" // BackendMvArgs, MVParams, mv_params(), ind_mv_name
const char * ggml_type_name(enum ggml_type) { return "?"; } // for the message in mv_params()

static int checks = 0;
static const char * now = "";
#define CHECK(c) do { ++checks; if (!(c)) { fprintf(stderr, "FAILED %s:%d (%s): %s\n", __FILE__, __LINE__, now, #c); exit(1); } } while (0)

// setBytes copies the engine's struct into the kernel's.
using K = ggml_metal_kargs_mul_mv;
static_assert(sizeof(BackendMvArgs) == sizeof(K));
#define SAME(f) static_assert(offsetof(BackendMvArgs, f) == offsetof(K, f) && sizeof(BackendMvArgs::f) == sizeof(K::f))
SAME(ne00); SAME(ne01); SAME(ne02); SAME(nb00); SAME(nb01); SAME(nb02); SAME(nb03); SAME(ne10); SAME(ne11); SAME(ne12);
SAME(nb10); SAME(nb11); SAME(nb12); SAME(nb13); SAME(ne0); SAME(ne1); SAME(nr0); SAME(r2); SAME(r3);

using IndFn = void (*)(K &, const char *, const char *, char *, const int32_t *, q4_ind_mv_meta &, char *, uint3, ushort, ushort);
using OldFn = std::function<void(K &, const char *, const char *, char *, char *, uint3, ushort, ushort)>;
struct Type { ggml_type t; const char * name; size_t block; int per_block; IndFn ind; OldFn old; void (*to_float)(const void *, float *, int64_t); IndFn split; };

#define OLD_SHMEM(X) [](K & a, const char * w, const char * x, char * y, char * m, uint3 g, ushort i, ushort s) { kernel_mul_mv_##X##_f32(a, w, x, y, m, g, i, s); }
#define OLD_PLAIN(X) [](K & a, const char * w, const char * x, char * y, char *, uint3 g, ushort i, ushort s) { kernel_mul_mv_##X##_f32(a, w, x, y, g, i, s); }
#define REF(X) extern "C" void dequantize_row_##X(const void *, float *, int64_t);
REF(q2_K) REF(q3_K) REF(q4_K) REF(q5_K) REF(q6_K) REF(iq1_s) REF(iq1_m) REF(iq2_xxs) REF(iq2_xs) REF(iq2_s) REF(iq3_xxs) REF(iq3_s) REF(iq4_nl) REF(iq4_xs)
#define TYPE(E, X, N, OLD, SPLIT) {GGML_TYPE_##E, #X, sizeof(block_##X), N, q4_moe_mv_ind_##X, OLD(X), dequantize_row_##X, SPLIT}
static const std::vector<Type> types = {
    TYPE(IQ1_S, iq1_s, 256, OLD_PLAIN, nullptr),     TYPE(IQ1_M, iq1_m, 256, OLD_PLAIN, q4_moe_mv_ind_iq1_m_split),
    TYPE(IQ2_XXS, iq2_xxs, 256, OLD_SHMEM, nullptr), TYPE(IQ2_XS, iq2_xs, 256, OLD_SHMEM, nullptr),
    TYPE(IQ2_S, iq2_s, 256, OLD_SHMEM, q4_moe_mv_ind_iq2_s_split),
    TYPE(IQ3_XXS, iq3_xxs, 256, OLD_SHMEM, q4_moe_mv_ind_iq3_xxs_split), TYPE(IQ3_S, iq3_s, 256, OLD_SHMEM, q4_moe_mv_ind_iq3_s_split),
    TYPE(IQ4_NL, iq4_nl, 32, OLD_SHMEM, nullptr),    TYPE(IQ4_XS, iq4_xs, 256, OLD_SHMEM, nullptr),
    TYPE(Q2_K, q2_K, 256, OLD_PLAIN, nullptr), TYPE(Q3_K, q3_K, 256, OLD_PLAIN, nullptr), TYPE(Q4_K, q4_K, 256, OLD_PLAIN, nullptr),
    TYPE(Q5_K, q5_K, 256, OLD_PLAIN, nullptr), TYPE(Q6_K, q6_K, 256, OLD_PLAIN, nullptr),
};

static std::mt19937 rng(11);

// Any bits are a valid block, except where they are a 16-bit float: those must be finite.
static void random_rows(const Type & t, char * w, size_t bytes) {
    for (size_t i = 0; i + 4 <= bytes; i += 4) { const uint32_t r = rng(); memcpy(w + i, &r, 4); }
    for (size_t i = bytes & ~(size_t) 3; i < bytes; ++i) w[i] = (char) rng();
    std::uniform_real_distribution<float> U(0.002f, 0.03f);
    auto d = [&](half & x) { x = (half) U(rng); };
    for (size_t b = 0; b + t.block <= bytes; b += t.block) switch (t.t) {
        case GGML_TYPE_Q2_K: d(((block_q2_K *) (w + b))->d); d(((block_q2_K *) (w + b))->dmin); break;
        case GGML_TYPE_Q3_K: d(((block_q3_K *) (w + b))->d); break;
        case GGML_TYPE_Q4_K: d(((block_q4_K *) (w + b))->d); d(((block_q4_K *) (w + b))->dmin); break;
        case GGML_TYPE_Q5_K: d(((block_q5_K *) (w + b))->d); d(((block_q5_K *) (w + b))->dmin); break;
        case GGML_TYPE_Q6_K: d(((block_q6_K *) (w + b))->d); break;
        case GGML_TYPE_IQ1_M: { uint16_t * sc = (uint16_t *) ((block_iq1_m *) (w + b))->scales; sc[3] = (uint16_t) ((sc[3] & 0x0fff) | 0x2000); break; } // 4 bits of the scale in each of 4 words
        default: d(*(half *) (w + b)); break; // d comes first in the others
    }
}

// Expert weights in address space of more than 4 GiB. The last expert ends where the memory ends: reading past it is a crash.
struct Bank {
    const Type & t; int ne00, ne01, slots; size_t row, bytes, len; char * map, * base;
    Bank(const Type & t, int ne00, int ne01, const std::vector<int> & fill) : t(t), ne00(ne00), ne01(ne01) {
        row = (size_t) ne00 / t.per_block * t.block; bytes = row * ne01;
        slots = (int) (((size_t) 5 << 30) / bytes) + 1;
        const size_t pg = (size_t) getpagesize(); len = (bytes * slots + pg - 1) & ~(pg - 1);
        map = (char *) mmap(nullptr, len + pg, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
        CHECK(map != MAP_FAILED && mprotect(map, len, PROT_READ | PROT_WRITE) == 0);
        base = map + len - bytes * slots;
        for (int s : fill) random_rows(t, at(s), bytes);
    }
    ~Bank() { munmap(map, len + getpagesize()); }
    int last() const { return slots - 1; }
    char * at(int s) const { return base + bytes * (s < 0 ? last() : s); } // -1 in `fill`: the last one
};

static K kargs(const Bank & w, int nr0) {
    const BackendMvArgs a = {w.ne00, w.ne01, 1, w.t.block, w.row, w.row * w.ne01, w.row * w.ne01, w.ne00, 1, 1, 4,
                             (uint64_t) w.ne00 * 4, (uint64_t) w.ne00 * 4, (uint64_t) w.ne00 * 4, w.ne01, 1, nr0, 1, 1};
    K k; memcpy(&k, &a, sizeof(k)); return k;
}
// The memory of a threadgroup starts with anything in it, and nothing may be written behind it.
template <class F> static void groups(int64_t ng, int nz, size_t smem, F f) {
    const size_t n = std::max<size_t>((smem + 15) & ~(size_t) 15, 16);
    std::vector<uint64_t> mem(n / 8 + 64);
    for (int z = 0; z < nz; ++z) for (int64_t g = 0; g < ng; ++g) {
        memset(mem.data(), 0x7f, mem.size() * 8);
        msl::run_group(32 * FC_mul_mv_nsg, [&](int i) { f((char *) mem.data(), uint3{(uint) g, 0, (uint) z}, (ushort) (i % 32), (ushort) (i / 32)); });
        for (size_t i = n / 8; i < mem.size(); ++i) CHECK(mem[i] == 0x7f7f7f7f7f7f7f7full);
    }
}
constexpr float EMPTY = -12345.0f; // what lies in the output before
static void run_ind(const Bank & w, bool split, const float * x, size_t stride, const std::vector<int32_t> & slots, std::vector<float> & y) {
    const auto p = mv_params(w.t.t, w.ne00);
    const int nr0 = split ? 8 : p.nr0; FC_mul_mv_nsg = (short) p.nsg; FC_mul_mv_split = split;
    K a = kargs(w, nr0); q4_ind_mv_meta m{w.bytes, stride};
    y.assign(slots.size() * w.ne01 + 64, EMPTY);
    groups((w.ne01 + nr0 * p.nsg - 1) / (nr0 * p.nsg), (int) slots.size(), p.smem, [&](char * mem, uint3 g, ushort i, ushort s) {
        (split ? w.t.split : w.t.ind)(a, w.base, (const char *) x, (char *) y.data(), slots.data(), m, mem, g, i, s); });
    FC_mul_mv_split = false;
    for (size_t i = slots.size() * w.ne01; i < y.size(); ++i) CHECK(y[i] == EMPTY); // nothing behind the last row
}
static void run_old(const Bank & w, int slot, const float * x, float * y) {
    const auto p = mv_params(w.t.t, w.ne00); FC_mul_mv_nsg = (short) p.nsg;
    K a = kargs(w, p.nr0);
    groups((w.ne01 + p.nr0 * p.nsg - 1) / (p.nr0 * p.nsg), 1, p.smem, [&](char * mem, uint3 g, ushort i, ushort s) {
        w.t.old(a, w.at(slot), (const char *) x, (char *) y, mem, g, i, s); });
}
// Largest difference to the plain calculation, as a part of the largest number that a row could give.
static double off_reference(const Bank & w, int slot, const float * x, const float * y) {
    std::vector<float> f((size_t) w.ne00); double worst = 0;
    for (int r = 0; r < w.ne01; ++r) {
        w.t.to_float(w.at(slot) + w.row * r, f.data(), w.ne00);
        double s = 0, n = 0; for (int i = 0; i < w.ne00; ++i) { s += (double) f[i] * x[i]; n += std::fabs((double) f[i] * x[i]); }
        worst = std::max(worst, std::fabs(s - y[r]) / (n + 1e-30));
    }
    return worst;
}

int main() {
    msl::stop_at_walls();
    std::normal_distribution<float> N(0, 1);
    auto noise = [&](size_t n) { std::vector<float> v(n); for (auto & e : v) e = N(rng); return v; };
    constexpr int EMBD = 2048, FF = 512, TOPK = 8;
    double worst = 0, worst_split = 0;
    for (const Type & t : types) {
        now = t.name;
        const std::string want = std::string("q4_moe_mv_ind_") + t.name;
        CHECK(ind_mv_name(t.t, false) && want == ind_mv_name(t.t, false));
        CHECK(t.split ? want + "_split" == ind_mv_name(t.t, true) : ind_mv_name(t.t, true) == nullptr);

        // Gate and up: all experts read the same input. Down: each reads its own.
        const Bank gate(t, EMBD, FF, {0, 5, 77, -1}), up(t, EMBD, FF, {0, 5, 77, -1}), down(t, FF, EMBD, {0, 5, 77, -1});
        CHECK((uint64_t) gate.last() * gate.bytes > (4ull << 30) && (uint64_t) down.last() * down.bytes > (4ull << 30));
        const std::vector<float> x = noise(EMBD), shexp = noise(EMBD), sg = noise(1);
        // Slots of the three banks. The last ones have other numbers in gate/up and in down, so they are kept apart.
        const int L = -2; // stands for the last slot
        for (const std::vector<int> & pick : {std::vector<int>{5, L, 0, 77, 77, 0, 5, L}, {L, -1, 5, -1, 0, -1, -1, 77}, {-1, -1, -1, -1, -1, -1, -1, -1}, {L}}) {
            const int nk = (int) pick.size();
            auto in = [&](const Bank & b) { std::vector<int32_t> s; for (int p : pick) s.push_back(p == L ? b.last() : p); return s; };
            std::vector<float> g, u, y, h((size_t) nk * FF, EMPTY);
            run_ind(gate, false, x.data(), 0, in(gate), g); run_ind(up, false, x.data(), 0, in(up), u);
            smol_ew_args ea{nk * FF, 0, 0, 0};
            for (uint i = 0; i < (uint) (nk * FF); ++i) smol_silu_mul(ea, g.data(), u.data(), h.data(), i);
            run_ind(down, false, h.data(), FF * 4, in(down), y);

            // The way before: only the experts that are there, one dispatch each, in the order of their numbers.
            std::vector<int32_t> rows((size_t) nk, -1); std::vector<int> order;
            for (int k = nk - 1; k >= 0; --k) if (pick[k] != -1) { rows[k] = (int32_t) order.size(); order.push_back(k); }
            std::vector<float> og(order.size() * FF + 1), ou(og), oh(og), oy(order.size() * EMBD + 1);
            for (size_t r = 0; r < order.size(); ++r) {
                const int k = order[r];
                float * gr = &og[r * FF], * ur = &ou[r * FF], * hr = &oh[r * FF], * yr = &oy[r * EMBD];
                run_old(gate, in(gate)[k], x.data(), gr); run_old(up, in(up)[k], x.data(), ur);
                smol_ew_args e1{FF, 0, 0, 0}; for (uint i = 0; i < FF; ++i) smol_silu_mul(e1, gr, ur, hr, i);
                run_old(down, in(down)[k], hr, yr);
                CHECK(memcmp(gr, &g[(size_t) k * FF], FF * 4) == 0);
                CHECK(memcmp(ur, &u[(size_t) k * FF], FF * 4) == 0);
                CHECK(memcmp(yr, &y[(size_t) k * EMBD], EMBD * 4) == 0);
                if (r < 2) worst = std::max({worst, off_reference(gate, in(gate)[k], x.data(), gr), off_reference(down, in(down)[k], hr, yr)});
            }
            for (int k = 0; k < nk; ++k) if (pick[k] == -1) { // a missing expert: its rows stay as they were
                CHECK(std::all_of(&g[(size_t) k * FF], &g[(size_t) k * FF] + FF, [](float v) { return v == EMPTY; }));
                CHECK(std::all_of(&y[(size_t) k * EMBD], &y[(size_t) k * EMBD] + EMBD, [](float v) { return v == EMPTY; }));
                std::fill(&y[(size_t) k * EMBD], &y[(size_t) k * EMBD] + EMBD, NAN); // and nobody may read them
            }
            // The sum over the experts, with weights and with the shared expert.
            std::vector<float> wts; for (int k = 0; k < nk; ++k) wts.push_back(k == 2 ? 0.0f : std::fabs(N(rng)));
            for (int has : {0, 1}) {
                std::vector<float> a(EMBD), b(EMBD); const std::vector<int32_t> sl = in(down);
                q4_ind_red_args ra{EMBD, nk, has}; smol_moe_reduce_args oa{EMBD, nk, 1, has};
                for (uint d = 0; d < EMBD; ++d) q4_moe_reduce_ind(ra, y.data(), sl.data(), wts.data(), shexp.data(), sg.data(), a.data(), d);
                for (uint d = 0; d < EMBD; ++d) smol_moe_reduce(oa, oy.data(), wts.data(), rows.data(), shexp.data(), sg.data(), b.data(), {d, 0});
                CHECK(memcmp(a.data(), b.data(), EMBD * 4) == 0);
                CHECK(std::all_of(a.begin(), a.end(), [](float v) { return std::isfinite(v); }));
            }
            if (t.split && nk == TOPK) { // half the groups with twice the rows, only for rows of 512
                std::vector<float> z; run_ind(down, true, h.data(), FF * 4, in(down), z);
                for (int k = 0; k < nk; ++k) for (int i = 0; i < EMBD; ++i) {
                    const size_t at = (size_t) k * EMBD + i;
                    if (pick[k] == -1) CHECK(z[at] == EMPTY);
                    else worst_split = std::max(worst_split, (double) std::fabs(z[at] - y[at]) / (1e-3 + std::fabs(y[at])));
                }
            }
        }
        { // A number of rows that doesn't fill the last group: nothing is written behind the last row.
            const Bank odd(t, 512, 37, {0, 1, 2}); const std::vector<float> in = noise(3 * 512);
            std::vector<float> y; run_ind(odd, false, in.data(), 512 * 4, {1, 0, -1}, y);
            CHECK(std::all_of(&y[74], &y[74] + 37, [](float v) { return v == EMPTY; }));
            for (int k = 0; k < 2; ++k) worst = std::max(worst, off_reference(odd, 1 - k, &in[(size_t) k * 512], &y[(size_t) k * 37]));
        }
    }
    printf("  %zu types; largest difference to a plain calculation %.2g, split rows to whole rows %.2g\n", types.size(), worst, worst_split);
    CHECK(worst < 1e-5); CHECK(worst_split < 1e-2);
    printf("expert kernels: %d checks passed\n", checks);
}
