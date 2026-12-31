// One attention layer at 1,048,576 tokens (Qwen4-35B-A3B has ten): cost of the CPU side of a step.
//   bench_kv_pager DIR [pool MiB for all ten layers]
#include "src/core/kv_pager.h"
#include <random>
using namespace smol;
static double now() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
int main(int argc, char ** argv) {
    if (argc < 2) { printf("usage: bench_kv_pager DIR [pool MiB]\n"); return 2; }
    const int N = 1 << 20, pool = argc > 2 ? atoi(argv[2]) : 256;
    KvPagerConfig c; c.n_layers = 1; c.max_tokens = N + 4096; c.dir = argv[1]; c.slots = pool * 1048576 / 10 / 4352;
    KvPager p; std::string err;
    if (!p.open(c, err)) { printf("%s\n", err.c_str()); return 1; }
    const size_t rows = (size_t) c.slots * 4, nb = c.max_tokens / 4;
    std::vector<uint8_t> k(rows * 512, 1), v(rows * 512, 2), ks(rows * 32, 3), vs(rows * 32, 4), ic(nb * 128, 5), is(nb * 8, 6);
    p.bind_kv(0, k.data(), v.data(), ks.data(), vs.data()); p.bind_index(0, ic.data(), is.data(), (int) nb);
    std::vector<int32_t> r(512), list(128 * 513); std::vector<KvSelMeta> m(512);
    double a = now();
    for (int at = 0; at < N; at += 512) if (!p.begin_eval(at, 512, r.data(), 512) || !p.end_eval()) { printf("%s\n", p.error_text().c_str()); return 1; }
    printf("pool %d blocks. 1M tokens written: %.2f s, %.2f GiB\n", c.slots, now() - a, p.stats().write_blocks * 4352.0 / (1 << 30));
    // Scores as a model gives them: most of the choice stays from one step to the next, 5% changes.
    std::mt19937 g(1); std::uniform_real_distribution<float> U(0, 1);
    std::vector<float> s(nb); for (auto & x : s) x = U(g);
    KvPagerStats z{}; double t = 0; const int steps = 200;
    for (int i = 0; i < steps + 20; ++i) {
        if (i == 20) { z = p.stats(); t = now(); }
        for (int j = 0; j < 26; ++j) s[g() % (N / 4)] = 2 + U(g);
        for (auto & x : s) x *= 0.995f;
        if (!p.begin_eval(N + i, 1, r.data(), 512) || !p.select(0, N + i, 0, 1, s.data(), (int) nb, list.data(), m.data()) || !p.end_eval()) { printf("%s\n", p.error_text().c_str()); return 1; }
    }
    (void) t;
    const auto & e = p.stats();
    printf("per token and layer: choosing 512 of %d blocks %.2f ms, reading %.1f blocks %.2f ms (this disk, with its file cache)\n",
           N / 4, 1e3 * (e.t_topk - z.t_topk) / steps, (double) (e.read_blocks - z.read_blocks) / steps, 1e3 * (e.t_read - z.t_read) / steps);
    a = now(); auto f = p.snapshot(p.snapshot_name(), 1, false, err); const double b = now();
    const bool ok = f && p.restore(f->path, p.tokens(), 1, err);
    printf("snapshot %.2f s, restore %.2f s (copies here; on APFS a clone) %s\n", b - a, now() - b, ok ? "ok" : err.c_str());
}
