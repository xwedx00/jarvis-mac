// Which cached experts stay, and where they move, when the cache gets smaller. Pure, tested on Linux.
#pragma once
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <utility>
#include <vector>

namespace smol {

// Slots for each group of experts within `budget` bytes: the same share of every group, but `least` slots at least. What
// the small groups get beyond their share is taken from the large ones, so the sum stays within the budget whenever the
// least numbers fit into it.
inline std::vector<int> share_slots(size_t budget, const std::vector<size_t> & stride, const std::vector<int> & most, int least) {
    std::vector<int> n(stride.size());
    auto fits = [&](double share) {
        size_t sum = 0;
        for (size_t g = 0; g < n.size(); ++g) {
            n[g] = std::clamp((int) (share * most[g]), std::min(least, most[g]), most[g]);
            sum += (size_t) n[g] * stride[g];
        }
        return sum <= budget;
    };
    if (fits(1.0)) return n;
    double lo = 0, hi = 1;
    for (int i = 0; i < 40; ++i) { const double mid = (lo + hi) / 2; (fits(mid) ? lo : hi) = mid; }
    fits(lo);
    return n;
}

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

// Move the best experts of a group into its first `next` slots and forget the others. `map` is the table the GPU reads.
template <class Group>
void shrink_group(Group & gr, int next, int32_t * map) {
    auto forget = [&](int64_t key) { if (key < 0) return; gr.slot_of.erase(key); if (map) map[key] = -1; };
    auto move = [](void * base, size_t bytes, int from, int to) {
        memcpy((uint8_t *) base + (size_t) to * bytes, (uint8_t *) base + (size_t) from * bytes, bytes);
    };
    for (const auto & [from, to] : plan_shrink(gr.key_of, gr.lfu_score, next)) {
        forget(gr.key_of[to]);
        move(gr.gu_base, gr.gu_bytes, from, to);
        if (gr.split_gu) move(gr.up_base, gr.up_bytes, from, to);
        move(gr.dn_base, gr.dn_bytes, from, to);
        const int64_t key = gr.key_of[from];
        gr.key_of[to] = key; gr.lfu_score[to] = gr.lfu_score[from]; gr.key_of[from] = -1;
        gr.slot_of[key] = to; if (map) map[key] = to;
    }
    for (int s = next; s < (int) gr.key_of.size(); ++s) { forget(gr.key_of[s]); gr.key_of[s] = -1; }
}

// New size of the lists. Free slots come first in the order of replacement, then the least used experts.
template <class Group>
void relist_group(Group & gr, int next) {
    gr.n_slots = next;
    gr.key_of.resize((size_t) next, -1);
    gr.lfu_score.resize((size_t) next, 0.0f);
    std::vector<int> order((size_t) next);
    for (int s = 0; s < next; ++s) order[(size_t) s] = s;
    auto rank = [&](int s) { return gr.key_of[(size_t) s] < 0 ? -1.0f : gr.lfu_score[(size_t) s]; };
    std::stable_sort(order.begin(), order.end(), [&](int a, int b) { return rank(a) < rank(b); });
    gr.lru.clear();
    gr.pos.resize((size_t) next);
    for (int s : order) gr.pos[(size_t) s] = gr.lru.insert(gr.lru.end(), s);
}

} // namespace smol
