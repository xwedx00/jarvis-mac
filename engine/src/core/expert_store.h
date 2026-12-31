// Which experts are in memory, and how the others get there. Everything about the expert cache that does not need
// Metal, so that it can be tested on Linux (tests/test_expert_store.cpp). expert_cache.h adds the Metal buffers.
//
// Rules:
//   - The bytes in a slot always belong to the expert the slot is named after, or the slot is `pending`.
//     A read that fails empties its slot and the caller hears about it. Nothing is computed with old bytes.
//   - A slot that the graphics chip may be reading is pinned, a slot that is being filled is pending. Neither is replaced.
//   - Reads go straight into the slot. An expert in the .q4pack is one read, one in the GGUF is three.
// One thread uses this class. Only the reads themselves run elsewhere (IOPool).
#pragma once

#include "core/expert_resize.h"
#include "core/io_pool.h"
#include "smol/engine.h"
#include "smol/q4pack.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <list>
#include <memory>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

namespace smol {

// How many experts of the next layer to read before it is known which ones it needs. A read that fits into the time
// the graphics chip needs for the present layer costs nothing, also when the guess was wrong. So: as many as fit.
struct ReadAhead {
    double gpu_s = 0, read_s = 0; // one layer on the graphics chip; one expert from the SSD (several at a time)
    double right = 0.6;           // share of guesses that were used
    int    asked = 0, most = 4;

    static void blend(double & a, double x) { a = a == 0 ? x : a * 0.95 + x * 0.05; }
    void learn_gpu(double s) { if (s > 0 && s < 1) blend(gpu_s, s); }
    void learn_read(double s, int experts) { if (experts > 0 && s > 0) blend(read_s, s / experts); }
    void learn_guess(int made, int used) { if (made > 0) right = right * 0.98 + 0.02 * ((double) used / made); }
    int depth() {
        if (most <= 0) return 0;
        ++asked;
        if (right < 0.25) return asked % 64 == 0 ? 1 : 0; // look now and then whether it got better
        if (gpu_s == 0 || read_s == 0) return std::min(2, most);
        return std::clamp((int) (gpu_s / read_s + 0.5), 1, most);
    }
};

struct SlotState { // one per slot, not movable
    std::atomic<int> pending{0}, bad{0};
};

template <class Group, class Layer>
class ExpertStore {
public:
    int n_layers = 0, n_experts = 0;
    std::vector<Layer> layers;
    std::vector<Group> groups;
    IOPool *  io = nullptr;
    int       gguf_fd = -1;
    int32_t * map = nullptr; // [n_layers * n_experts] slot or -1; the table the graphics chip reads
    ReadAhead ahead;
    // Which expert has to go. 0: the least used of the 32 oldest, where a use never fades. N: the least used of all, where
    // a use counts half after N tokens. On invented traces 16 was better at 1 GB and worse at 260 MB, so it has to be
    // measured with the model (smol-bench --mode sizes) before it becomes the rule.
    double half_life = 0;
    std::string error;       // why the last need() failed
    double    patience = 0;  // seconds need() may take, 0: as long as it takes
    bool      slow = false;  // the last need() gave up because of that. The reads go on; settle() waits for them.

    // Optional .q4pack beside the model: the most used experts of each layer, each in one piece.
    int                          pack_fd = -1;
    Q4PackHeader                 pack_hdr{};
    std::vector<Q4PackLayerMeta> pack_meta;
    std::vector<int32_t>         pack_rank, pack_r2e; // [n_layers * n_experts]
    std::vector<float>           pack_mass;           // [n_layers * n_experts] how often it was used in the calibration

    static constexpr int LEAST_SLOTS = 64; // per group: one token uses 8, and 4 more may be on their way

    ~ExpertStore() { if (pack_fd >= 0) { FileWatch::get().drop(pack_fd); close(pack_fd); } }

    static double now() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
    int64_t key(int il, int ex) const { return (int64_t) il * n_experts + ex; }
    Group & group_of(int il) { return groups[(size_t) layers[(size_t) il].group]; }

    size_t bytes() const     { size_t b = 0; for (const auto & g : groups) b += (size_t) g.n_slots * g.stride; return b; }
    size_t max_bytes() const { size_t b = 0; for (const auto & g : groups) b += (size_t) g.max_slots * g.stride; return b; }
    size_t filled_bytes() const { size_t b = 0; for (const auto & g : groups) b += g.slot_of.size() * g.stride; return b; }

    // The lists of a group for `next` slots. Nothing may be pending.
    void set_slots(Group & gr, int next) {
        relist_group(gr, next);
        gr.state.reset(new SlotState[(size_t) next]);
        gr.pin.assign((size_t) next, 0);
        gr.pin_now = 1;
        gr.guessed.assign((size_t) next, 0);
    }

    void begin_token() {
        if (half_life <= 0) return;
        weight *= (float) std::exp2(1.0 / half_life); // instead of fading all the others
        if (weight < 1e12f) return;
        for (auto & g : groups) for (float & s : g.lfu_score) s /= weight;
        for (auto & r : remembered) r.second /= weight;
        weight = 1;
    }

    // ---- one layer after the other

    // The graphics chip is done with every slot that was handed out before.
    void begin_layer() { for (auto & g : groups) ++g.pin_now; }

    // The experts ex[0..n) of a layer, read now if they are not here. They stay until begin_layer().
    // False: one of them could not be read, or there are more than fit. Its slot number is -1 then.
    bool need(int il, const int * ex, int n, int32_t * slots, Stats & st) {
        pairs.clear();
        for (int i = 0; i < n; ++i) pairs.push_back({il, ex[i]});
        return need(pairs, slots, st);
    }
    bool need(const std::vector<std::pair<int, int>> & want, int32_t * slots, Stats & st) {
        jobs.clear(); miss.clear();
        slow = false;
        for (size_t i = 0; i < want.size(); ++i) {
            auto & gr = group_of(want[i].first);
            const auto it = gr.slot_of.find(key(want[i].first, want[i].second));
            if (it == gr.slot_of.end()) { slots[i] = -1; miss.push_back(i); continue; }
            const int s = slots[i] = it->second;
            gr.pin[(size_t) s] = gr.pin_now;
            touch(gr, s);
            if (gr.guessed[(size_t) s]) { gr.guessed[(size_t) s] = 0; ++guess_used; st.guess_used++; }
            st.hits++;
        }
        bool ok = true;
        for (const size_t i : miss) {
            auto & gr = group_of(want[i].first);
            const int64_t k = key(want[i].first, want[i].second);
            if (const auto it = gr.slot_of.find(k); it != gr.slot_of.end()) { slots[i] = it->second; continue; } // named twice
            const int s = claim(gr, k, 1.0f);
            if (s < 0) { ok = false; error = "the expert cache is too small for this step"; continue; }
            slots[i] = s;
            gr.pin[(size_t) s] = gr.pin_now;
            jobs_for(want[i].first, want[i].second, gr, s, jobs);
            st.misses++;
            st.bytes_read += gr.stride;
        }
        const double t0 = now();
        if (!jobs.empty()) {
            std::sort(jobs.begin(), jobs.end(), [](const IOPool::Job & a, const IOPool::Job & b) { return a.fd != b.fd ? a.fd < b.fd : a.off < b.off; });
            io->submit_batch(jobs, true);
        }
        for (size_t i = 0; i < want.size(); ++i) {
            if (slots[i] < 0) continue;
            auto & gr = group_of(want[i].first);
            auto & s = gr.state[(size_t) slots[i]];
            if (patience > 0 ? !io->wait_for(&s.pending, slow ? 0 : t0 + patience - now()) : (io->wait(&s.pending), false)) {
                flying.push_back({(int) (&gr - groups.data()), slots[i]});
                slots[i] = -1;
                ok = false; slow = true;
                error = "the SSD is too slow";
                continue;
            }
            if (s.bad.load() == 0) continue;
            // The pack may be damaged while the model file is not.
            if (read_gguf(want[i].first, want[i].second, gr, slots[i])) { s.bad = 0; continue; }
            empty(gr, slots[i]);
            slots[i] = -1;
            ok = false;
            error = "reading an expert from the SSD failed";
        }
        const double dt = now() - t0;
        st.t_read += dt;
        if (miss.size() >= 4) ahead.learn_read(dt, (int) miss.size());
        return ok;
    }

    // These will probably be needed next, the likeliest first. At most `reads` that are not here are started now, and
    // nobody waits for them.
    void guess(int il, const int * ex, int n, int reads, Stats & st) {
        auto & gr = group_of(il);
        jobs.clear();
        for (int i = 0; i < n && reads > 0; ++i) {
            const int64_t k = key(il, ex[i]);
            if (gr.slot_of.count(k)) continue;
            const int s = claim(gr, k, 0.5f);
            if (s < 0) break;
            --reads;
            gr.pin[(size_t) s] = gr.pin_now;
            gr.guessed[(size_t) s] = 1;
            jobs_for(il, ex[i], gr, s, jobs);
            flying.push_back({(int) (&gr - groups.data()), s});
            ++guess_made; st.guess_reads++;
            st.bytes_read += gr.stride;
        }
        io->submit_batch(jobs, true);
    }

    // Wait for everything that is on its way. After this no slot is pending and every name in `map` is true.
    void settle() {
        for (const auto & [g, s] : flying) {
            auto & gr = groups[(size_t) g];
            io->wait(&gr.state[(size_t) s].pending);
            if (gr.state[(size_t) s].bad.load()) empty(gr, s);
        }
        flying.clear();
        ahead.learn_guess(guess_made, guess_used);
        guess_made = guess_used = 0;
    }

    // ---- filling a cache that has just become larger, a few experts at a time

    // What was in memory before the last shrinking comes first, then the most used ones of the pack.
    // `mass` replaces the numbers of the pack (a calibration file).
    void plan_fill(int percent, const std::vector<float> * mass = nullptr) {
        plan.clear();
        fill_percent = std::clamp(percent, 10, 98);
        std::vector<std::pair<float, int64_t>> c;
        for (const auto & [k, score] : remembered) c.push_back({2.0f + score / weight, k}); // the numbers of the pack are below 1
        const auto & use = mass ? *mass : pack_mass;
        for (int il = 0; il < n_layers && !use.empty(); ++il) {
            float sum = 0; // each layer counts the same
            for (int e = 0; e < n_experts; ++e) sum += use[(size_t) key(il, e)];
            for (int e = 0; e < n_experts; ++e) {
                const int64_t k = key(il, e);
                if ((mass || pack_rank[(size_t) k] >= 0) && !remembered.count(k)) c.push_back({sum > 0 ? use[(size_t) k] / sum : 0.0f, k});
            }
        }
        std::stable_sort(c.begin(), c.end(), [](const auto & a, const auto & b) { return a.first > b.first; });
        std::vector<int> room;
        for (const auto & g : groups) room.push_back((int) ((int64_t) g.n_slots * fill_percent / 100) - (int) g.slot_of.size());
        for (const auto & [score, k] : c) {
            const int g = layers[(size_t) (k / n_experts)].group;
            if (room[(size_t) g] <= 0 || groups[(size_t) g].slot_of.count(k)) continue;
            --room[(size_t) g];
            plan.push_back(k);
        }
        std::reverse(plan.begin(), plan.end()); // the best is taken from the back
    }
    bool filling() const { return !plan.empty(); }

    // Start reading the next n experts of the plan into free slots. Returns how many.
    int fill(int n, Stats & st) {
        jobs.clear();
        int started = 0;
        while (started < n && !plan.empty()) {
            const int64_t k = plan.back();
            plan.pop_back();
            const int il = (int) (k / n_experts), ex = (int) (k % n_experts);
            auto & gr = group_of(il);
            remembered.erase(k); // not earlier: a cache may grow in several steps
            if (gr.slot_of.count(k)) continue;
            const int s = gr.lru.front();
            if (gr.key_of[(size_t) s] >= 0 || gr.state[(size_t) s].pending.load() > 0) continue; // no free slot left in this group
            claim_slot(gr, s, k, 0.25f);
            jobs_for(il, ex, gr, s, jobs);
            flying.push_back({layers[(size_t) il].group, s});
            st.bytes_read += gr.stride;
            ++started;
        }
        std::sort(jobs.begin(), jobs.end(), [](const IOPool::Job & a, const IOPool::Job & b) { return a.fd != b.fd ? a.fd < b.fd : a.off < b.off; });
        io->submit_batch(jobs, false);
        return started;
    }

    // Before a group shrinks to `next` slots: note what it is going to lose.
    void remember(const Group & gr, int next) {
        std::vector<std::pair<float, int64_t>> all; // in the order of plan_shrink(), so that ties fall the same way
        for (int s = 0; s < gr.n_slots; ++s) if (gr.key_of[(size_t) s] >= 0) all.push_back({gr.lfu_score[(size_t) s], gr.key_of[(size_t) s]});
        std::stable_sort(all.begin(), all.end(), [](const auto & a, const auto & b) { return a.first > b.first; });
        for (size_t i = (size_t) std::max(0, next); i < all.size(); ++i) remembered[all[i].second] = all[i].first;
    }

    // ---- used by the fast mode

    void touch_hit(int il, int ex) {
        auto & gr = group_of(il);
        const auto it = gr.slot_of.find(key(il, ex));
        if (it != gr.slot_of.end()) touch(gr, it->second);
    }

    // In memory, and not only because it was guessed for this token: the fast mode would find it too.
    bool has(int il, int ex) {
        const int s = map ? map[key(il, ex)] : -1;
        return s >= 0 && !group_of(il).guessed[(size_t) s];
    }

    // The same, and nobody may replace it until begin_layer().
    void hold(int il, int ex) {
        auto & gr = group_of(il);
        const auto it = gr.slot_of.find(key(il, ex));
        if (it == gr.slot_of.end()) return;
        touch(gr, it->second);
        gr.pin[(size_t) it->second] = gr.pin_now;
    }

    // An expert that was read elsewhere. The graphics chip must be idle.
    void install_staged(int il, int ex, const uint8_t * gu, const uint8_t * up, const uint8_t * dn) {
        auto & gr = group_of(il);
        const int64_t k = key(il, ex);
        if (gr.slot_of.count(k)) return;
        const int s = claim(gr, k, 1.0f);
        if (s < 0) return;
        memcpy(place(gr.gu_base, gr.gu_bytes, s), gu, gr.gu_bytes);
        if (gr.split_gu && up) memcpy(place(gr.up_base, gr.up_bytes, s), up, gr.up_bytes);
        memcpy(place(gr.dn_base, gr.dn_bytes, s), dn, gr.dn_bytes);
    }

    // Read one expert to any three places, from any thread.
    bool read_to(int il, int ex, uint8_t * gu, uint8_t * up, uint8_t * dn) const {
        const auto & d = layers[(size_t) il];
        if (pack_fd >= 0 && pack_rank[(size_t) key(il, ex)] >= 0) {
            const auto & m = pack_meta[(size_t) il];
            ReadParts p;
            p.dst[0] = gu; p.len[0] = d.gu_bytes; p.dst[1] = up; p.len[1] = d.up_bytes; p.dst[2] = dn; p.len[2] = d.dn_bytes;
            if (read_exact(pack_fd, pack_at(m, il, ex), p)) return true;
        }
        return read_exact(gguf_fd, d.gu_off + (uint64_t) ex * d.gu_bytes, gu, d.gu_bytes) &&
               (d.up_bytes == 0 || read_exact(gguf_fd, d.up_off + (uint64_t) ex * d.up_bytes, up, d.up_bytes)) &&
               read_exact(gguf_fd, d.dn_off + (uint64_t) ex * d.dn_bytes, dn, d.dn_bytes);
    }

    // ---- the pack

    bool attach_pack(const std::string & path, bool verbose) {
        const int fd = open(path.c_str(), O_RDONLY | O_CLOEXEC);
        if (fd < 0) return false;
#if defined(F_NOCACHE)
        fcntl(fd, F_NOCACHE, 1);
#endif
        Q4PackHeader hdr{};
        std::vector<Q4PackLayerMeta> meta((size_t) n_layers);
        std::vector<int32_t> rank((size_t) n_layers * n_experts), r2e(rank.size());
        std::vector<float> mass(rank.size());
        uint64_t at = 0;
        auto rd = [&](void * dst, size_t n) { const bool ok = read_exact(fd, at, dst, n); at += n; return ok; };
        struct stat sb;
        const char * why = nullptr;
        if (fstat(fd, &sb) != 0 || !rd(&hdr, sizeof(hdr)) || memcmp(hdr.magic, Q4PACK_MAGIC, 4) != 0 || hdr.version != Q4PACK_VERSION) why = "not a pack of this version";
        else if ((int) hdr.n_layers != n_layers || (int) hdr.n_experts != n_experts) why = "made for another model";
        else if (!rd(meta.data(), meta.size() * sizeof(meta[0])) || !rd(rank.data(), rank.size() * 4) || !rd(r2e.data(), r2e.size() * 4) || !rd(mass.data(), mass.size() * 4)) why = "damaged";
        for (int il = 0; il < n_layers && !why; ++il) {
            const auto & m = meta[(size_t) il];
            const auto & d = layers[(size_t) il];
            for (int e = 0; e < n_experts; ++e) if (rank[(size_t) key(il, e)] >= (int32_t) m.count) why = "damaged";
            if (m.count == 0) continue;
            if (m.gu_bytes != d.gu_bytes || m.up_bytes != d.up_bytes || m.dn_bytes != d.dn_bytes || (int) m.gu_type != (int) d.gu_type || (int) m.dn_type != (int) d.dn_type) why = "made for another model";
            else if (m.data_off + (uint64_t) m.count * (m.gu_bytes + m.up_bytes + m.dn_bytes) > (uint64_t) sb.st_size) why = "cut off";
            else if (!pack_matches(fd, m, il, r2e[(size_t) key(il, 0)])) why = "made from another model file";
        }
        if (why) { fprintf(stderr, "smol: %s is not used: %s\n", path.c_str(), why); close(fd); return false; }
        if (pack_fd >= 0) { FileWatch::get().drop(pack_fd); close(pack_fd); }
        FileWatch::get().add(fd, path, true);
        pack_fd = fd; pack_hdr = hdr;
        pack_meta = std::move(meta); pack_rank = std::move(rank); pack_r2e = std::move(r2e); pack_mass = std::move(mass);
        if (verbose) fprintf(stderr, "smol: attached %s (the %u most used of %d experts a layer)\n", path.c_str(), pack_hdr.n_packed_max, n_experts);
        return true;
    }

    // Throw away what a slot holds.
    void empty(Group & gr, int s) {
        const int64_t k = gr.key_of[(size_t) s];
        if (k >= 0) { gr.slot_of.erase(k); if (map) map[k] = -1; }
        gr.key_of[(size_t) s] = -1;
        gr.lfu_score[(size_t) s] = 0;
        gr.guessed[(size_t) s] = 0;
        gr.state[(size_t) s].bad = 0;
        gr.lru.splice(gr.lru.begin(), gr.lru, gr.pos[(size_t) s]);
    }

private:
    std::vector<std::pair<int, int>> pairs, flying; // flying: (group, slot) that nobody has waited for yet
    std::vector<size_t> miss;
    std::vector<IOPool::Job> jobs;
    std::vector<int64_t> plan;
    std::unordered_map<int64_t, float> remembered;
    int fill_percent = 82, guess_made = 0, guess_used = 0;

    static uint8_t * place(void * base, size_t bytes, int s) { return (uint8_t *) base + (size_t) s * bytes; }
    float weight = 1; // of one use now
    void touch(Group & gr, int s) {
        float & u = gr.lfu_score[(size_t) s];
        u = half_life > 0 ? u + weight : u * 0.995f + 1.0f;
        gr.lru.splice(gr.lru.end(), gr.lru, gr.pos[(size_t) s]);
    }
    void claim_slot(Group & gr, int s, int64_t k, float score) {
        if (gr.key_of[(size_t) s] >= 0) empty(gr, s);
        gr.key_of[(size_t) s] = k;
        gr.slot_of[k] = s;
        if (map) map[k] = s;
        gr.lfu_score[(size_t) s] = score * weight;
        gr.guessed[(size_t) s] = 0;
        gr.lru.splice(gr.lru.end(), gr.lru, gr.pos[(size_t) s]);
    }
    // See half_life. -1: all are pinned.
    int claim(Group & gr, int64_t k, float score) {
        int best = -1, seen = 0;
        for (const int s : gr.lru) {
            if (gr.pin[(size_t) s] == gr.pin_now || gr.state[(size_t) s].pending.load(std::memory_order_acquire) > 0) continue;
            if (best < 0 || gr.lfu_score[(size_t) s] < gr.lfu_score[(size_t) best]) best = s;
            if (++seen >= 32 && half_life <= 0) break;
        }
        if (best < 0) for (const int s : gr.lru) { // only unfinished reads are left: guesses or filling, less urgent than this
            if (gr.pin[(size_t) s] == gr.pin_now) continue;
            io->wait(&gr.state[(size_t) s].pending);
            best = s;
            break;
        }
        if (best >= 0) claim_slot(gr, best, k, score);
        return best;
    }
    uint64_t pack_at(const Q4PackLayerMeta & m, int il, int ex) const {
        return m.data_off + (uint64_t) pack_rank[(size_t) key(il, ex)] * (m.gu_bytes + m.up_bytes + m.dn_bytes);
    }
    void jobs_for(int il, int ex, Group & gr, int s, std::vector<IOPool::Job> & out) {
        const auto & d = layers[(size_t) il];
        auto & st = gr.state[(size_t) s];
        uint8_t * gu = place(gr.gu_base, gr.gu_bytes, s), * dn = place(gr.dn_base, gr.dn_bytes, s);
        uint8_t * up = gr.split_gu ? place(gr.up_base, gr.up_bytes, s) : nullptr;
        st.bad = 0;
        if (pack_fd >= 0 && pack_rank[(size_t) key(il, ex)] >= 0) {
            st.pending = 1;
            IOPool::Job j{pack_fd, pack_at(pack_meta[(size_t) il], il, ex), gr.gu_bytes, gu, &st.pending, &st.bad};
            j.dst2 = up; j.len2 = up ? gr.up_bytes : 0; j.dst3 = dn; j.len3 = gr.dn_bytes;
            out.push_back(j);
            return;
        }
        st.pending = up ? 3 : 2;
        out.push_back({gguf_fd, d.gu_off + (uint64_t) ex * d.gu_bytes, gr.gu_bytes, gu, &st.pending, &st.bad});
        if (up) out.push_back({gguf_fd, d.up_off + (uint64_t) ex * d.up_bytes, gr.up_bytes, up, &st.pending, &st.bad});
        out.push_back({gguf_fd, d.dn_off + (uint64_t) ex * d.dn_bytes, gr.dn_bytes, dn, &st.pending, &st.bad});
    }
    bool read_gguf(int il, int ex, Group & gr, int s) const {
        if (pack_fd < 0 || pack_rank[(size_t) key(il, ex)] < 0) return false; // that is where it came from
        const auto & d = layers[(size_t) il];
        return read_exact(gguf_fd, d.gu_off + (uint64_t) ex * d.gu_bytes, place(gr.gu_base, gr.gu_bytes, s), gr.gu_bytes) &&
               (!gr.split_gu || read_exact(gguf_fd, d.up_off + (uint64_t) ex * d.up_bytes, place(gr.up_base, gr.up_bytes, s), gr.up_bytes)) &&
               read_exact(gguf_fd, d.dn_off + (uint64_t) ex * d.dn_bytes, place(gr.dn_base, gr.dn_bytes, s), gr.dn_bytes);
    }
    // The first expert of each layer must hold the same bytes in the pack and in the model.
    bool pack_matches(int fd, const Q4PackLayerMeta & m, int il, int ex) const {
        if (ex < 0 || ex >= n_experts || gguf_fd < 0) return false;
        const size_t n = std::min<size_t>(4096, (size_t) m.gu_bytes);
        std::vector<uint8_t> a(n), b(n);
        return read_exact(fd, m.data_off, a.data(), n) && read_exact(gguf_fd, layers[(size_t) il].gu_off + (uint64_t) ex * m.gu_bytes, b.data(), n) && a == b;
    }
};

} // namespace smol
