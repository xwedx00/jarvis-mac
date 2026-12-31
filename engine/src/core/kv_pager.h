// Disk-backed K/V storage for sparse-attention layers (Qwen Sparse Attention).
//
// Every token leaves a key and a value in each attention layer. At 1,048,576 tokens that is 10.6 GiB for
// Qwen4-35B-A3B at 8 bits. The model itself reads only the best 512 blocks of 4 tokens per step, so this
// class keeps a fixed pool of blocks in memory and the rest in one file:
//
//   pool   [layer][slot]   the blocks in use, in the caller's buffers (Metal shared memory on a Mac)
//   index  [layer][block]  one small key per block, always in memory: 136 bytes, 340 MiB at 1M tokens
//   file                   header | K/V records, one region per layer | index, one region per layer
//
// Plain C++17 without Metal, so the whole class is tested on Linux (tests/test_kv_pager.cpp).
// Prior art: HorizonKV (ashhart/HKV), Merc (ayaangazali/merc), MFlashKV. This is an own implementation.
#pragma once

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include <dirent.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <sys/clonefile.h>
#endif

namespace smol {

struct KvPagerConfig {
    int         n_layers     = 10;
    int         block_tokens = 4;    // the model's indexer.compress_ratio
    int         topk_blocks  = 512;  // the model's indexer.top_k / block_tokens
    int         codes_bytes  = 512;  // int8 codes of one K (or V) row
    int         scales_bytes = 32;   // fp16 scales of one K (or V) row
    int         idx_codes    = 128;  // int8 codes of one index key
    int         idx_scales   = 8;    // fp16 scales of one index key
    int         slots        = 6144; // blocks in memory, per layer
    int         max_tokens   = 16384;
    int         io_threads   = 8;
    uint64_t    fingerprint  = 0;    // of the model: a file from another model is refused
    std::string dir;
};

struct KvPagerStats {
    uint64_t picks = 0, hits = 0, evictions = 0;
    uint64_t read_blocks = 0, read_calls = 0, write_blocks = 0, write_calls = 0;
    double   t_read = 0, t_write = 0, t_topk = 0;
};

// Which rows a query attends to: `n_rows` token rows, found through list[off + i / 4].
struct KvSelMeta { int32_t off; int32_t n_rows; };

// A file that removes itself when its last owner is gone (unless it is kept).
class KvFile {
public:
    int         fd = -1;
    std::string path;
    bool        keep = false;
    ~KvFile() {
        if (fd >= 0) close(fd);
        if (!keep && !path.empty()) unlink(path.c_str());
    }
};

class KvPager {
public:
    static constexpr uint64_t MAGIC   = 0x31564b4c4f4d53ull; // "SMOLKV1"
    static constexpr size_t   HEADER  = 16384;               // one Apple page

    KvPager() = default;
    KvPager(const KvPager &) = delete;
    KvPager & operator=(const KvPager &) = delete;
    ~KvPager() {
        { std::lock_guard<std::mutex> l(pm); quit = true; }
        pcv.notify_all();
        for (auto & t : pool) t.join();
    }

    bool open(const KvPagerConfig & c, std::string & err) {
        cfg = c;
        const int need = min_slots(1, 64); // begin_eval checks the real chunk size
        if (cfg.slots < need) {
            err = "the K/V pool holds " + std::to_string(cfg.slots) + " blocks a layer, it needs at least " + std::to_string(need);
            return false;
        }
        rec    = (size_t) cfg.block_tokens * 2 * (size_t) (cfg.codes_bytes + cfg.scales_bytes);
        nb_max = (cfg.max_tokens + cfg.block_tokens - 1) / cfg.block_tokens;
        if (mkdir(cfg.dir.c_str(), 0700) != 0 && errno != EEXIST) {
            err = "cannot create " + cfg.dir + ": " + strerror(errno);
            return false;
        }
        remove_stale();
        L.assign((size_t) cfg.n_layers, Layer{});
        for (auto & l : L) {
            l.slot_of.assign((size_t) nb_max, -1);
            l.block_of.assign((size_t) cfg.slots, -1);
            l.stamp.assign((size_t) cfg.slots, 0);
            l.ref.assign((size_t) cfg.slots, 0);
            l.dirty.assign((size_t) cfg.slots, 0);
        }
        for (int i = 0; i < std::max(1, cfg.io_threads); ++i) pool.emplace_back([this] { run(); });
        live = create(file_name("live"), err);
        if (!live) return false;
        reset();
        return true;
    }

    // The caller's buffers. K/V: slots * block_tokens rows each. Index: any capacity, rebind after growing it.
    void bind_kv(int il, void * k, void * v, void * ks, void * vs) {
        auto & l = L[(size_t) il];
        l.k = (uint8_t *) k; l.v = (uint8_t *) v; l.ks = (uint8_t *) ks; l.vs = (uint8_t *) vs;
    }
    void bind_index(int il, void * codes, void * scales, int cap_blocks) {
        auto & l = L[(size_t) il];
        l.ic = (uint8_t *) codes; l.is = (uint8_t *) scales; l.icap = cap_blocks;
    }

    static int blocks_for(int tokens, int r) { return (tokens + r - 1) / r; }
    // Pool size that serves `queries` at once while a chunk of the given size is being written.
    int min_slots(int queries, int chunk = 512) const {
        return queries * cfg.topk_blocks + chunk / cfg.block_tokens + 2;
    }
    // How many queries one pass may hold, so that all their blocks fit in the pool together.
    int pass_queries(int pos0, int T, int limit) const {
        const int nb = blocks_for(pos0 + T, cfg.block_tokens);
        int q = std::min(T, limit);
        if (nb > cfg.slots) q = std::min(q, (cfg.slots - T / cfg.block_tokens - 2) / cfg.topk_blocks);
        return std::max(1, q);
    }
    // True when every query of the chunk sees at most topk blocks: nothing to choose, no scores needed.
    bool all_visible(int pos0, int T) const { return (pos0 + T) / cfg.block_tokens <= cfg.topk_blocks; }

    // Give the new tokens [pos0, pos0 + T) a place in every layer. rows[il * T + t] is the row token t writes to.
    bool begin_eval(int pos0, int T, int32_t * rows, int rows_stride) {
        std::lock_guard<std::mutex> g(mu);
        if (failed()) return false;
        const int r = cfg.block_tokens;
        if (T <= 0 || pos0 < 0 || pos0 != n_tok) return fail("begin_eval at " + std::to_string(pos0) + ", expected " + std::to_string(n_tok));
        if (pos0 + T > cfg.max_tokens) return fail("the context is full: " + std::to_string(cfg.max_tokens) + " tokens");
        const int b0 = pos0 / r, b1 = (pos0 + T - 1) / r;
        if (b1 - b0 + 1 + cfg.topk_blocks > cfg.slots) return fail("the chunk is too large for the K/V pool");
        hot = b0;
        for (int il = 0; il < cfg.n_layers; ++il) {
            auto & l = L[(size_t) il];
            ++l.pass;
            for (int b = b0; b <= b1; ++b) {
                int s = l.slot_of[(size_t) b];
                if (s < 0) {
                    s = take_slot(il);
                    if (s < 0) return false;
                    map(l, b, s);
                    // Only the first block can hold earlier tokens (after a restore, or if it was moved out).
                    if (b == b0 && pos0 % r != 0) {
                        std::vector<std::pair<int, int>> one{{b, s}};
                        if (!read_blocks(il, one)) return false;
                    }
                }
                if (!l.dirty[(size_t) s]) { l.dirty[(size_t) s] = 1; l.n_dirty++; }
                l.ref[(size_t) s] = 1;
            }
            for (int t = 0; t < T; ++t) {
                rows[(size_t) il * rows_stride + t] = l.slot_of[(size_t) ((pos0 + t) / r)] * r + (pos0 + t) % r;
            }
        }
        n_tok = pos0 + T;
        return true;
    }

    // After the chunk was computed. Writes finished blocks early once the pool is nearly full, in long runs.
    bool end_eval() {
        std::lock_guard<std::mutex> g(mu);
        if (failed()) return false;
        if (blocks_for(n_tok, cfg.block_tokens) + 256 < cfg.slots) return true;
        const int whole = n_tok / cfg.block_tokens;
        bool due = false;
        for (auto & l : L) due = due || l.n_dirty >= 64;
        return due ? write_dirty(whole) : true;
    }

    // Every query of the chunk sees all blocks so far. One shared list; each query stops at its own row count.
    bool list_all(int il, int pos0, int T, int32_t * list, KvSelMeta * meta) {
        std::lock_guard<std::mutex> g(mu);
        if (failed()) return false;
        auto & l = L[(size_t) il];
        const int nb = blocks_for(pos0 + T, cfg.block_tokens);
        pick.resize((size_t) nb);
        for (int b = 0; b < nb; ++b) pick[(size_t) b] = b;
        ++l.pass;
        if (!make_resident(il, pick)) return false;
        for (int b = 0; b < nb; ++b) list[b] = l.slot_of[(size_t) b];
        for (int t = 0; t < T; ++t) meta[t] = {0, pos0 + t + 1};
        return true;
    }

    // Choose the blocks of queries [t0, t0 + Q) from their scores and bring them into the pool.
    // scores[q * stride + b] is the score of block b. list needs Q * (topk + 1) entries, meta is indexed by t.
    // Lists are in block order, so the result does not depend on the pool size.
    bool select(int il, int pos0, int t0, int Q, const float * scores, int stride, int32_t * list, KvSelMeta * meta) {
        std::lock_guard<std::mutex> g(mu);
        if (failed()) return false;
        auto & l = L[(size_t) il];
        const int r = cfg.block_tokens, w = cfg.topk_blocks + 1;
        const double a = now();
        parallel(Q, [&](int q) {
            thread_local std::vector<float> tmp;
            const int n = pos0 + t0 + q + 1, whole = n / r, tail = n % r;
            int32_t * out = list + (size_t) q * w;
            int k = topk(scores + (size_t) q * stride, whole, cfg.topk_blocks, tmp, out);
            meta[t0 + q] = {q * w, k * r + tail};
            if (tail) out[k++] = whole; // the query's own unfinished block
        });
        st.t_topk += now() - a;
        pick.clear();
        ++l.pass;
        for (int q = 0; q < Q; ++q) {
            const int k = blocks_for(meta[t0 + q].n_rows, r);
            for (int i = 0; i < k; ++i) pick.push_back(list[(size_t) q * w + i]);
        }
        if (Q > 1) {
            std::sort(pick.begin(), pick.end());
            pick.erase(std::unique(pick.begin(), pick.end()), pick.end());
        }
        if (!make_resident(il, pick)) return false;
        for (int q = 0; q < Q; ++q) {
            const int k = blocks_for(meta[t0 + q].n_rows, r);
            for (int i = 0; i < k; ++i) {
                int32_t & e = list[(size_t) q * w + i];
                e = l.slot_of[(size_t) e];
            }
        }
        return true;
    }

    // Forget every token from n on (rejected draft tokens).
    void truncate(int n) {
        std::lock_guard<std::mutex> g(mu);
        if (n >= n_tok) return;
        const int r = cfg.block_tokens, b0 = blocks_for(n, r), b1 = blocks_for(n_tok, r);
        for (auto & l : L) {
            for (int b = b0; b < b1; ++b) {
                const int s = l.slot_of[(size_t) b];
                if (s >= 0) unmap(l, b, s);
            }
            l.idx_done = std::min(l.idx_done, n / r);
        }
        n_tok = n;
        hot   = n / r;
    }

    void reset() {
        std::lock_guard<std::mutex> g(mu);
        clear_maps();
        error.clear();
        bad.store(false);
        // Give the space back, and keep the old text out of the next snapshot.
        if (live && ftruncate(live->fd, 0) != 0) fail("cannot empty the K/V file: " + std::string(strerror(errno)));
    }

    // Everything up to now goes to the file, then the file is cloned. On APFS the clone costs no time and no
    // space until one of the two changes. The result is independent of what the engine does next.
    std::shared_ptr<KvFile> snapshot(const std::string & path, uint64_t tag, bool keep, std::string & err) {
        std::lock_guard<std::mutex> g(mu);
        if (failed()) { err = error; return nullptr; }
        if (!write_dirty(nb_max) || !write_index() || !write_header(tag)) { err = error; return nullptr; }
        return clone(live->path, path, keep, err);
    }

    // Continue from a snapshot of n tokens. The index buffers must be bound with room for n / 4 blocks.
    bool restore(const std::string & path, int n, uint64_t tag, std::string & err) {
        std::lock_guard<std::mutex> g(mu);
        Header h{};
        const int f = ::open(path.c_str(), O_RDONLY);
        const bool got = f >= 0 && pread(f, &h, sizeof(h), 0) == (ssize_t) sizeof(h);
        if (f >= 0) close(f);
        if (!got) { err = "cannot read " + path; return false; }
        Header want = header(tag);
        want.n_tokens = h.n_tokens;
        if (memcmp(&h, &want, sizeof(h)) != 0 || (int64_t) n > h.n_tokens) {
            err = path + " was made by another model, another context size or another session";
            return false;
        }
        const int whole = n / cfg.block_tokens;
        for (auto & l : L) if (l.icap < whole) { err = "index buffer too small"; return false; }
        auto next = clone(path, file_name("live"), false, err);
        if (!next) return false;
        live = std::move(next);
        clear_maps();
        error.clear();
        bad.store(false);
        n_tok = n;
        hot   = n / cfg.block_tokens;
        std::atomic<bool> ok{true};
        parallel(cfg.n_layers * 2, [&](int j) {
            auto & l = L[(size_t) (j / 2)];
            const bool sc = j % 2;
            const size_t len = (size_t) whole * (sc ? cfg.idx_scales : cfg.idx_codes);
            if (!io_all(false, sc ? l.is : l.ic, len, idx_off(j / 2, sc, 0))) ok = false;
        });
        for (auto & l : L) l.idx_done = whole;
        if (!ok) { err = "cannot read the index from " + path; fail(err); return false; }
        return true;
    }

    // An error outside this class (the caller's buffers). Every later step fails until reset().
    void poison(const std::string & what) { std::lock_guard<std::mutex> g(mu); fail(what); }

    std::string snapshot_name() { return file_name("snap"); }
    int  tokens() const { return n_tok; }
    bool failed() const { return bad.load(); }
    std::string error_text() { std::lock_guard<std::mutex> g(mu); return error; }
    const KvPagerStats & stats() const { return st; }
    const KvPagerConfig & config() const { return cfg; }
    int  resident(int il) const { int n = 0; for (int b : L[(size_t) il].block_of) n += b >= 0; return n; }

    // Test hooks: make the next reads or writes fail.
    std::atomic<int> test_fail_reads{0}, test_fail_writes{0};

    // The k best blocks in block order. Ties go to the newer block. Scores are sums of max(0, x), so
    // anything else (NaN included) counts as zero.
    static int topk(const float * s, int n, int k, std::vector<float> & tmp, int32_t * out) {
        if (n <= k) { for (int i = 0; i < n; ++i) out[i] = i; return n; }
        auto val = [](float x) { return x > 0.0f ? x : 0.0f; };
        // At a million tokens there are 262,144 blocks. A sample gives a floor that a few hundred more than k
        // blocks reach; only those are sorted out. If the floor was too high, take everything.
        thread_local std::vector<int32_t> at_or_above;
        at_or_above.resize((size_t) n);
        int m = 0;
        const int step = n / (8 * k);
        if (step > 1) {
            tmp.clear();
            for (int i = 0; i < n; i += step) tmp.push_back(val(s[i]));
            const int rank = std::min((int) tmp.size() - 1, k / step + k / step / 4 + 16);
            std::nth_element(tmp.begin(), tmp.begin() + rank, tmp.end(), std::greater<float>());
            const float floor = tmp[(size_t) rank];
            for (int i = 0; i < n; ++i) { at_or_above[(size_t) m] = i; m += val(s[i]) >= floor; }
        }
        if (m < k) for (m = 0; m < n; ++m) at_or_above[(size_t) m] = m;
        tmp.resize((size_t) m);
        for (int i = 0; i < m; ++i) tmp[(size_t) i] = val(s[at_or_above[(size_t) i]]);
        std::nth_element(tmp.begin(), tmp.begin() + (k - 1), tmp.end(), std::greater<float>());
        const float cut = tmp[(size_t) (k - 1)];
        int above = 0;
        for (int i = 0; i < m; ++i) above += val(s[at_or_above[(size_t) i]]) > cut;
        int ties = k - above, at = k;
        for (int i = m - 1; i >= 0 && at > 0; --i) {
            const int b = at_or_above[(size_t) i];
            const float v = val(s[b]);
            if (v > cut || (v == cut && ties-- > 0)) out[--at] = b;
        }
        return k;
    }

private:
    struct Layer {
        uint8_t * k = nullptr, * v = nullptr, * ks = nullptr, * vs = nullptr, * ic = nullptr, * is = nullptr;
        int icap = 0, idx_done = 0, hand = 0, n_dirty = 0, n_used = 0;
        uint32_t pass = 0;
        std::vector<int32_t>  slot_of, block_of;
        std::vector<uint32_t> stamp;
        std::vector<uint8_t>  ref, dirty;
    };
    struct Header {
        uint64_t magic, fingerprint, tag;
        int64_t  n_tokens, max_tokens;
        int32_t  n_layers, block_tokens, codes, scales, idx_codes, idx_scales;
    };

    KvPagerConfig cfg;
    KvPagerStats  st;
    std::vector<Layer> L;
    std::shared_ptr<KvFile> live;
    size_t rec = 0;
    int nb_max = 0, n_tok = 0, hot = 0;
    std::vector<int> pick;
    std::mutex mu;
    std::string error;
    std::atomic<bool> bad{false};
    std::atomic<int>  io_errno{0};

    static double now() {
        return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
    }
    bool fail(const std::string & what) {
        if (!bad.exchange(true)) error = what;
        return false;
    }

    void clear_maps() {
        for (auto & l : L) {
            std::fill(l.slot_of.begin(), l.slot_of.end(), -1);
            std::fill(l.block_of.begin(), l.block_of.end(), -1);
            std::fill(l.stamp.begin(), l.stamp.end(), 0u);
            std::fill(l.ref.begin(), l.ref.end(), (uint8_t) 0);
            std::fill(l.dirty.begin(), l.dirty.end(), (uint8_t) 0);
            l.idx_done = l.hand = l.n_dirty = l.n_used = 0;
            l.pass = 0;
        }
        n_tok = hot = 0;
    }
    static void map(Layer & l, int b, int s) {
        l.slot_of[(size_t) b] = s; l.block_of[(size_t) s] = b; l.n_used++;
        l.stamp[(size_t) s] = l.pass; l.ref[(size_t) s] = 1;
    }
    static void unmap(Layer & l, int b, int s) {
        l.slot_of[(size_t) b] = -1; l.block_of[(size_t) s] = -1; l.n_used--;
        if (l.dirty[(size_t) s]) { l.dirty[(size_t) s] = 0; l.n_dirty--; }
    }

    // A free slot, or the first one not used lately (second chance). Never a block of the running chunk
    // and never one this pass needs.
    int take_slot(int il) {
        auto & l = L[(size_t) il];
        for (int i = 0; i < 3 * cfg.slots; ++i) {
            const int s = l.hand;
            l.hand = l.hand + 1 == cfg.slots ? 0 : l.hand + 1;
            const int b = l.block_of[(size_t) s];
            if (b < 0) return s;
            if (l.n_used < cfg.slots) continue; // there is a free one: keep walking
            if (b >= hot || l.stamp[(size_t) s] == l.pass) continue;
            if (l.ref[(size_t) s]) { l.ref[(size_t) s] = 0; continue; }
            // Only blocks before the running chunk: later layers have not computed theirs yet.
            if (l.dirty[(size_t) s] && !write_dirty(hot)) return -1;
            unmap(l, b, s);
            st.evictions++;
            return s;
        }
        fail("no free block in the K/V pool");
        return -1;
    }

    // blocks: unique, ascending
    bool make_resident(int il, const std::vector<int> & blocks) {
        auto & l = L[(size_t) il];
        std::vector<std::pair<int, int>> miss;
        for (int b : blocks) {
            const int s = l.slot_of[(size_t) b];
            if (s < 0) { miss.push_back({b, -1}); continue; }
            l.stamp[(size_t) s] = l.pass;
            l.ref[(size_t) s]   = 1;
        }
        st.picks += blocks.size();
        st.hits  += blocks.size() - miss.size();
        if (miss.empty()) return true;
        for (auto & m : miss) {
            m.second = take_slot(il);
            if (m.second < 0) return false;
            map(l, m.first, m.second);
        }
        return read_blocks(il, miss);
    }

    off_t kv_off(int il, int b) const { return (off_t) (HEADER + ((size_t) il * nb_max + (size_t) b) * rec); }
    off_t idx_off(int il, bool scales, int b) const {
        const size_t base = HEADER + (size_t) cfg.n_layers * nb_max * rec;
        const size_t one  = (size_t) nb_max * (cfg.idx_codes + cfg.idx_scales);
        return (off_t) (base + (size_t) il * one + (scales ? (size_t) nb_max * cfg.idx_codes + (size_t) b * cfg.idx_scales
                                                           : (size_t) b * cfg.idx_codes));
    }

    void iov_of(const Layer & l, int s, iovec * v) const {
        const size_t c = (size_t) cfg.block_tokens * cfg.codes_bytes, q = (size_t) cfg.block_tokens * cfg.scales_bytes;
        v[0] = {l.k  + (size_t) s * c, c};
        v[1] = {l.v  + (size_t) s * c, c};
        v[2] = {l.ks + (size_t) s * q, q};
        v[3] = {l.vs + (size_t) s * q, q};
    }

    // Neighbouring blocks share one call. Each run is at most 32 blocks (139 KB).
    bool transfer(bool write, int il, const std::vector<std::pair<int, int>> & bs) {
        std::vector<std::pair<int, int>> runs; // first, count
        for (int i = 0; i < (int) bs.size(); ++i) {
            if (!runs.empty() && runs.back().second < 32 && bs[(size_t) i].first == bs[(size_t) i - 1].first + 1) runs.back().second++;
            else runs.push_back({i, 1});
        }
        const Layer & l = L[(size_t) il];
        std::atomic<bool> ok{true};
        parallel((int) runs.size(), [&](int j) {
            iovec v[32 * 4];
            const auto [first, count] = runs[(size_t) j];
            for (int i = 0; i < count; ++i) iov_of(l, bs[(size_t) (first + i)].second, v + 4 * i);
            if (!write) { // macOS reads small unaligned pieces page by page past its cache: take the run in whole pages, then copy
                static constexpr size_t PAGE = 16384;
                const size_t from = (size_t) kv_off(il, bs[(size_t) first].first), len = (size_t) count * rec;
                const size_t a = from & ~(PAGE - 1), b = (from + len + PAGE - 1) & ~(PAGE - 1);
                thread_local std::unique_ptr<uint8_t[]> raw;
                thread_local size_t room = 0;
                if (room < b - a) { raw.reset(new uint8_t[b - a + PAGE]); room = b - a; }
                uint8_t * buf = (uint8_t *) (((uintptr_t) raw.get() + PAGE - 1) & ~(uintptr_t) (PAGE - 1));
                if (!read_pages(buf, b - a, (off_t) a, from + len - a)) { ok = false; return; }
                const uint8_t * p = buf + (from - a);
                for (int i = 0; i < 4 * count; ++i) { memcpy(v[i].iov_base, p, v[i].iov_len); p += v[i].iov_len; }
                return;
            }
            if (!io_vec(write, v, 4 * count, kv_off(il, bs[(size_t) first].first))) ok = false;
        });
        if (write) { st.write_blocks += bs.size(); st.write_calls += runs.size(); }
        else       { st.read_blocks  += bs.size(); st.read_calls  += runs.size(); }
        return ok;
    }
    bool read_blocks(int il, const std::vector<std::pair<int, int>> & bs) {
        const double a = now();
        const bool ok = transfer(false, il, bs);
        st.t_read += now() - a;
        return ok || fail("reading the K/V file failed: " + std::string(strerror(io_errno.load())));
    }

    // Write the changed blocks below `end`, in file order.
    bool write_dirty(int end) {
        const double a = now();
        bool ok = true;
        std::vector<std::pair<int, int>> bs;
        for (int il = 0; il < cfg.n_layers && ok; ++il) {
            auto & l = L[(size_t) il];
            bs.clear();
            if (l.n_dirty > 0) {
                for (int s = 0; s < cfg.slots; ++s) {
                    if (l.dirty[(size_t) s] && l.block_of[(size_t) s] < end) bs.push_back({l.block_of[(size_t) s], s});
                }
            }
            if (bs.empty()) continue;
            std::sort(bs.begin(), bs.end());
            ok = transfer(true, il, bs);
            if (ok) for (auto & b : bs) { l.dirty[(size_t) b.second] = 0; l.n_dirty--; }
        }
        st.t_write += now() - a;
        return ok || fail("writing the K/V file failed: " + std::string(strerror(io_errno.load())));
    }
    bool write_index() {
        const int whole = n_tok / cfg.block_tokens;
        std::atomic<bool> ok{true};
        parallel(cfg.n_layers * 2, [&](int j) {
            auto & l = L[(size_t) (j / 2)];
            const bool sc = j % 2;
            const size_t one = (size_t) (sc ? cfg.idx_scales : cfg.idx_codes);
            if (whole <= l.idx_done) return;
            if (!io_all(true, (sc ? l.is : l.ic) + (size_t) l.idx_done * one, (size_t) (whole - l.idx_done) * one, idx_off(j / 2, sc, l.idx_done))) ok = false;
        });
        if (!ok) return fail("writing the index failed: " + std::string(strerror(io_errno.load())));
        for (auto & l : L) l.idx_done = std::max(l.idx_done, whole);
        return true;
    }
    Header header(uint64_t tag) const {
        Header h{};
        h.magic = MAGIC; h.fingerprint = cfg.fingerprint; h.tag = tag;
        h.n_tokens = n_tok; h.max_tokens = cfg.max_tokens;
        h.n_layers = cfg.n_layers; h.block_tokens = cfg.block_tokens; h.codes = cfg.codes_bytes; h.scales = cfg.scales_bytes;
        h.idx_codes = cfg.idx_codes; h.idx_scales = cfg.idx_scales;
        return h;
    }
    bool write_header(uint64_t tag) {
        Header h = header(tag);
        return io_all(true, (uint8_t *) &h, sizeof(h), 0) || fail("writing the K/V file header failed");
    }

    bool io_all(bool write, uint8_t * p, size_t len, off_t off) {
        while (len > 0) {
            iovec v{p, std::min(len, (size_t) 8 << 20)};
            const size_t n = v.iov_len;
            if (!io_vec(write, &v, 1, off)) return false;
            p += n; off += (off_t) n; len -= n;
        }
        return true;
    }
    // Whole pages; the file may end inside the last one, but not before `need` bytes.
    bool read_pages(uint8_t * p, size_t len, off_t off, size_t need) {
        if (test_fail_reads.load() > 0 && test_fail_reads.fetch_sub(1) > 0) { io_errno = EIO; return false; }
        for (size_t at = 0; at < need;) {
            const ssize_t got = pread(live->fd, p + at, len - at, off + (off_t) at);
            if (got < 0 && errno == EINTR) continue;
            if (got <= 0) { io_errno = got == 0 ? EIO : errno; return false; }
            at += (size_t) got;
        }
        return true;
    }
    bool io_vec(bool write, iovec * v, int n, off_t off) {
        auto & inject = write ? test_fail_writes : test_fail_reads;
        if (inject.load() > 0 && inject.fetch_sub(1) > 0) { io_errno = EIO; return false; }
        while (n > 0) {
            const ssize_t got = write ? pwritev(live->fd, v, n, off) : preadv(live->fd, v, n, off);
            if (got < 0 && errno == EINTR) continue;
            if (got <= 0) { io_errno = got == 0 ? EIO : errno; return false; }
            off += got;
            size_t left = (size_t) got;
            while (n > 0 && left >= v->iov_len) { left -= v->iov_len; ++v; --n; }
            if (n > 0) { v->iov_base = (uint8_t *) v->iov_base + left; v->iov_len -= left; }
        }
        return true;
    }

    // ---- files

    std::string file_name(const char * kind) {
        static std::atomic<int> seq{0};
        return cfg.dir + "/" + kind + "-" + std::to_string((long) getpid()) + "-" + std::to_string(seq++) + ".kv";
    }
    // Leftovers of a crashed run: only names of our own pattern whose process is gone.
    void remove_stale() {
        DIR * d = opendir(cfg.dir.c_str());
        if (!d) return;
        while (dirent * e = readdir(d)) {
            long pid = 0; int n = 0, end = 0;
            if ((sscanf(e->d_name, "live-%ld-%d.kv%n", &pid, &n, &end) == 2 || sscanf(e->d_name, "snap-%ld-%d.kv%n", &pid, &n, &end) == 2) &&
                end > 0 && e->d_name[end] == 0 && pid > 0 && kill((pid_t) pid, 0) != 0 && errno == ESRCH) {
                unlink((cfg.dir + "/" + e->d_name).c_str());
            }
        }
        closedir(d);
    }
    std::shared_ptr<KvFile> adopt(const std::string & path, int flags, bool keep, std::string & err) {
        auto f = std::make_shared<KvFile>();
        f->fd = ::open(path.c_str(), O_RDWR | flags, 0600);
        if (f->fd < 0) { err = "cannot open " + path + ": " + strerror(errno); return nullptr; }
        f->path = path;
        f->keep = keep;
#if defined(__APPLE__)
        fcntl(f->fd, F_NOCACHE, 1); // the pool is the cache; a second copy in the file cache would eat the RAM
#endif
        return f;
    }
    std::shared_ptr<KvFile> create(const std::string & path, std::string & err) {
        return adopt(path, O_CREAT | O_TRUNC, false, err);
    }
    std::shared_ptr<KvFile> clone(const std::string & from, const std::string & to, bool keep, std::string & err) {
        unlink(to.c_str());
#if defined(__APPLE__)
        if (clonefile(from.c_str(), to.c_str(), 0) == 0) return adopt(to, 0, keep, err);
#endif
        // Not APFS: copy the parts that hold data, keep the holes.
        auto f = adopt(to, O_CREAT | O_TRUNC, keep, err);
        if (!f) return nullptr;
        const int in = ::open(from.c_str(), O_RDONLY);
        struct stat sb;
        bool ok = in >= 0 && fstat(in, &sb) == 0 && ftruncate(f->fd, sb.st_size) == 0;
        std::vector<uint8_t> buf(4u << 20);
        for (off_t at = 0; ok && at < sb.st_size;) {
            const off_t data = lseek(in, at, SEEK_DATA);
            if (data < 0) { ok = errno == ENXIO; break; } // only a hole is left
            off_t end = lseek(in, data, SEEK_HOLE);
            if (end < 0) end = sb.st_size;
            for (at = data; ok && at < end;) {
                const ssize_t n = pread(in, buf.data(), (size_t) std::min<off_t>((off_t) buf.size(), end - at), at);
                ok = n > 0 && pwrite(f->fd, buf.data(), (size_t) n, at) == n;
                at += ok ? n : 0;
            }
        }
        if (in >= 0) close(in);
        if (!ok) { err = "copying " + from + " failed: " + strerror(errno); f->keep = false; return nullptr; }
        return f;
    }

    // ---- worker threads: parallel(n, fn) runs fn(0..n-1), the caller helps

    std::vector<std::thread> pool;
    std::mutex pm;
    std::condition_variable pcv, pdone;
    const std::function<void(int)> * job = nullptr;
    int jn = 0, jnext = 0, jleft = 0;
    bool quit = false;

    void run() {
        std::unique_lock<std::mutex> l(pm);
        for (;;) {
            pcv.wait(l, [&] { return quit || (job && jnext < jn); });
            if (quit) return;
            work(l);
        }
    }
    void work(std::unique_lock<std::mutex> & l) {
        while (job && jnext < jn) {
            const int i = jnext++;
            const auto * f = job;
            l.unlock();
            (*f)(i);
            l.lock();
            if (--jleft == 0) pdone.notify_all();
        }
    }
    void parallel(int n, const std::function<void(int)> & fn) {
        if (n <= 0) return;
        if (n == 1) { fn(0); return; }
        std::unique_lock<std::mutex> l(pm);
        job = &fn; jn = jleft = n; jnext = 0;
        pcv.notify_all();
        work(l);
        pdone.wait(l, [&] { return jleft == 0; });
        job = nullptr;
    }
};

} // namespace smol
