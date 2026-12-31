// Experts that come too late (more than 3 s) in exact mode: the token is done again, wherever it stands in a call.
// late_token.h is eval_token(), back_to() and eval(), cut out of qwen4exp_backend.mm by tests/run.sh.
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <set>
#include <string>
#include <vector>
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAILED %s:%d: %s\n", __FILE__, __LINE__, #c); exit(1); } } while (0)

struct Buf { void * contents; };
struct Slice { size_t off; Buf buf; size_t len; };
struct Backend {
    struct { uint64_t tokens = 0; } st;
    struct { bool verbose = false; } opt;
    struct { bool active = false; void flush_pending(int) {} } dflash;
    struct Kv { int n = 0; bool bad = false; void poison(const char *) { bad = true; } void truncate(int k) { n = std::min(n, k); } bool failed() const { return bad; } } pager, * kvp = &pager;
    int rt = 0, UB = 32, n_past = 0;
    bool broken = false, ver_valid = false, opt_exact_1cb = true, exact = true;
    bool stops() const { return exact; } // the token waits for experts
    void breaks(const char *) { broken = true; }
    std::vector<int32_t> tok_history;
    // The state is a hash of all tokens so far: a token that is lost, done twice or done without its experts changes it.
    uint64_t state = 1; float logits = 0;
    size_t gdn_bak_bytes = sizeof(state);
    std::vector<Slice> gdn_bak_slices{{0, {&state}, sizeof(state)}};
    std::multiset<int> stalls; // positions whose experts come too late, once for each entry
    const float * eval_ubatch(const int32_t * t, int T, bool want) {
        if (broken) return nullptr;
        for (int i = 0; i < T; ++i) {
            if (T == 1 && exact) if (auto s = stalls.find(n_past); s != stalls.end()) { stalls.erase(s); late = true; }
            state = (state ^ (uint64_t) t[i]) * 1099511628211ull + (late ? 1 : 0);
            tok_history.push_back(t[i]); ++n_past; ++pager.n;
        }
        st.tokens += (uint64_t) T;
        logits = (float) (state % 100003);
        return want ? &logits : nullptr;
    }
#include "late_token.h"
};

int main() {
    std::vector<int32_t> text; for (int i = 0; i < 200; ++i) text.push_back(i * 7 + 3);
    auto good = [&](const Backend & b, const Backend & ref) { return b.state == ref.state && b.n_past == ref.n_past && b.tok_history == ref.tok_history && b.pager.n == ref.pager.n && !b.late && !b.broken; };
    Backend ref; for (int32_t t : text) ref.eval(&t, 1, false);
    { // the very first stall, without a warning before it, and several at one token
        Backend b; b.stalls = {0, 57, 57, 57, 199};
        const float * lg = nullptr; for (int32_t t : text) lg = b.eval(&t, 1, true);
        CHECK(b.stalls.empty() && lg && good(b, ref));
    }
    for (int n : {33, 65, 97}) { // a prompt whose last piece is one token
        Backend a, b; b.stalls = {n - 1};
        const float * x = a.eval(text.data(), n, true), * y = b.eval(text.data(), n, true);
        CHECK(b.stalls.empty() && x && y && *x == *y && good(b, a));
    }
    { // pieces of one token: a stall at one must not reach the next ones
        Backend b; b.UB = 1; b.stalls = {3, 90}; CHECK(b.eval(text.data(), 200, true) && b.stalls.empty() && good(b, ref));
    }
    { // it never comes: an error, and the lost token does not count
        Backend b; for (int i = 0; i < 6; ++i) b.stalls.insert(40);
        CHECK(b.eval(text.data(), 40, true) && !b.eval(&text[40], 1, true));
        CHECK(b.broken && b.pager.bad && b.n_past == 40 && b.tok_history.size() == 40);
    }
    { // the fast mode needs no copy
        Backend b; b.exact = false; for (int32_t t : text) b.eval(&t, 1, false);
        CHECK(b.step_copy.empty() && good(b, ref));
    }
    printf("late token: passed\n");
}
