// Which cached experts stay, and where they move, when the cache gets smaller. Pure, tested on Linux.
#pragma once
#include <algorithm>
#include <cstdint>
#include <utility>
#include <vector>

namespace smol {

// key_of[slot] is the expert in a slot or -1; score is its use. Keeps the `slots` best ones.
// Returns moves (from, to) with from >= slots > to. Every slot >= `slots` is free afterwards.
inline std::vector<std::pair<int, int>> plan_shrink(const std::vector<int64_t> & key_of, const std::vector<float> & score, int slots) {
    std::vector<int> used;
    for (int s = 0; s < (int) key_of.size(); ++s) if (key_of[(size_t) s] >= 0) used.push_back(s);
    std::stable_sort(used.begin(), used.end(), [&](int a, int b) { return score[(size_t) a] > score[(size_t) b]; });
    if ((int) used.size() > slots) used.resize((size_t) slots);
    std::vector<char> stays((size_t) std::max(0, slots), 0);
    std::vector<int> movers;
    for (int s : used) { if (s < slots) stays[(size_t) s] = 1; else movers.push_back(s); }
    std::vector<std::pair<int, int>> out;
    int to = 0;
    for (int from : movers) { while (stays[(size_t) to]) ++to; out.push_back({from, to}); stays[(size_t) to] = 1; }
    return out;
}

} // namespace smol
