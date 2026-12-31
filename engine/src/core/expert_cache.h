// The expert cache in Metal buffers. What is in it and how it is read stands in expert_store.h.
#pragma once

#include "core/expert_store.h"
#include "core/metal_runtime.h"

#include <list>
#include <memory>
#include <unordered_map>
#include <vector>

namespace smol {

struct ExpertLayerDesc {
    int       group = 0;
    uint64_t  gu_off = 0, dn_off = 0; // or gate_off/up_off if split
    uint64_t  up_off = 0;             // non-zero if ffn_gate_exps & ffn_up_exps are separate tensors
    size_t    gu_bytes = 0, up_bytes = 0, dn_bytes = 0;
    ggml_type gu_type = GGML_TYPE_Q4_K;
    ggml_type up_type = GGML_TYPE_Q4_K;
    ggml_type dn_type = GGML_TYPE_Q4_K;
};

struct ExpertGroup {
    ggml_type gu_type = GGML_TYPE_Q4_K;
    ggml_type up_type = GGML_TYPE_Q4_K;
    ggml_type dn_type = GGML_TYPE_Q4_K;
    bool      split_gu = false;       // true when gate & up are separate tensors
    size_t    gu_bytes = 0, up_bytes = 0, dn_bytes = 0, stride = 0;
    int       n_slots = 0;
    int       max_slots = 0;          // the size at the start; resize() never goes above it
    void *    gu_base = nullptr, * up_base = nullptr, * dn_base = nullptr;

    id<MTLBuffer> gu_bank = nil;      // [n_slots * gu_bytes]
    id<MTLBuffer> up_bank = nil;      // [n_slots * up_bytes] if split_gu
    id<MTLBuffer> dn_bank = nil;      // [n_slots * dn_bytes]

    std::unordered_map<int64_t, int> slot_of; // key = layer * n_experts + ex -> slot
    std::vector<int64_t>             key_of;
    std::list<int>                   lru;     // free slots, then the ones that were not used for the longest time
    std::vector<std::list<int>::iterator> pos;
    std::vector<float>               lfu_score;
    std::unique_ptr<SlotState[]>     state;
    std::vector<uint32_t>            pin;     // == pin_now: the graphics chip may be reading it
    uint32_t                         pin_now = 1;
    std::vector<char>                guessed;
};

class ExpertCache : public ExpertStore<ExpertGroup, ExpertLayerDesc> {
public:
    id<MTLBuffer> slot_map = nil; // [n_layers * n_experts] int32_t (>=0 slot, -1 SSD)

    int32_t * slot_map_ptr() const { return map; }

    bool init(MetalRuntime & rt, IOPool & pool, int fd, int n_l, int n_e, const std::vector<ExpertLayerDesc> & descs,
              size_t cache_mib, bool verbose, std::string & err) {
        io = &pool; gguf_fd = fd;
        n_layers = n_l;
        n_experts = n_e;
        layers = descs;
        slot_map = rt.buf((size_t) n_layers * (size_t) n_experts * sizeof(int32_t));
        if (!slot_map) { err = "failed to allocate GPU slot_map"; return false; }
        map = (int32_t *) slot_map.contents;
        for (int i = 0; i < n_layers * n_experts; ++i) map[i] = -1;

        // Group layers with identical (gu_type, dn_type, gu_bytes, up_bytes, dn_bytes)
        std::vector<int> layer_counts;
        for (int il = 0; il < n_layers; ++il) {
            auto & d = layers[il];
            if (d.gu_bytes == 0 || d.dn_bytes == 0) { err = "layer " + std::to_string(il) + " has no experts in this file"; return false; }
            int found = -1;
            for (size_t g = 0; g < groups.size(); ++g) {
                if (groups[g].gu_type == d.gu_type && groups[g].up_type == d.up_type && groups[g].dn_type == d.dn_type &&
                    groups[g].gu_bytes == d.gu_bytes && groups[g].up_bytes == d.up_bytes &&
                    groups[g].dn_bytes == d.dn_bytes) {
                    found = (int) g;
                    break;
                }
            }
            if (found < 0) {
                ExpertGroup gr;
                gr.gu_type  = d.gu_type;
                gr.up_type  = d.up_type;
                gr.dn_type  = d.dn_type;
                gr.split_gu = (d.up_bytes > 0);
                gr.gu_bytes = d.gu_bytes;
                gr.up_bytes = d.up_bytes;
                gr.dn_bytes = d.dn_bytes;
                gr.stride   = d.gu_bytes + d.up_bytes + d.dn_bytes;
                found = (int) groups.size();
                groups.push_back(std::move(gr));
                layer_counts.push_back(0);
            }
            d.group = found;
            layer_counts[found]++;
        }

        const size_t budget = cache_mib << 20;
        size_t total_model_exp = 0;
        for (size_t g = 0; g < groups.size(); ++g) {
            total_model_exp += (size_t) layer_counts[g] * (size_t) n_experts * groups[g].stride;
        }

        for (size_t g = 0; g < groups.size(); ++g) {
            auto & gr = groups[g];
            const size_t full_bytes = (size_t) layer_counts[g] * (size_t) n_experts * gr.stride;
            const double share = total_model_exp > 0 ? (double) full_bytes / (double) total_model_exp : 1.0;
            const size_t g_budget = std::min(full_bytes, (size_t) ((double) budget * share));
            gr.n_slots = std::max(LEAST_SLOTS, (int) (g_budget / std::max<size_t>(1, gr.stride)));
            gr.n_slots = std::min(gr.n_slots, layer_counts[g] * n_experts);

            // Not locked in memory: resize() gives pages back while the engine runs.
            gr.max_slots = gr.n_slots;
            gr.gu_base = rt.reserve((size_t) gr.n_slots * gr.gu_bytes);
            if (gr.split_gu) gr.up_base = rt.reserve((size_t) gr.n_slots * gr.up_bytes);
            gr.dn_base = rt.reserve((size_t) gr.n_slots * gr.dn_bytes);
            if (!gr.gu_base || !gr.dn_base || (gr.split_gu && !gr.up_base)) { err = "failed to reserve the expert cache"; return false; }
            if (!bind_banks(rt, gr)) { err = "failed to allocate Metal expert cache banks"; return false; }
            set_slots(gr, gr.n_slots);

            if (verbose) {
                fprintf(stderr, "smol: expert group %zu (%s+%s, %d layers): %d/%d slots (%.1f MiB)\n",
                        g, ggml_type_name(gr.gu_type), ggml_type_name(gr.dn_type),
                        layer_counts[g], gr.n_slots, layer_counts[g] * n_experts,
                        (double) gr.n_slots * gr.stride / 1048576.0);
            }
        }
        if (verbose) {
            fprintf(stderr, "smol: total expert cache %.1f MiB / %.1f MiB on disk\n",
                    bytes() / 1048576.0, total_model_exp / 1048576.0);
        }
        return true;
    }

    // Change the size while the engine lives. Shrinking keeps the most used experts, moves them together and gives
    // the rest of the memory back at once; nothing is written, everything is on the SSD already. Growing only makes
    // room; plan_fill() and fill() use it. No command buffer may be running.
    bool resize(MetalRuntime & rt, size_t want_bytes, std::string & err) {
        settle();
        const double share = std::min(1.0, (double) want_bytes / (double) std::max<size_t>(1, max_bytes()));
        for (auto & gr : groups) {
            const int least = std::min(gr.max_slots, LEAST_SLOTS);
            const int next = std::clamp((int) (share * gr.max_slots), least, gr.max_slots);
            const int old = gr.n_slots;
            if (next == old) continue;
            gr.gu_bank = nil; gr.up_bank = nil; gr.dn_bank = nil;
            // The pages belong to the old buffers until Metal lets go of them. Taking them away earlier is not allowed,
            // and it would not give any memory back.
            if (!rt.wait_fronts(banks(), 2.0)) {
                if (!bind_banks(rt, gr)) { err = "failed to bind the expert cache again"; return false; }
                err = "the graphics chip still holds the expert cache, try again";
                return false;
            }
            if (next < old) {
                remember(gr, next);
                shrink_group(gr, next, map);
                bool ok = MetalRuntime::drop_tail(gr.gu_base, (size_t) next * gr.gu_bytes, (size_t) gr.max_slots * gr.gu_bytes) &&
                          MetalRuntime::drop_tail(gr.dn_base, (size_t) next * gr.dn_bytes, (size_t) gr.max_slots * gr.dn_bytes);
                if (gr.split_gu) ok = MetalRuntime::drop_tail(gr.up_base, (size_t) next * gr.up_bytes, (size_t) gr.max_slots * gr.up_bytes) && ok;
                if (!ok) err = "the system did not take the memory back";
            }
            set_slots(gr, next);
            if (!bind_banks(rt, gr)) { err = "failed to bind the expert cache after resizing"; return false; }
        }
        return err.empty();
    }

    bool usable() const {
        for (const auto & gr : groups) if (!gr.gu_bank || !gr.dn_bank || (gr.split_gu && !gr.up_bank)) return false;
        return true;
    }

private:
    int banks() const { int n = 0; for (const auto & g : groups) n += (g.gu_bank != nil) + (g.up_bank != nil) + (g.dn_bank != nil); return n; }
    static bool bind_banks(MetalRuntime & rt, ExpertGroup & gr) {
        @autoreleasepool { // or a later resize would wait for a reference that hangs in an outer pool
        gr.gu_bank = rt.front(gr.gu_base, (size_t) gr.n_slots * gr.gu_bytes);
        if (gr.split_gu) gr.up_bank = rt.front(gr.up_base, (size_t) gr.n_slots * gr.up_bytes);
        gr.dn_bank = rt.front(gr.dn_base, (size_t) gr.n_slots * gr.dn_bytes);
        }
        return gr.gu_bank && gr.dn_bank && (!gr.split_gu || gr.up_bank);
    }
};

} // namespace smol
