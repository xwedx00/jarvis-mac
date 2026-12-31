// Which experts a token gets: the choice between exact and fast, and the two router kernels against core/routing.h.
// route_kernels_cpu.h is cut out of kernels/qwen4exp.metal by tests/run.sh.
#include "core/routing.h"
#include <random>
#include <set>
#include "tests/msl_cpu.h" // last: it defines words such as `constant`
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAILED %s:%d: %s\n", __FILE__, __LINE__, #c); exit(1); } } while (0)

using atomic_int = int;
enum { memory_order_relaxed };
static void atomic_fetch_add_explicit(int * a, int v, int) { *a += v; }
static int simd_min(int v) { return (int) -simd_max((float) -v); } // the numbers here are small enough for a float
static float simd_broadcast(float v, int lane) { return msl::simd_from(v, lane); }
static int   simd_broadcast(int v, int lane) { return (int) msl::simd_from((float) v, lane); }
#include "route_kernels_cpu.h"

using namespace smol;
static constexpr int E = 256, K = 8, LAYERS = 3, T = 4;

static void kernels() {
    std::mt19937 g(3);
    std::normal_distribution<float> N(0, 0.86f);
    float worst = 0;
    for (int round = 0; round < 600; ++round) {
        std::vector<float> lg(E * T);
        for (auto & x : lg) x = round % 7 == 6 ? std::round(N(g)) : N(g); // sometimes many are equal
        std::vector<int32_t> map(E, -1);
        const int in = round % 5 == 4 ? (int) (g() % 4) : (int) (g() % (E + 1)); // sometimes hardly anything is in memory
        for (int i = 0; i < in; ++i) { const int e = (int) (g() % E); map[(size_t) e] = 1000 + e; }
        const float prior = round % 3 == 2 ? 0.0f : 0.4f;
        const int layer = round % LAYERS;
        auto here = [&](int e) { return map[(size_t) e] >= 0; };

        std::vector<int32_t> slots(K), miss(LAYERS * K, -7), hit(LAYERS * K, -7), dom(LAYERS * K, -7); std::vector<float> wts(K), cover(LAYERS, -7.0f);
        int n_dom = 0;
        q4_route_args a{E, K, layer, 4, 0, 0.0f, prior, 2.5f, 1.0f, 4, K};
        msl::run_group(32, [&](int i) { q4_gpu_route_softmax(a, lg.data(), map.data(), slots.data(), wts.data(), miss.data(), hit.data(), dom.data(), &n_dom, cover.data(), (ushort) i); });
        std::vector<int32_t> bs(K * T), bm(LAYERS * T * K, -7), bh(LAYERS * T * K, -7); std::vector<float> bw(K * T), bc(LAYERS * T, -7.0f);
        q4_route_batch_args ba{E, K, layer, T, 4, prior, 2.5f, 1.0f, 4, K};
        for (uint t = 0; t < T; ++t) msl::run_group(32, [&](int i) { q4_gpu_route_softmax_batch(ba, lg.data(), map.data(), bs.data(), bw.data(), bm.data(), bh.data(), bc.data(), uint3{t, 0, 0}, (ushort) i); });

        for (int t = 0; t < T; ++t) {
            int ex[16]; float w[16];
            const float want = route_cover(&lg[(size_t) t * E], E, K, prior, here, ex, w);
            const int32_t * h = &bh[(size_t) (layer * T + t) * K], * m = &bm[(size_t) (layer * T + t) * K];
            if (t == 0) {
                CHECK(memcmp(&hit[(size_t) layer * K], h, K * 4) == 0 && memcmp(&miss[(size_t) layer * K], m, K * 4) == 0);
                CHECK(memcmp(slots.data(), bs.data(), K * 4) == 0 && memcmp(wts.data(), bw.data(), K * 4) == 0 && cover[(size_t) layer] == bc[(size_t) layer * T]);
            }
            for (int k = 0; k < K; ++k) CHECK((here(ex[k]) ? h : m)[k] == ex[k] && (here(ex[k]) ? m : h)[k] == -1);
            worst = std::max(worst, std::fabs(want - bc[(size_t) (layer * T + t)]));
        }
        for (int l = 0; l < LAYERS; ++l) if (l != layer) CHECK(cover[(size_t) l] == -7.0f && bc[(size_t) l * T] == -7.0f); // the other layers' numbers stay
    }
    CHECK(worst < 1e-6f);
}

static void keep() {
    std::mt19937 g(4);
    std::normal_distribution<float> N(0, 0.86f);
    for (int round = 0; round < 20000; ++round) {
        std::vector<float> lg(E); for (auto & x : lg) x = N(g);
        const unsigned full = g() % 100;
        std::vector<char> in(E); for (auto & x : in) x = g() % 100 < full;
        auto here = [&](int e) { return in[(size_t) e] != 0; };
        const float share = (float[]) {0.0f, 0.05f, 0.10f, 0.15f, 2.0f}[g() % 5];
        int all[16], ex[16]; float w0[16], w[16];
        const float c = route_cover(lg.data(), E, K, 0.4f, here, all, w0);
        float sum = 0, got = 0; for (int k = 0; k < K; ++k) { sum += w0[k]; if (here(all[k])) got += w0[k]; }
        CHECK(std::fabs(sum - 1) < 1e-5f && std::fabs(got - c) < 1e-5f);
        memcpy(ex, all, sizeof(ex)); memcpy(w, w0, sizeof(w));
        const int n = route_keep(ex, w, K, share, here);
        CHECK(n >= 1 && n <= K);
        std::set<int> kept(ex, ex + n);
        const int top = (int) (std::max_element(w0, w0 + K) - w0);
        for (int k = 0; k < K; ++k) CHECK((kept.count(all[k]) != 0) == (k == top || here(all[k]) || w0[k] >= share));
        sum = 0; for (int k = 0; k < n; ++k) sum += w[k];
        CHECK(std::fabs(sum - 1) < 1e-5f);
        if (share == 0.0f) CHECK(n == K);
    }
}

static void chooser() {
    RouteChooser c;
    auto feed = [&](float v, int n) { int fast = 0; for (int i = 0; i < n; ++i) { c.token(v); fast += c.is_fast(); } return fast; };
    CHECK(!c.is_fast() && !c.known());
    CHECK(feed(1.0f, 15) == 0 && !c.known());         // nothing is known yet
    CHECK(feed(1.0f, 1) == 1 && c.known());
    feed(1.0f, 100); CHECK(c.is_fast());
    CHECK(feed(0.93f, 200) == 200);                   // between the limits it stays as it is
    CHECK(feed(0.80f, 50) < 20 && !c.is_fast());      // soon below the lower one
    c.restart(); CHECK(!c.is_fast() && !c.known());
    CHECK(feed(0.93f, 1000) == 0 && c.hits() > 0.92f && c.hits() < 0.94f); // and from the other side it stays exact
    CHECK(feed(0.96f, 60) > 0);
    // At the edge: exact measures 96%, fast 90%. It must not go to and fro for ever.
    c.restart(); int changes = 0, exact = 0;
    for (int i = 0; i < 4000; ++i) { const bool f = c.is_fast(); c.token(f ? 0.90f : 0.96f); changes += f != c.is_fast(); exact += !f; }
    CHECK(changes < 24 && exact > 3000);
    // Never fast below the limit, for any course: a window of 50 is what counts.
    std::mt19937 g(9); std::vector<float> last; c.restart();
    for (int i = 0; i < 100000; ++i) {
        const float v = (float) (g() % 1000) / 1000.0f * 0.3f + (g() % 3 ? 0.7f : 0.75f) + (i / 500 % 2 ? 0.2f : 0.0f);
        const bool was = c.is_fast(); c.token(v);
        CHECK(!(c.is_fast() && c.hits() < c.off) && !(c.is_fast() && !was && c.hits() < c.on));
    }
    c.on = 1.01f; c.restart(); CHECK(feed(1.0f, 500) == 0); // 101%: never fast
    Route r; CHECK(route_from("auto", r) && r == Route::by_hits && route_from("balanced", r) && r == Route::balanced && !route_from("", r) && !route_from("Fast", r));
}

int main() { kernels(); keep(); chooser(); printf("routing: passed\n"); }
