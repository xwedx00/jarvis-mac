#include "src/core/expert_resize.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <list>
#include <set>
#include <unordered_map>
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAILED %s:%d: %s\n", __FILE__, __LINE__, #c); exit(1); } } while (0)
struct Group {
    size_t gu_bytes = 48, up_bytes = 16, dn_bytes = 32; bool split_gu = true; int n_slots = 0;
    void * gu_base, * up_base, * dn_base;
    std::unordered_map<int64_t, int> slot_of; std::vector<int64_t> key_of; std::vector<float> lfu_score;
    std::list<int> lru; std::vector<std::list<int>::iterator> pos;
};
// A cache that shrinks, grows and replaces at random must always hold, in every slot, the bytes of the expert it names.
static void walk() {
    std::mt19937 g(7);
    const int most = 80, keys = 300;
    std::vector<uint8_t> gu(most * 48), up(most * 16), dn(most * 32);
    std::vector<int32_t> map(keys, -1);
    Group gr; gr.gu_base = gu.data(); gr.up_base = up.data(); gr.dn_base = dn.data();
    smol::relist_group(gr, most);
    auto fill = [&](int s, int64_t k) {
        memset(&gu[s * 48], (int) (k % 251), 48); memset(&up[s * 16], (int) (k % 241), 16); memset(&dn[s * 32], (int) (k % 239), 32);
    };
    for (int step = 0; step < 200000; ++step) {
        if (g() % 50 == 0) {
            const int next = 5 + (int) (g() % (most - 4)), old = gr.n_slots;
            if (next < old) {
                smol::shrink_group(gr, next, map.data());
                memset(&gu[next * 48], 255, (size_t) (most - next) * 48); // the system took these pages
                memset(&up[next * 16], 255, (size_t) (most - next) * 16);
                memset(&dn[next * 32], 255, (size_t) (most - next) * 32);
            }
            smol::relist_group(gr, next);
            CHECK((int) gr.lru.size() == next);
            bool full = false;
            for (int s : gr.lru) { if (gr.key_of[s] >= 0) full = true; else CHECK(!full); }
        }
        const int64_t k = g() % keys;
        const auto it = gr.slot_of.find(k);
        if (it != gr.slot_of.end()) {
            const int s = it->second;
            CHECK(s < gr.n_slots && gr.key_of[s] == k && map[k] == s);
            CHECK(gu[s * 48 + 47] == k % 251 && up[s * 16] == k % 241 && dn[s * 32 + 31] == k % 239);
            gr.lfu_score[s] += 1.0f; gr.lru.splice(gr.lru.end(), gr.lru, gr.pos[s]);
        } else {
            CHECK(map[k] == -1);
            const int s = gr.lru.front();
            if (gr.key_of[s] >= 0) { gr.slot_of.erase(gr.key_of[s]); map[gr.key_of[s]] = -1; }
            gr.key_of[s] = k; gr.slot_of[k] = s; map[k] = s; gr.lfu_score[s] = 1.0f; fill(s, k);
            gr.lru.splice(gr.lru.end(), gr.lru, gr.pos[s]);
        }
    }
    printf("expert cache: 200000 steps with resizing passed\n");
}
// The sizes of the groups: never more than asked for, unless the least numbers are more already, and close to it.
static void shares() {
    std::mt19937 g(2);
    const std::vector<size_t> mib100 = {66, 71, 80, 92, 115}; // the five kinds of the IQ1_M file, about
    std::vector<size_t> stride; for (size_t s : mib100) stride.push_back(s * 10486);
    const std::vector<int> most = {28 * 256, 5 * 256, 3 * 256, 2 * 256, 2 * 256};
    auto bytes = [&](const std::vector<int> & n) { size_t b = 0; for (size_t i = 0; i < n.size(); ++i) b += (size_t) n[i] * stride[i]; return b; };
    const size_t least = bytes({64, 64, 64, 64, 64}), slack = bytes({1, 1, 1, 1, 1});
    std::vector<int> before(5, 0);
    for (size_t want = 0; want < (size_t) 8200 << 20; want += (size_t) (g() % 4000) << 10) {
        const auto n = smol::share_slots(want, stride, most, 64);
        for (size_t i = 0; i < 5; ++i) { CHECK(n[i] >= 64 && n[i] <= most[i] && n[i] >= before[i]); }
        if (want <= least) CHECK(bytes(n) == least);
        else { CHECK(bytes(n) <= want); if (bytes(n) != bytes(most)) CHECK(bytes(n) + slack >= want); }
        before = n;
    }
    CHECK(before == most);
    CHECK((smol::share_slots(1 << 20, {1024}, {40}, 64) == std::vector<int>{40})); // a group smaller than the least number
    const auto a = smol::share_slots((size_t) 300 << 20, stride, most, 64);
    printf("expert cache: 300 MiB asked, %.0f given; the least is %.0f\n", bytes(a) / 1048576.0, least / 1048576.0);
}
int main() {
    walk();
    shares();
    std::mt19937 g(1);
    for (int round = 0; round < 3000; ++round) {
        const int n = 1 + (int) (g() % 60), slots = (int) (g() % (unsigned) (n + 1));
        std::vector<int64_t> key((size_t) n); std::vector<float> score((size_t) n);
        for (int i = 0; i < n; ++i) { key[i] = g() % 4 ? i * 10 : -1; score[i] = (float) (g() % 7); }
        auto after = key; std::set<int> to;
        const auto moves = smol::plan_shrink(key, score, slots);
        for (auto & m : moves) { CHECK(m.first >= slots && m.second < slots && m.second >= 0 && key[m.first] >= 0); CHECK(to.insert(m.second).second); after[m.second] = key[m.first]; }
        std::multiset<float> kept, best; int used = 0;
        for (int i = 0; i < n; ++i) if (key[i] >= 0) { best.insert(score[i]); ++used; }
        while ((int) best.size() > slots) best.erase(best.begin());
        std::set<int64_t> seen;
        for (int i = 0; i < slots; ++i) if (after[i] >= 0) { CHECK(seen.insert(after[i]).second); kept.insert(score[after[i] / 10]); }
        CHECK((int) kept.size() == std::min(used, slots) && kept == best); // the most used ones survive
    }
    printf("expert resize: 3000 rounds passed\n");
}
