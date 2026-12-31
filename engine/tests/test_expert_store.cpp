// The expert cache without Metal: a small model file, a pack, reads that fail, sizes that change.
#include "core/expert_store.h"
#include <cstdio>
#include <cstdlib>
#include <random>
#include <set>
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAILED %s:%d: %s\n", __FILE__, __LINE__, #c); exit(1); } } while (0)
using namespace smol;
static constexpr int LAYERS = 6, EXPERTS = 64;
struct Layer { int group = 0; uint64_t gu_off = 0, up_off = 0, dn_off = 0; size_t gu_bytes = 0, up_bytes = 0, dn_bytes = 0; int gu_type = 0, up_type = 0, dn_type = 0; };
struct Group {
    size_t gu_bytes = 0, up_bytes = 0, dn_bytes = 0, stride = 0; bool split_gu = true; int n_slots = 0, max_slots = 0;
    void * gu_base = nullptr, * up_base = nullptr, * dn_base = nullptr;
    std::unordered_map<int64_t, int> slot_of; std::vector<int64_t> key_of; std::vector<float> lfu_score;
    std::list<int> lru; std::vector<std::list<int>::iterator> pos;
    std::unique_ptr<SlotState[]> state; std::vector<uint32_t> pin; uint32_t pin_now = 1; std::vector<char> guessed;
    std::vector<uint8_t> a, b, c;
};
using Store = ExpertStore<Group, Layer>;
static uint8_t byte_of(int il, int ex, int part, size_t i) { return (uint8_t) (il * 31 + ex * 7 + part * 101 + i * 13 + (i >> 8) + 1); }

static std::string dir;
static void write_file(const std::string & p, const std::vector<uint8_t> & d) { FILE * f = fopen(p.c_str(), "wb"); CHECK(f && fwrite(d.data(), 1, d.size(), f) == d.size()); fclose(f); }

struct World {
    std::vector<uint8_t> gguf, pack;
    std::vector<int32_t> map = std::vector<int32_t>(LAYERS * EXPERTS, -1);
    IOPool io; Store s; Stats st; int fd = -1;
    std::string model, packed;
    void place(std::vector<uint8_t> & f, int il, int ex, int part, size_t n) { for (size_t i = 0; i < n; ++i) f.push_back(byte_of(il, ex, part, i)); }
    World(int slots, int top, const char * name) {
        s.n_layers = LAYERS; s.n_experts = EXPERTS; s.layers.resize(LAYERS);
        gguf.assign(777, 0);
        for (int il = 0; il < LAYERS; ++il) {
            auto & l = s.layers[(size_t) il];
            l.group = il % 2; l.gu_bytes = il % 2 ? 1024 : 640; l.up_bytes = l.gu_bytes; l.dn_bytes = 512;
            l.gu_off = gguf.size(); for (int e = 0; e < EXPERTS; ++e) place(gguf, il, e, 0, l.gu_bytes);
            l.up_off = gguf.size(); for (int e = 0; e < EXPERTS; ++e) place(gguf, il, e, 1, l.up_bytes);
            l.dn_off = gguf.size(); for (int e = 0; e < EXPERTS; ++e) place(gguf, il, e, 2, l.dn_bytes);
        }
        Q4PackHeader h{{'Q', '4', 'P', 'K'}, 1, LAYERS, EXPERTS, (uint32_t) top, 1};
        std::vector<Q4PackLayerMeta> m(LAYERS); std::vector<int32_t> rank(LAYERS * EXPERTS, -1), r2e(LAYERS * EXPERTS, -1); std::vector<float> mass(LAYERS * EXPERTS);
        const size_t head = sizeof(h) + m.size() * sizeof(m[0]) + rank.size() * 12;
        std::vector<uint8_t> body;
        for (int il = 0; il < LAYERS; ++il) {
            const auto & l = s.layers[(size_t) il];
            m[(size_t) il] = {head + body.size(), (uint32_t) top, 1, 0, 0, 0, 0, l.gu_bytes, l.up_bytes, l.dn_bytes};
            for (int r = 0; r < top; ++r) {
                const int e = (r * 5 + il) % EXPERTS;
                rank[(size_t) (il * EXPERTS + e)] = r; r2e[(size_t) (il * EXPERTS + r)] = e; mass[(size_t) (il * EXPERTS + e)] = (float) (EXPERTS - r);
                place(body, il, e, 0, l.gu_bytes); place(body, il, e, 1, l.up_bytes); place(body, il, e, 2, l.dn_bytes);
            }
        }
        auto put = [&](const void * p, size_t n) { pack.insert(pack.end(), (const uint8_t *) p, (const uint8_t *) p + n); };
        put(&h, sizeof(h)); put(m.data(), m.size() * sizeof(m[0])); put(rank.data(), rank.size() * 4); put(r2e.data(), r2e.size() * 4); put(mass.data(), mass.size() * 4);
        pack.insert(pack.end(), body.begin(), body.end());
        model = dir + "/" + name + ".gguf"; packed = dir + "/" + name + ".q4pack";
        write_file(model, gguf); write_file(packed, pack);
        fd = open(model.c_str(), O_RDONLY); CHECK(fd >= 0); FileWatch::get().add(fd, model, false);
        io.start(4); s.io = &io; s.gguf_fd = fd; s.map = map.data();
        s.groups.resize(2);
        for (int g = 0; g < 2; ++g) {
            auto & gr = s.groups[(size_t) g]; const auto & l = s.layers[(size_t) g];
            gr.gu_bytes = l.gu_bytes; gr.up_bytes = l.up_bytes; gr.dn_bytes = l.dn_bytes; gr.stride = l.gu_bytes + l.up_bytes + l.dn_bytes;
            gr.a.resize((size_t) slots * gr.gu_bytes); gr.b.resize((size_t) slots * gr.up_bytes); gr.c.resize((size_t) slots * gr.dn_bytes);
            gr.gu_base = gr.a.data(); gr.up_base = gr.b.data(); gr.dn_base = gr.c.data();
            gr.n_slots = gr.max_slots = slots; s.set_slots(gr, slots);
        }
    }
    ~World() { s.settle(); FileWatch::get().drop(fd); close(fd); }
    bool right(int il, int ex, int slot) {
        auto & gr = s.group_of(il); const uint8_t * p[3] = {&gr.a[(size_t) slot * gr.gu_bytes], &gr.b[(size_t) slot * gr.up_bytes], &gr.c[(size_t) slot * gr.dn_bytes]};
        const size_t n[3] = {gr.gu_bytes, gr.up_bytes, gr.dn_bytes};
        for (int k = 0; k < 3; ++k) for (size_t i = 0; i < n[k]; ++i) if (p[k][i] != byte_of(il, ex, k, i)) return false;
        return true;
    }
    // Every name in the table must be true, and the three books must agree.
    void all_true() {
        s.settle();
        size_t named = 0;
        for (int k = 0; k < LAYERS * EXPERTS; ++k) if (map[(size_t) k] >= 0) { ++named; CHECK(right(k / EXPERTS, k % EXPERTS, map[(size_t) k])); CHECK(s.group_of(k / EXPERTS).key_of[(size_t) map[(size_t) k]] == k); }
        CHECK(named == s.groups[0].slot_of.size() + s.groups[1].slot_of.size());
        for (auto & g : s.groups) { CHECK((int) g.lru.size() == g.n_slots); bool used = false; for (int x : g.lru) { if (g.key_of[(size_t) x] >= 0) used = true; else CHECK(!used); } }
    }
    void resize(int next) {
        s.settle();
        for (auto & g : s.groups) {
            if (next < g.n_slots) {
                s.remember(g, next); shrink_group(g, next, map.data());
                std::fill(g.a.begin() + (long) ((size_t) next * g.gu_bytes), g.a.end(), 0); std::fill(g.b.begin() + (long) ((size_t) next * g.up_bytes), g.b.end(), 0);
            }
            s.set_slots(g, next);
        }
    }
};

// Tokens that go through all layers, with guesses, resizing, filling and failing reads in between.
static void walk(bool with_pack, uint32_t seed) {
    World w(40, 24, with_pack ? "a" : "b");
    if (with_pack) CHECK(w.s.attach_pack(w.packed, false));
    std::mt19937 g(seed);
    if (seed == 3) w.s.half_life = 0.5; // the weight has to start again every 20 tokens
    for (int token = 0; token < 800; ++token) {
        if (g() % 20 == 0) { const int next = 12 + (int) (g() % 29); const bool more = next > w.s.groups[0].n_slots; w.resize(next); if (more) w.s.plan_fill(82); w.all_true(); }
        if (w.s.filling()) w.s.fill(1 + (int) (g() % 12), w.st);
        w.s.begin_token();
        const bool trouble = g() % 60 == 0;
        for (int il = 0; il < LAYERS; ++il) {
            int ex[8]; std::set<int> had; int32_t slot[8];
            for (int & e : ex) { do e = (int) (std::min(g() % EXPERTS, g() % EXPERTS)); while (!had.insert(e).second); }
            if (trouble && il == 3) FileWatch::get().test_fail = 1 + (int) (g() % 3);
            w.s.begin_layer();
            bool here[8]; const bool asleep = w.s.groups[(size_t) (il % 2)].slot_of.empty();
            for (int k = 0; k < 8; ++k) { here[k] = w.s.has(il, ex[k]); CHECK(!(here[k] && (asleep || w.map[(size_t) w.s.key(il, ex[k])] < 0))); }
            const uint64_t used = w.st.guess_used, hits = w.st.hits;
            CHECK(w.s.need(il, ex, 8, slot, w.st)); // a few failures are repaired by trying again
            for (int k = 0; k < 8; ++k) CHECK(slot[k] >= 0 && w.right(il, ex[k], slot[k]));
            // has() is a hit that is not owed to a guess, and what was needed is there afterwards.
            CHECK((uint64_t) std::count(here, here + 8, true) == (w.st.hits - hits) - (w.st.guess_used - used));
            for (int e : ex) CHECK(w.s.has(il, e));
            if (il + 1 < LAYERS) { int next[4]; for (int & e : next) e = (int) (g() % EXPERTS); w.s.guess(il + 1, next, 4, 3, w.st); }
            // While the graphics chip works on this layer, guesses must not touch its slots.
            for (int k = 0; k < 8; ++k) CHECK(w.right(il, ex[k], slot[k]));
        }
        if (token % 10 == 0) w.all_true();
    }
    printf("expert store (%s): 800 tokens, %llu read, %llu of %llu guesses used\n", with_pack ? "pack" : "model file", (unsigned long long) w.st.misses, (unsigned long long) w.st.guess_used, (unsigned long long) w.st.guess_reads);
}

// A disk that stays broken: the caller hears it, the slot is empty, and later everything is right again.
static void broken_disk() {
    World w(40, 24, "c");
    const int ex[8] = {1, 2, 3, 4, 5, 6, 7, 8}; int32_t slot[8];
    memset(w.s.groups[0].a.data(), 0xEE, w.s.groups[0].a.size());
    FileWatch::get().test_fail = 1 << 20;
    w.s.begin_layer();
    CHECK(!w.s.need(0, ex, 8, slot, w.st) && !w.s.error.empty());
    for (int k = 0; k < 8; ++k) CHECK(slot[k] == -1 && w.map[(size_t) ex[k]] == -1);
    w.s.guess(1, ex, 8, 4, w.st); CHECK(w.st.guess_reads == 4); w.s.settle(); // a guess that fails is nobody's problem
    CHECK(w.s.groups[1].slot_of.empty());
    std::vector<IOPool::Job> jobs{{w.fd, 0, 100, w.s.groups[0].a.data()}};
    CHECK(!w.io.run_all(jobs));
    FileWatch::get().test_fail = 0;
    CHECK(w.io.run_all(jobs)); // one failure must not count for ever
    w.s.begin_layer();
    CHECK(w.s.need(0, ex, 8, slot, w.st));
    w.all_true();
    printf("expert store: broken disk passed\n");
}

// A read that takes too long: need() gives up in time, the slot is not lost, and asking again works.
static void slow_disk() {
    World w(40, 24, "g");
    const int ex[8] = {1, 2, 3, 4, 5, 6, 7, 8}; int32_t slot[8];
    FileWatch::get().test_delay_ms = 400;
    w.s.patience = 0.1;
    w.s.begin_layer();
    const double a = Store::now();
    CHECK(!w.s.need(0, ex, 8, slot, w.st) && w.s.slow && Store::now() - a < 0.39);
    w.s.settle();
    w.s.begin_layer();
    CHECK(w.s.need(0, ex, 8, slot, w.st) && !w.s.slow);
    FileWatch::get().test_delay_ms = 0;
    w.all_true();
    printf("expert store: slow disk passed\n");
}

// The volume went away and came back: the old handle is dead, the path leads to the same file.
static void reopened() {
    World w(40, 24, "d");
    const int nothing = open("/dev/null", O_WRONLY); // reading from it fails with EBADF
    CHECK(dup2(nothing, w.fd) == w.fd); close(nothing);
    const int ex[8] = {9, 10, 11, 12, 13, 14, 15, 16}; int32_t slot[8];
    w.s.begin_layer();
    CHECK(w.s.need(2, ex, 8, slot, w.st));
    w.all_true();
    printf("expert store: reopened file passed\n");
}

static void packs() {
    World w(40, 24, "e");
    auto refuse = [&](const char * what, std::vector<uint8_t> p) { write_file(dir + "/bad", p); if (w.s.attach_pack(dir + "/bad", false)) { fprintf(stderr, "accepted: %s\n", what); exit(1); } };
    auto p = w.pack; p.resize(p.size() - 1); refuse("cut off", p);
    p = w.pack; p[0] = 'X'; refuse("no pack", p);
    p = w.pack; p[p.size() - w.pack.size() + sizeof(Q4PackHeader) + LAYERS * sizeof(Q4PackLayerMeta) + LAYERS * EXPERTS * 12] ^= 1; refuse("another model", p);
    refuse("empty", {});
    CHECK(w.s.attach_pack(w.packed, false));
    // Filling takes what was lost first, then the most used ones, and leaves room.
    const int ex[4] = {40, 41, 42, 43}; int32_t slot[4];
    w.s.begin_layer(); CHECK(w.s.need(0, ex, 4, slot, w.st));
    w.resize(1); w.resize(40); w.s.plan_fill(82);
    CHECK(w.s.filling()); w.s.fill(3, w.st); w.s.settle();
    int back = 0; for (int e : ex) back += w.map[(size_t) e] >= 0;
    CHECK(back == 4);
    while (w.s.filling()) w.s.fill(16, w.st);
    w.all_true();
    for (auto & g : w.s.groups) CHECK((int) g.slot_of.size() == 40 * 82 / 100);
    printf("expert store: packs and filling passed\n");
}

// More experts than slots must be refused, not computed with somebody else's bytes.
static void too_many() {
    World w(12, 24, "f");
    std::vector<int> ex; for (int i = 0; i < 20; ++i) ex.push_back(i);
    std::vector<int32_t> slot(20);
    w.s.begin_layer();
    CHECK(!w.s.need(0, ex.data(), 20, slot.data(), w.st));
    std::set<int32_t> seen; for (int i = 0; i < 20; ++i) if (slot[(size_t) i] >= 0) { CHECK(seen.insert(slot[(size_t) i]).second); CHECK(w.right(0, i, slot[(size_t) i])); }
    CHECK(seen.size() == 12);
    w.all_true();
    ReadAhead a; a.learn_gpu(0.001); a.learn_read(0.0042, 10); CHECK(a.depth() == 2);
    for (int i = 0; i < 400; ++i) a.learn_guess(4, 0);
    int n = 0; for (int i = 0; i < 640; ++i) n += a.depth(); CHECK(n == 10); // bad guesses stop, and are tried now and then
    a.most = 0; CHECK(a.depth() == 0);
    printf("expert store: limits passed\n");
}

int main() {
    char t[] = "/tmp/expert-store-XXXXXX"; CHECK(mkdtemp(t)); dir = t;
    walk(true, 1); walk(false, 2); walk(true, 3); broken_disk(); slow_disk(); reopened(); packs(); too_many();
    if (system(("rm -rf '" + dir + "'").c_str()) != 0) return 1;
}
