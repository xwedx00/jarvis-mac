#include "src/core/expert_resize.h"
#include <cstdio>
#include <cstdlib>
#include <random>
#include <set>
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAILED %s:%d: %s\n", __FILE__, __LINE__, #c); exit(1); } } while (0)
int main() {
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
