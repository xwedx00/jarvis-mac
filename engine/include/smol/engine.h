// smol-metal: Generalized Apple Silicon Metal + NEON + AMX SSD-streaming MoE inference engine.
// Supports Qwen4-35B-A3B (qwen4exp) and Inkling-2-Mini (inkling2_loop) via pluggable ArchBackend.
#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace smol {

struct Options {
    std::string model;               // GGUF path
    std::string shader_dir;          // dir containing ggml_mv.metal, smol_common.metal, qwen4exp.metal, inkling2.metal
    int         n_ctx        = 16384;
    int         ubatch       = 512;  // tokens per batched forward (prefill)
    size_t      cache_mib    = 3584; // RAM budget for SSD-streamed MoE experts
    size_t      cache_now_mib = 0;   // qwen4exp: fill only this much at the start, set_cache_mib() can grow it up to cache_mib; 0: all
    int         io_threads   = 12;   // E-core IOPool threads
    bool        mlock        = true;
    bool        verbose      = false;
    std::string tuning;              // optional kernel tuning file
    std::string kv_dir;              // qwen4exp: keep the K/V cache on disk in this directory ("" = in memory)
    size_t      kv_pool_mib  = 256;  // K/V blocks kept in memory when kv_dir is set
    std::string routing = "auto";    // qwen4exp: exact, balanced, fast or auto, see set_routing()
};

struct RoutingState {
    std::string word = "exact";  // what was asked for
    std::string now  = "exact";  // what the next token gets: exact, balanced or fast
    float       hits = -1;       // share of the routing weight that the experts in memory cover, last 50 tokens; -1: not known yet
};

using DumpFn = std::function<void(const std::string & name, const float * data, size_t n)>;

struct Stats {
    uint64_t tokens = 0, hits = 0, misses = 0, bytes_read = 0;
    double   t_read = 0, t_wait = 0, t_total = 0, t_gpu = 0;
    uint64_t n_cb = 0, n_disp = 0;
    uint64_t pf_issued = 0, pf_inflight = 0, deferred = 0;
    uint64_t guess_reads = 0, guess_used = 0; // experts read before it was known that they are needed (qwen4exp)
    double   covered = 0;                     // sum over n_covered tokens of the share described at RoutingState::hits
    uint64_t n_covered = 0, fast_tokens = 0;  // tokens it was measured for; tokens that got only experts in memory
    double   t_route_wait = 0;                // exact mode: time the engine waited for the graphics chip
    uint64_t ple_reads = 0, ple_bytes = 0; // Engram / PLE SSD lookups (qwen4exp)
    uint64_t kv_picks = 0, kv_hits = 0, kv_read_blocks = 0, kv_write_blocks = 0; // K/V pool (kv_dir), blocks of 4 tokens
    double   t_kv_read = 0, t_kv_write = 0, t_kv_topk = 0;
};

// Opaque, architecture-agnostic transient CPU state snapshot (Q8_0 KV + recurrent/DeltaNet + conv states).
struct StateSnapshot {
    std::string          arch;
    int                  n_past = 0;
    std::vector<uint8_t> payload;
    std::shared_ptr<void> ext; // backend-owned part that is not copied (a clone of the K/V file)
};

class Engine {
public:
    Engine();
    ~Engine();

    bool init(const Options & opt, std::string & err);
    void reset();

    void save_state(StateSnapshot & out) const;
    void restore_state(const StateSnapshot & in);

    // Which experts a token gets (qwen4exp). "exact": all that the model asks for, read when needed. "fast": only those in
    // memory. "balanced": as fast, but a missing one that weighs something is read. "auto": fast while the experts in
    // memory cover 95% of the weight, exact otherwise, at the start of an answer and after a change of the size.
    // Between two tokens, not from another thread.
    bool         set_routing(const std::string & word, std::string & err);
    RoutingState routing() const;

    // Give memory back, or take it again, while the engine runs (qwen4exp). Returns the MiB
    // it takes now. A cache that has grown is filled little by little: by the next steps, and by idle_step().
    size_t set_cache_mib(size_t mib, std::string & err);
    bool   idle_step();               // when nobody asks for anything: about 20 ms of filling. True: there is more to do.
    void   set_quiet(bool on);        // from any thread: reading ahead in the background pauses
    bool   gpu_lost() const;          // macOS refuses this process the graphics chip after errors: start it again
    // Called between two layers of a long prompt, when nothing runs on the graphics chip. set_cache_mib() is allowed there.
    void   set_rest_hook(std::function<void()> fn);

    // Conversations on disk (qwen4exp with Options::kv_dir): BASE.kv and BASE.state.
    bool save_session(const std::string & base, std::string & err);
    bool load_session(const std::string & base, std::string & err);
    const std::vector<int32_t> & history() const; // the tokens the engine holds now

    // Evaluate n tokens from current position; returns last token logits [n_vocab_pad] when want_logits is true.
    // When the SSD or the graphics chip failed, pos() does not reach the end and every later call returns null too, until
    // reset(), restore_state() or load_session().
    const float * eval(const int32_t * tokens, int n, bool want_logits);
    const float * step(int32_t token, bool want_logits) { return eval(&token, 1, want_logits); }

    // Batched speculative verification (T <= 8) + exact state rollback.
    const float * eval_verify(const int32_t * tokens, int T);
    void rollback(int n_keep);

    // Optional native draft model (e.g., DFlash2 block-8 parallel drafter)
    bool init_draft(const std::string & path, std::string & err);
    bool has_draft() const;
    std::vector<int32_t> draft_tokens(int32_t anchor_tok, int max_draft, float p_min = 0.0f);

    std::string arch_name() const;
    int         n_vocab() const;
    int         n_vocab_pad() const;
    int         pos() const;
    void        set_dump(DumpFn fn);
    const Stats & stats() const;

private:
    struct Impl;
    std::unique_ptr<Impl> p;
};

} // namespace smol
