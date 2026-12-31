// The server's memory changes during a hold, and reading again after an error, with an invented engine.
// server_parts.h is cut out of tools/smol_server.mm by tests/run.sh.
#include "tools/hold.h"
#include "core/routing.h"
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAILED %s:%d: %s\n", __FILE__, __LINE__, #c); exit(1); } } while (0)
static std::atomic<bool> g_stop_requested{false};
static double wall_now() { return 0; }
namespace smol {
struct StateSnapshot { std::vector<uint8_t> payload; std::shared_ptr<void> ext; std::vector<int32_t> toks; };
struct RoutingState { std::string word, now; float hits; };
}

struct Eng {
    std::atomic<int> idles{0}, sizes{0};
    size_t set_cache_mib(size_t m, std::string &) { ++sizes; return m; }
    std::string word = "auto";
    bool set_routing(const std::string & w, std::string &) { word = w; return true; }
    smol::RoutingState routing() const { return {word, word == "auto" ? "exact" : word, word == "fast" ? 0.9666f : -1.0f}; }
    void set_quiet(bool) {}
    bool idle_step() { ++idles; usleep(20000); return true; } // there is always more to fill
    std::vector<int32_t> held; size_t read = 0; bool broken = false, bad_snapshot = false; int fail_evals = 0; float lg = 1;
    int pos() const { return (int) held.size(); }
    void reset() { held.clear(); broken = false; }
    void restore_state(const smol::StateSnapshot & s) { if (bad_snapshot) { broken = true; return; } held = s.toks; broken = false; }
    const float * eval(const int32_t * t, int n, bool want) {
        if (fail_evals > 0) { --fail_evals; broken = true; }
        if (broken) return nullptr;
        held.insert(held.end(), t, t + n); read += (size_t) n;
        return want ? &lg : nullptr;
    }
};
struct Server {
    struct { int ubatch = 512; std::string kv_dir = "x"; } cfg;
    Eng eng;
    std::mutex infer_mu;
#include "server_parts.h"
};

int main() {
    { // a new size and a hold together, while the cache is being filled
        Server s; s.filling = true;
        std::thread t([&] { s.keep_house(); });
        while (s.eng.idles < 3) usleep(1000);
        s.want_cache_mib = 260; s.set_hold(true); // as POST /v1/memory does when it doesn't get the lock
        for (int i = 0; i < 100 && s.want_cache_mib >= 0; ++i) usleep(10000);
        CHECK(s.want_cache_mib < 0 && s.cache_mib_now == 260 && s.eng.sizes == 1 && s.hold.on());
        usleep(50000); const int at = s.eng.idles; usleep(400000);
        CHECK(s.eng.idles == at && s.filling); // nothing is read while it holds
        s.set_hold(false); while (s.eng.idles < at + 3) usleep(1000); // and it goes on afterwards
        g_stop_requested = true; t.join(); g_stop_requested = false;
    }
    { // another word for the routing, also while it holds, without a new size
        Server s; s.apply_memory(); CHECK(s.route_word == (int) smol::Route::by_hits && s.route_now == (int) smol::Route::exact && s.hits_permille == -1);
        std::thread t([&] { s.keep_house(); });
        s.set_hold(true); s.want_routing = (int) smol::Route::fast;
        for (int i = 0; i < 100 && s.route_now != (int) smol::Route::fast; ++i) usleep(10000);
        CHECK(s.want_routing < 0 && s.eng.word == "fast" && s.route_word == (int) smol::Route::fast && s.route_now == (int) smol::Route::fast && s.hits_permille == 967 && s.eng.sizes == 0);
        g_stop_requested = true; t.join(); g_stop_requested = false;
    }
    std::vector<int32_t> talk; for (int i = 0; i < 5000; ++i) talk.push_back(i);
    auto turn = [&](Server & s, size_t n) { s.turn_tokens.assign(talk.begin(), talk.begin() + (long) n); s.turn_kv.payload = {1}; s.turn_kv.ext = std::make_shared<int>(1); s.turn_kv.toks = s.turn_tokens; s.eng.broken = true; };
    { Server s; turn(s, 4900); CHECK(s.read_again(talk) && s.eng.held == talk && s.eng.read == 100 && !s.turn_tokens.empty()); }
    { Server s; turn(s, 4900); s.turn_tokens[3] = -1; CHECK(s.read_again(talk) && s.eng.held == talk && s.eng.read == 5000); } // another conversation
    { Server s; turn(s, 4900); s.turn_kv.ext = nullptr; CHECK(s.read_again(talk) && s.eng.read == 5000); }        // no clone of the K/V file
    { Server s; s.cfg.kv_dir = ""; turn(s, 4900); s.turn_kv = {}; CHECK(s.read_again(talk) && s.eng.read == 5000); } // made from a lost state
    { Server s; turn(s, 4900); s.eng.bad_snapshot = true; CHECK(s.read_again(talk) && s.eng.held == talk && s.turn_tokens.empty()); }
    { // it fails from the snapshot: the second attempt starts from nothing
        Server s; turn(s, 4900); s.eng.fail_evals = 1;
        CHECK(!s.read_again(talk) && s.turn_tokens.empty()); CHECK(s.read_again(talk) && s.eng.held == talk && s.eng.read == 5000);
    }
    printf("server parts: passed\n");
}
