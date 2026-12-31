// smol-kvcheck: does the disk-backed K/V store give the same answers as the one in memory?
// Compares logits, so it needs no judgement. Run it once on every new Mac.
//
//   smol-kvcheck MODEL.gguf --kv-dir DIR [--cache-mib N] [--long N]
//
// Checks 1 to 4 use exact expert routing (slow, a few minutes), because the fast mode depends on which experts
// happen to be in memory. Check 5 uses the fast mode and measures speed and memory up to --long tokens.
#import <Foundation/Foundation.h>
#include <mach/mach.h>

#include "smol/engine.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>
#include <unistd.h>
#include <vector>

#ifndef SMOL_SHADER_DIR
#define SMOL_SHADER_DIR "."
#endif

static double wall() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
static double footprint_mib() {
    task_vm_info_data_t i; mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    return task_info(mach_task_self(), TASK_VM_INFO, (task_info_t) &i, &n) == KERN_SUCCESS ? (double) i.phys_footprint / 1048576.0 : -1.0;
}
static int bad = 0;
static void verdict(const char * what, bool ok) { printf("%s  %s\n", ok ? "PASS" : "FAIL", what); fflush(stdout); bad += !ok; }

using Row = std::vector<float>;
static std::unique_ptr<smol::Engine> engine(const smol::Options & o) {
    auto e = std::make_unique<smol::Engine>();
    std::string err;
    if (!e->init(o, err)) { printf("FAIL  engine: %s\n", err.c_str()); exit(1); }
    return e;
}
// Token ids that are ordinary text pieces in every Qwen vocabulary; the content does not matter here.
static std::vector<int32_t> text(int n) {
    std::vector<int32_t> t; uint32_t x = 12345;
    for (int i = 0; i < n; ++i) { x = x * 1664525u + 1013904223u; t.push_back((int32_t) (1000 + (x >> 8) % 40000)); }
    return t;
}
static bool feed(smol::Engine & e, const std::vector<int32_t> & t, size_t from, size_t to, std::vector<Row> & out, int singles) {
    const size_t bulk = to - (size_t) singles;
    auto keep = [&](const float * l) { if (l) out.emplace_back(l, l + e.n_vocab()); return l != nullptr; };
    if (bulk > from && !keep(e.eval(t.data() + from, (int) (bulk - from), true))) return false;
    for (size_t i = std::max(bulk, from); i < to; ++i) if (!keep(e.step(t[i], true))) return false;
    return true;
}
// limit 0: the same bits. Check 1 compares two different kernels, which Apple's compiler may round differently.
static bool same(const std::vector<Row> & a, const std::vector<Row> & b, const char * what, double limit = 0) {
    bool ok = a.size() == b.size() && !a.empty();
    double worst = 0; size_t tops = 0; bool finite = true, bits = true;
    for (size_t i = 0; ok && i < a.size(); ++i) {
        for (size_t j = 0; j < a[i].size(); ++j) {
            finite = finite && std::isfinite(a[i][j]) && std::isfinite(b[i][j]);
            worst = std::max(worst, (double) std::fabs(a[i][j] - b[i][j]));
        }
        bits = bits && memcmp(a[i].data(), b[i].data(), a[i].size() * sizeof(float)) == 0;
        tops += std::max_element(a[i].begin(), a[i].end()) - a[i].begin() == std::max_element(b[i].begin(), b[i].end()) - b[i].begin();
    }
    if (!finite) printf("      some logits are not numbers\n");
    if (ok && worst != 0) printf("      largest logit difference %.6f, same best token %zu of %zu\n", worst, tops, a.size());
    const bool pass = ok && finite && (limit == 0 ? bits : worst <= limit && tops == a.size());
    verdict(what, pass);
    return pass;
}

int main(int argc, char ** argv) {
    @autoreleasepool {
    smol::Options o;
    o.shader_dir = SMOL_SHADER_DIR; o.cache_mib = 2600; o.n_ctx = 16384;
    int longest = 32768;
    for (int i = 1; i < argc; ++i) {
        const std::string a = argv[i];
        if (a == "--kv-dir" && i + 1 < argc) o.kv_dir = argv[++i];
        else if (a == "--cache-mib" && i + 1 < argc) o.cache_mib = (size_t) atoi(argv[++i]);
        else if (a == "--long" && i + 1 < argc) longest = atoi(argv[++i]);
        else if (a[0] != '-') o.model = a;
        else { o.model.clear(); break; }
    }
    if (o.model.empty() || o.kv_dir.empty()) { printf("usage: smol-kvcheck MODEL.gguf --kv-dir DIR [--cache-mib N] [--long N]\n"); return 2; }
    const std::string dir = o.kv_dir, talk = dir + "/kvcheck";
    const char * exact[][2] = {{"SMOL_GPU_ROUTE", "0"}, {"SMOL_PF_CAP", "0"}, {"SMOL_CACHE_PRIOR", "0"}, {"SMOL_PF_CACHE_PRIOR", "0"}, {"SMOL_AMX_PF_FRAC", "0"}};
    for (auto & e : exact) setenv(e[0], e[1], 1);

    const std::vector<int32_t> t = text(6400);
    {
        printf("1. Short text: K/V in memory against K/V on disk\n");
        std::vector<Row> a, b;
        { smol::Options m = o; m.kv_dir.clear(); auto e = engine(m); feed(*e, t, 0, 700, a, 5); feed(*e, t, 700, 1500, a, 3); }
        { auto e = engine(o); feed(*e, t, 0, 700, b, 5); feed(*e, t, 700, 1500, b, 3); }
        same(a, b, "the same best tokens, logits within 0.05", 0.05);
    }
    std::vector<Row> big;
    {
        printf("2. Longer than 2,048 tokens: everything in memory against a pool that is far too small\n");
        std::vector<Row> small;
        { smol::Options m = o; m.kv_pool_mib = 256; auto e = engine(m); feed(*e, t, 0, 6000, big, 6); }
        {
            smol::Options m = o; m.kv_pool_mib = 1; auto e = engine(m); feed(*e, t, 0, 6000, small, 6);
            printf("      %llu blocks came back from the file\n", (unsigned long long) e->stats().kv_read_blocks);
            verdict("the small pool really used the file", e->stats().kv_read_blocks > 0);
            std::string err;
            verdict("the conversation was stored", e->save_session(talk, err));
            if (!err.empty()) printf("      %s\n", err.c_str());
        }
        same(big, small, "the same logits, bit for bit");
    }
    {
        printf("3. The stored conversation in a new engine\n");
        std::vector<Row> a, b;
        std::string err;
        auto e = engine(o);
        const double t1 = wall();
        verdict("it opens", e->load_session(talk, err));
        if (!err.empty()) printf("      %s\n", err.c_str());
        printf("      %d tokens back in %.2f s\n", e->pos(), wall() - t1);
        feed(*e, t, 6000, 6200, a, 4);
        e->reset(); feed(*e, t, 0, 6000, b, 6); b.clear(); feed(*e, t, 6000, 6200, b, 4);
        same(a, b, "it goes on exactly as if it had never been closed");
        printf("4. Snapshots in one engine\n");
        smol::StateSnapshot s; std::vector<Row> c, d;
        e->save_state(s); feed(*e, t, 6200, 6300, c, 2);
        e->reset(); feed(*e, t, 100, 900, d, 1); d.clear();
        e->restore_state(s); feed(*e, t, 6200, 6300, d, 2);
        same(c, d, "back to the snapshot after other work");
    }
    for (const char * x : {".kv", ".state"}) unlink((talk + x).c_str());
    for (auto & e : exact) unsetenv(e[0]);

    printf("5. Fast mode, up to %d tokens\n", longest);
    printf("      %9s  %12s  %12s  %10s  %10s\n", "tokens", "reading/s", "writing/s", "in memory", "footprint");
    {
        smol::Options m = o; m.n_ctx = longest + 64;
        auto e = engine(m);
        const std::vector<int32_t> l = text(longest + 64);
        size_t at = 0; bool ok = true;
        for (size_t next = 2048; ok && at < (size_t) longest; next *= 2) {
            next = std::min(next, (size_t) longest);
            const size_t from = at, bulk = next - 24;
            const double a = wall();
            while (ok && at < bulk) {
                @autoreleasepool {
                    const size_t n = std::min<size_t>(512, bulk - at);
                    const bool last = at + n == bulk;
                    const float * lg = e->eval(l.data() + at, (int) n, last);
                    at += n;
                    ok = e->pos() == (int) at && (lg || !last);
                }
            }
            const double b = wall();
            const uint64_t p0 = e->stats().kv_picks, h0 = e->stats().kv_hits;
            for (; ok && at < next; ++at) ok = e->step(l[at], true) != nullptr;
            const double c = wall();
            const double picks = (double) (e->stats().kv_picks - p0), hits = (double) (e->stats().kv_hits - h0);
            printf("      %9zu  %12.1f  %12.2f  %9.1f%%  %6.0f MiB\n", at, (double) (bulk - from) / (b - a), 24 / (c - b), picks > 0 ? 100 * hits / picks : 100.0, footprint_mib());
            fflush(stdout);
        }
        verdict("no error on the way", ok && e->pos() == longest);
    }
    printf(bad ? "\n%d checks FAILED\n" : "\nAll checks passed\n", bad);
    return bad ? 1 : 0;
    }
}
