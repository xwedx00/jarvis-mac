// Which experts a token gets: all that the model asks for (exact), those in memory (fast), or something between
// (balanced). Chosen by what the cache really covers. Pure, tested on Linux (tests/test_routing.cpp).
#pragma once
#include <algorithm>
#include <cmath>
#include <cstring>
#include <string>
#include <vector>

namespace smol {

enum class Route { exact, balanced, fast, by_hits }; // by_hits is the word "auto"
inline const char * route_name(Route r) { static const char * n[] = {"exact", "balanced", "fast", "auto"}; return n[(int) r]; }
inline bool route_from(const std::string & s, Route & out) {
    for (int i = 0; i < 4; ++i) if (s == route_name((Route) i)) { out = (Route) i; return true; }
    return false;
}

// What the fast mode does with one token in one layer: experts in memory get `prior` on top of their number, so that one of
// them takes the place of a missing one that is hardly better; then the best k. Writes them best first, with their shares
// of the weight (sum 1), and returns the share of those that are in memory. The author of the engine counted "hits" the
// same way, after the prior, so his measurements of the quality belong to this number. The kernel q4_gpu_route_softmax
// calculates the same.
template <class Here>
float route_cover(const float * lg, int n, int k, float prior, Here here, int * ex, float * w) {
    int ord[256];
    float score[256];
    n = std::min(n, 256);
    for (int e = 0; e < n; ++e) { ord[e] = e; score[e] = lg[e] + (here(e) ? prior : 0.0f); }
    std::partial_sort(ord, ord + k, ord + n, [&](int a, int b) { return score[a] != score[b] ? score[a] > score[b] : a < b; });
    float mx = lg[ord[0]], all = 0, got = 0;
    for (int i = 1; i < k; ++i) mx = std::max(mx, lg[ord[i]]);
    for (int i = 0; i < k; ++i) { ex[i] = ord[i]; w[i] = std::exp(lg[ord[i]] - mx); all += w[i]; }
    for (int i = 0; i < k; ++i) { w[i] /= all; if (here(ex[i])) got += w[i]; }
    return std::min(got, 1.0f);
}

// Balanced: of those k, keep what is in memory and what has at least `share` of the weight; the heaviest always.
// Moves the kept ones to the front, gives them the whole weight and returns how many there are.
template <class Here>
int route_keep(int * ex, float * w, int k, float share, Here here) {
    const int top = (int) (std::max_element(w, w + k) - w);
    int n = 0;
    float sum = 0;
    for (int i = 0; i < k; ++i) {
        if (i != top && w[i] < share && !here(ex[i])) continue;
        ex[n] = ex[i]; w[n] = w[i]; sum += w[n]; ++n;
    }
    for (int i = 0; i < n; ++i) w[i] /= sum;
    return n;
}

// Exact or fast, by the covered share of the last tokens.
class RouteChooser {
public:
    static constexpr int WINDOW = 50, FIRST = 16; // tokens; before FIRST nothing is known and the answer is exact
    float on = 0.95f, off = 0.92f;

    // A new answer, or another size of the cache: what was measured does not count any more.
    void restart() { n = at = 0; sum = 0; fast = false; falls = 0; wait = FIRST; }

    void token(float covered) {
        covered = std::clamp(covered, 0.0f, 1.0f);
        if (n == WINDOW) sum -= ring[at]; else ++n;
        ring[at] = covered; sum += covered;
        at = (at + 1) % WINDOW;
        if (wait > 0) --wait;
        if (fast && hits() < off) {
            // Each fall makes the next try later, so that an answer at the edge does not go to and fro.
            fast = false; n = at = 0; sum = 0;
            wait = WINDOW << std::min(falls++, 4);
        } else if (!fast && wait == 0 && n >= FIRST && hits() >= on) fast = true;
    }
    bool  is_fast() const { return fast; }
    bool  known() const   { return n >= FIRST; }
    float hits() const    { return n > 0 ? (float) (sum / n) : 0.0f; }

private:
    float  ring[WINDOW] = {};
    double sum = 0;
    int    n = 0, at = 0, falls = 0, wait = FIRST;
    bool   fast = false;
};

} // namespace smol
