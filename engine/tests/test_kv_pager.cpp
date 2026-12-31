// KvPager against a simple model of what it should hold: random chunks, choices, rollbacks, snapshots, restores.
#include "src/core/kv_pager.h"
#include <map>
#include <random>
#include <set>

using namespace smol;
static int checks = 0;
#define CHECK(c) do { ++checks; if (!(c)) { fprintf(stderr, "FAILED %s:%d: %s\n", __FILE__, __LINE__, #c); exit(1); } } while (0)

static uint64_t mix(uint64_t x) { x ^= x >> 33; x *= 0xff51afd7ed558ccdull; x ^= x >> 33; x *= 0xc4ceb9fe1a85ec53ull; return x ^ (x >> 33); }
// Lengths are multiples of 8.
static void fill(uint8_t * p, size_t n, uint64_t seed) { for (size_t i = 0; i < n; i += 8) { const uint64_t x = (seed + i) * 0x9e3779b97f4a7c15ull; memcpy(p + i, &x, 8); } }
static bool same(const uint8_t * p, size_t n, uint64_t seed) { uint64_t bad = 0, y; for (size_t i = 0; i < n; i += 8) { memcpy(&y, p + i, 8); bad |= y ^ (seed + i) * 0x9e3779b97f4a7c15ull; } return bad == 0; }

struct Rig {
    KvPagerConfig c;
    KvPager p;
    std::vector<std::vector<uint8_t>> k, v, ks, vs, ic, is;
    std::vector<uint64_t> hist; // what each token wrote
    std::mt19937_64 rng;
    std::vector<int32_t> rows, list;
    std::vector<KvSelMeta> meta;

    Rig(int slots, int max_tokens, const std::string & dir, uint64_t seed, int layers = 3, int topk = 16) : rng(seed) {
        c.n_layers = layers; c.topk_blocks = topk; c.slots = slots; c.max_tokens = max_tokens; c.dir = dir; c.io_threads = 3; c.fingerprint = 77;
        std::string err;
        if (!p.open(c, err)) { fprintf(stderr, "open: %s\n", err.c_str()); exit(1); }
        const size_t nb = (size_t) (max_tokens + 3) / 4;
        for (int il = 0; il < layers; ++il) {
            k.emplace_back((size_t) slots * 4 * 512); v.emplace_back((size_t) slots * 4 * 512);
            ks.emplace_back((size_t) slots * 4 * 32); vs.emplace_back((size_t) slots * 4 * 32);
            ic.emplace_back(nb * 128); is.emplace_back(nb * 8);
        }
        for (int il = 0; il < layers; ++il) {
            p.bind_kv(il, k[il].data(), v[il].data(), ks[il].data(), vs[il].data());
            p.bind_index(il, ic[il].data(), is[il].data(), (int) nb);
        }
        rows.resize((size_t) layers * 512); list.resize(512 * 600); meta.resize(512);
    }
    uint64_t tok_seed(int il, int pos, int part) { return mix(hist[pos] * 1000003 + (uint64_t) il * 101 + part) ; }
    uint64_t idx_seed(int il, int b, int part) { uint64_t s = il * 7 + part; for (int i = 0; i < 4; ++i) s = mix(s ^ hist[b * 4 + i]); return s; }

    void write_row(int il, int row, int pos) {
        fill(&k[il][(size_t) row * 512], 512, tok_seed(il, pos, 0)); fill(&v[il][(size_t) row * 512], 512, tok_seed(il, pos, 1));
        fill(&ks[il][(size_t) row * 32], 32, tok_seed(il, pos, 2)); fill(&vs[il][(size_t) row * 32], 32, tok_seed(il, pos, 3));
    }
    bool row_ok(int il, int row, int pos) {
        return same(&k[il][(size_t) row * 512], 512, tok_seed(il, pos, 0)) && same(&v[il][(size_t) row * 512], 512, tok_seed(il, pos, 1)) &&
               same(&ks[il][(size_t) row * 32], 32, tok_seed(il, pos, 2)) && same(&vs[il][(size_t) row * 32], 32, tok_seed(il, pos, 3));
    }
    bool idx_ok(int upto) {
        for (int il = 0; il < c.n_layers; ++il) for (int b = 0; b < upto / 4; ++b)
            if (!same(&ic[il][(size_t) b * 128], 128, idx_seed(il, b, 0)) || !same(&is[il][(size_t) b * 8], 8, idx_seed(il, b, 1))) return false;
        return true;
    }

    // One chunk as the engine runs it. Returns false when the pager reports a failure.
    bool eval(int T, bool verify = true) {
        const int pos0 = (int) hist.size();
        if (!p.begin_eval(pos0, T, rows.data(), 512)) return false;
        for (int t = 0; t < T; ++t) hist.push_back(rng());
        for (int il = 0; il < c.n_layers; ++il) {
            for (int t = 0; t < T; ++t) write_row(il, rows[(size_t) il * 512 + t], pos0 + t);
            for (int b = pos0 / 4; b < (pos0 + T) / 4; ++b) { fill(&ic[il][(size_t) b * 128], 128, idx_seed(il, b, 0)); fill(&is[il][(size_t) b * 8], 8, idx_seed(il, b, 1)); }
            if (p.all_visible(pos0, T)) {
                if (!p.list_all(il, pos0, T, list.data(), meta.data())) return false;
                for (int t = 0; t < T; ++t) {
                    CHECK(meta[t].n_rows == pos0 + t + 1);
                    if (verify) for (int j = 0; j < meta[t].n_rows; ++j) CHECK(row_ok(il, list[meta[t].off + j / 4] * 4 + j % 4, j));
                }
                continue;
            }
            const int Q = p.pass_queries(pos0, T, 128), nb = (pos0 + T) / 4;
            std::vector<float> sc((size_t) Q * nb);
            for (int t0 = 0; t0 < T; t0 += Q) {
                const int q = std::min(Q, T - t0);
                const bool ties = rng() % 3 == 0;
                for (auto & x : sc) x = ties ? (float) (rng() % 5) - 2.0f : std::uniform_real_distribution<float>(-1, 3)(rng);
                if (rng() % 7 == 0) sc[rng() % sc.size()] = NAN;
                if (!p.select(il, pos0, t0, q, sc.data(), nb, list.data(), meta.data())) return false;
                for (int i = 0; i < q; ++i) {
                    const int n = pos0 + t0 + i + 1, whole = n / 4;
                    // brute force: best first, newer first among equals
                    std::vector<int> want(whole);
                    for (int b = 0; b < whole; ++b) want[b] = b;
                    auto val = [&](int b) { const float x = sc[(size_t) i * nb + b]; return x > 0 ? x : 0.0f; };
                    std::sort(want.begin(), want.end(), [&](int a, int b) { return val(a) != val(b) ? val(a) > val(b) : a > b; });
                    want.resize(std::min<size_t>(want.size(), c.topk_blocks));
                    std::sort(want.begin(), want.end());
                    std::vector<int> pos;
                    for (int b : want) for (int j = 0; j < 4; ++j) pos.push_back(b * 4 + j);
                    for (int j = whole * 4; j < n; ++j) pos.push_back(j);
                    CHECK(meta[t0 + i].n_rows == (int) pos.size());
                    if (verify) for (size_t j = 0; j < pos.size(); ++j) CHECK(row_ok(il, list[meta[t0 + i].off + (int) j / 4] * 4 + (int) j % 4, pos[j]));
                }
            }
        }
        return p.end_eval();
    }
    void back_to(int n) { p.truncate(n); hist.resize((size_t) n); }
};

static int files_in(const std::string & dir) {
    int n = 0; DIR * d = opendir(dir.c_str());
    while (dirent * e = readdir(d)) n += e->d_name[0] != '.';
    closedir(d); return n;
}

int main(int argc, char ** argv) {
    const uint64_t seeds = argc > 1 ? strtoull(argv[1], nullptr, 10) : 6; // fewer under the thread checker
    char tmpl[] = "/tmp/kvpagerXXXXXX";
    const std::string dir = mkdtemp(tmpl);
    std::string err;

    // 1. Random life of an engine, with a tiny pool, a middle one and one that holds everything.
    for (int slots : {52, 90, 1100}) for (uint64_t seed = 1; seed <= seeds; ++seed) {
        Rig r(slots, 4096, dir, seed);
        struct Snap { std::shared_ptr<KvFile> f; std::vector<uint64_t> hist; uint64_t tag; };
        std::vector<Snap> snaps;
        int restored = 0;
        for (int step = 0; step < 160; ++step) {
            const int at = (int) r.hist.size();
            const int what = (int) (r.rng() % 20);
            if (what < 13) {
                int T = what < 7 ? 1 : what < 10 ? 2 + (int) (r.rng() % 7) : 16 + (int) (r.rng() % 100);
                T = std::min({T, 4096 - at, (slots - 18) * 4 - 8});
                if (T <= 0) { r.p.reset(); r.hist.clear(); continue; }
                CHECK(r.eval(T));
            } else if (what < 16) {
                r.back_to(at - (int) std::min<uint64_t>(r.rng() % 9, at));
            } else if (what < 18) {
                Snap s{nullptr, r.hist, r.rng()};
                s.f = r.p.snapshot(r.p.snapshot_name(), s.tag, false, err);
                CHECK(s.f);
                if (snaps.size() >= 3) snaps.erase(snaps.begin() + (long) (r.rng() % 3));
                snaps.push_back(s);
            } else if (what == 18 && !snaps.empty()) {
                auto & s = snaps[r.rng() % snaps.size()];
                for (auto & b : r.ic) std::fill(b.begin(), b.end(), 0);
                CHECK(r.p.restore(s.f->path, (int) s.hist.size(), s.tag, err));
                r.hist = s.hist;
                CHECK(r.idx_ok((int) r.hist.size()));
                ++restored;
            } else if (step % 50 == 49) { r.p.reset(); r.hist.clear(); }
            CHECK(r.p.tokens() == (int) r.hist.size());
        }
        if (slots == 52) CHECK(r.p.stats().evictions > 100 && r.p.stats().read_blocks > 100);
        if (slots == 1100) CHECK(r.p.stats().evictions == 0);
        CHECK(seeds < 6 || restored > 0);
    }
    CHECK(files_in(dir) == 0); // everything cleans up after itself

    // 2. A kept session survives the process (a new pager), and the wrong ones are refused.
    {
        const std::string path = dir + "/talk.kv";
        std::vector<uint64_t> hist;
        { Rig r(60, 2048, dir, 9); for (int i = 0; i < 12; ++i) CHECK(r.eval(101)); hist = r.hist; CHECK(r.p.snapshot(path, 42, true, err)); CHECK(r.eval(50)); }
        { Rig r(700, 2048, dir, 10); CHECK(r.p.restore(path, (int) hist.size(), 42, err)); r.hist = hist; CHECK(r.idx_ok((int) hist.size())); CHECK(r.eval(3)); CHECK(r.eval(90)); }
        { Rig r(60, 2048, dir, 11); CHECK(!r.p.restore(path, (int) hist.size(), 43, err)); CHECK(!r.p.restore(path, (int) hist.size() + 1, 42, err)); CHECK(!r.p.restore(dir + "/none.kv", 5, 42, err)); CHECK(r.eval(30)); }
        { Rig r(60, 4096, dir, 11); CHECK(!r.p.restore(path, (int) hist.size(), 42, err)); }
        CHECK(files_in(dir) == 1); unlink(path.c_str());
    }
    // 3. Disk errors are reported, stay until a reset, and do not hang.
    {
        Rig r(60, 4096, dir, 12);
        for (int i = 0; i < 5; ++i) CHECK(r.eval(100));
        r.p.test_fail_reads = 1;
        bool ok = true;
        for (int i = 0; i < 50 && ok; ++i) ok = r.eval(1, false);
        CHECK(!ok && r.p.failed() && r.p.error_text().find("reading") != std::string::npos);
        CHECK(!r.eval(1, false));
        r.p.reset(); r.hist.clear();
        for (int i = 0; i < 5; ++i) CHECK(r.eval(100));
        r.p.test_fail_writes = 1;
        ok = true;
        for (int i = 0; i < 50 && ok; ++i) ok = r.eval(40, false);
        CHECK(!ok && r.p.error_text().find("writing") != std::string::npos);
    }
    // 4. The context limit and a pool that is too small are refused, not overrun.
    {
        Rig r(200, 256, dir, 13);
        CHECK(r.eval(256)); CHECK(!r.eval(1, false));
        KvPagerConfig c = r.c; c.slots = 20; KvPager p; CHECK(!p.open(c, err));
    }
    // A short conversation after a long one must not carry the old text (and its disk space) along.
    {
        Rig r(60, 8192, dir, 15);
        auto used = [&](const std::string & p) { struct stat s; CHECK(stat(p.c_str(), &s) == 0); return (long) s.st_blocks * 512; };
        for (int i = 0; i < 70; ++i) CHECK(r.eval(100, false));
        { const auto l = r.p.snapshot(r.p.snapshot_name(), 1, false, err); CHECK(l && used(l->path) > 5000000); }
        r.p.reset(); r.hist.clear(); CHECK(r.eval(16));
        const auto s = r.p.snapshot(r.p.snapshot_name(), 2, false, err);
        CHECK(s && used(s->path) < 200000);
        CHECK(r.p.restore(s->path, 16, 2, err)); CHECK(r.eval(9));
    }
    // 5. Leftovers of a dead process go, other files stay.
    {
        fclose(fopen((dir + "/live-999999999-0.kv").c_str(), "w")); fclose(fopen((dir + "/notes.kv").c_str(), "w"));
        Rig r(60, 256, dir, 14);
        CHECK(access((dir + "/live-999999999-0.kv").c_str(), F_OK) != 0 && access((dir + "/notes.kv").c_str(), F_OK) == 0);
        unlink((dir + "/notes.kv").c_str());
    }
    rmdir(dir.c_str());
    printf("kv pager: %d checks passed\n", checks);
}
