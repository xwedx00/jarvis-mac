    // ---- Qwen Sparse Attention over the disk-backed K/V pool (core/kv_pager.h, kernels/qsa_paged.metal).
    // This file is part of class Qwen4ExpBackend (included by qwen4exp_backend.mm).
    //
    // One layer, inside the running command buffer:
    //   GPU  new keys and values into the pool, new index keys, a score for every block
    //   CPU  the service thread wakes up on ev_qsa_go, takes the best 512 blocks of each query, reads the
    //        missing ones from the file and signals ev_qsa_done
    //   GPU  attention over the listed blocks
    // Up to 2,048 tokens every block is read, the lists are known in advance and the CPU step is left out.

    std::unique_ptr<KvPager> kvp; // null: the K/V cache stays in memory, as before
    int qsa_heads = 0, qsa_dim = 0, qsa_topk = 0, qsa_ratio = 0;
    int qsa_n = 0, qsa_ring = 0, qsa_cap = 0, qsa_qmax = 128, qsa_list_cap = 0;
    std::vector<int> qsa_of; // layer -> 0..qsa_n-1
    std::vector<id<MTLBuffer>> b_idx_codes, b_idx_scale, b_idx_ring;
    id<MTLBuffer> b_idx_kraw = nil, b_idx_qraw = nil, b_idx_q = nil, b_qsa_scores = nil;
    id<MTLBuffer> b_qsa_rows = nil, b_qsa_list = nil, b_qsa_meta = nil;

    struct QsaJob { uint64_t seq; int a, pos0, t0, Q, stride; };
    id<MTLSharedEvent>      ev_qsa_go = nil, ev_qsa_done = nil;
    uint64_t                ev_qsa_seq = 0;
    std::thread             qsa_thread;
    std::mutex              qsa_mu;
    std::condition_variable qsa_cv;
    std::deque<QsaJob>      qsa_jobs;
    bool                    qsa_stop = false;
    uint64_t                qsa_cancel = 0; // jobs up to this one belong to a failed command buffer

    int32_t *   qsa_list(int a) { return (int32_t *) b_qsa_list.contents + (size_t) a * qsa_list_cap; }
    KvSelMeta * qsa_meta(int a) { return (KvSelMeta *) b_qsa_meta.contents + (size_t) a * UB; }

    void qsa_read_hparams(const std::function<std::string(const std::string &)> & k) {
        qsa_heads = (int) gguf.get_u32(k("attention.indexer.head_count"), 0);
        qsa_dim   = (int) gguf.get_u32(k("attention.indexer.key_length"), 0);
        const auto ratios = gguf.get_u32_arr(k("attention.compress_ratios"));
        for (uint32_t r : ratios) if (r > 0) qsa_ratio = (int) r;
        if (qsa_ratio > 0) qsa_topk = (int) gguf.get_u32(k("attention.indexer.top_k"), 0) / qsa_ratio;
    }

    bool qsa_init(std::string & err) {
        qsa_of.assign((size_t) hp.n_layer, -1);
        for (int il = 0; il < hp.n_layer; ++il) if (!hp.is_recr[il]) qsa_of[(size_t) il] = qsa_n++;
        // The kernels are written for this shape. Refuse anything else instead of computing nonsense.
        if (qsa_heads != 4 || qsa_dim != 128 || qsa_ratio != 4 || qsa_topk < 1 || hp.head_dim != 256 || hp.n_head != 16 || hp.n_head_kv != 2) {
            err = "--kv-dir needs a Qwen4-35B-A3B file with its indexer weights";
            return false;
        }
        for (int il = 0; il < hp.n_layer; ++il) {
            const auto & l = L[(size_t) il];
            if (!l.is_recr && (!l.idx_k.ok() || !l.idx_q.ok() || !l.idx_kn.ok() || !l.idx_qn.ok())) {
                err = "--kv-dir: the model file has no indexer weights for layer " + std::to_string(il);
                return false;
            }
        }
        const int kvw = hp.n_head_kv * hp.head_dim;
        const size_t rec = (size_t) qsa_ratio * 2 * (size_t) (kvw + kvw / 32 * 2);
        KvPagerConfig c;
        c.n_layers = qsa_n; c.block_tokens = qsa_ratio; c.topk_blocks = qsa_topk;
        c.codes_bytes = kvw; c.scales_bytes = kvw / 32 * 2; c.idx_codes = qsa_dim; c.idx_scales = qsa_dim / 32 * 2;
        c.max_tokens = opt.n_ctx;
        c.dir = opt.kv_dir;
        c.fingerprint = qsa_fingerprint();
        const int all  = KvPager::blocks_for(opt.n_ctx, qsa_ratio);
        const int need = qsa_topk + UB / qsa_ratio + 66;
        const int want = (int) (opt.kv_pool_mib * 1048576 / (rec * (size_t) qsa_n));
        c.slots = std::max(need, std::min(all, want));
        kvp = std::make_unique<KvPager>();
        if (!kvp->open(c, err)) { kvp.reset(); return false; }

        for (int il = 0; il < hp.n_layer; ++il) {
            const int a = qsa_of[(size_t) il];
            if (a < 0) continue;
            const size_t rows = (size_t) c.slots * (size_t) qsa_ratio;
            kc[il] = rt.buf_vm(rows * (size_t) kvw, false);
            vc[il] = rt.buf_vm(rows * (size_t) kvw, false);
            ks[il] = rt.buf_vm(rows * (size_t) (kvw / 32) * 2, false);
            vs[il] = rt.buf_vm(rows * (size_t) (kvw / 32) * 2, false);
            if (!kc[il] || !vc[il] || !ks[il] || !vs[il]) { err = "cannot allocate the K/V pool"; return false; }
            kvp->bind_kv(a, kc[il].contents, vc[il].contents, ks[il].contents, vs[il].contents);
        }
        qsa_ring     = UB + 16;
        qsa_qmax     = std::min(128, UB);
        qsa_list_cap = std::max(qsa_qmax * (qsa_topk + 1), qsa_topk + UB / qsa_ratio + 8);
        b_idx_codes.assign((size_t) qsa_n, nil); b_idx_scale.assign((size_t) qsa_n, nil); b_idx_ring.assign((size_t) qsa_n, nil);
        for (auto & b : b_idx_ring) b = rt.buf((size_t) qsa_ring * qsa_dim * sizeof(float));
        b_idx_kraw = rt.buf((size_t) UB * qsa_dim * sizeof(float));
        b_idx_qraw = rt.buf((size_t) UB * qsa_heads * qsa_dim * sizeof(float));
        b_idx_q    = rt.buf((size_t) UB * qsa_heads * qsa_dim * sizeof(float));
        b_qsa_rows = rt.buf((size_t) qsa_n * UB * sizeof(int32_t));
        b_qsa_list = rt.buf((size_t) qsa_n * qsa_list_cap * sizeof(int32_t));
        b_qsa_meta = rt.buf((size_t) qsa_n * UB * sizeof(KvSelMeta));
        if (!qsa_grow_index(std::min(all, 4096))) { err = "cannot allocate the block index"; return false; }

        ev_qsa_go = [rt.dev newSharedEvent];   ev_qsa_go.signaledValue = 0;
        ev_qsa_done = [rt.dev newSharedEvent]; ev_qsa_done.signaledValue = 0;
        qsa_thread = std::thread([this] { qsa_serve(); });
        if (opt.verbose) {
            fprintf(stderr, "smol: K/V on disk in %s: %d tokens max, %d in memory per layer (%.0f MiB pool), index up to %.0f MiB, file up to %.1f GiB\n",
                    opt.kv_dir.c_str(), opt.n_ctx, c.slots * qsa_ratio, (double) (rec * c.slots * qsa_n) / 1048576.0,
                    (double) all * qsa_n * (c.idx_codes + c.idx_scales) / 1048576.0, (double) all * qsa_n * rec / 1073741824.0);
        }
        return true;
    }

    // The same model file with the same context size: anything else may not open a stored conversation.
    uint64_t qsa_fingerprint() const {
        uint64_t h = 1469598103934665603ull;
        auto add = [&](const void * p, size_t n) { for (size_t i = 0; i < n; ++i) { h ^= ((const uint8_t *) p)[i]; h *= 1099511628211ull; } };
        const off_t size = lseek(gguf.fd_cached, 0, SEEK_END);
        add(&size, sizeof(size));
        std::vector<uint8_t> head(1 << 16);
        const ssize_t n = pread(gguf.fd_cached, head.data(), head.size(), 0);
        if (n > 0) add(head.data(), (size_t) n);
        for (int il = 0; il < hp.n_layer; ++il) if (!hp.is_recr[il]) { const int t[2] = {(int) L[(size_t) il].wk.type, (int) L[(size_t) il].wv.type}; add(t, sizeof(t)); }
        return h;
    }

    void qsa_shutdown() {
        { std::lock_guard<std::mutex> lk(qsa_mu); qsa_stop = true; }
        qsa_cv.notify_all();
        if (qsa_thread.joinable()) qsa_thread.join();
    }

    // The index grows with the conversation. No command buffer may be running.
    bool qsa_grow_index(int blocks) {
        const int all = KvPager::blocks_for(opt.n_ctx, qsa_ratio);
        if (blocks <= qsa_cap) return true;
        const int cap = std::min(all, std::max(blocks, qsa_cap + qsa_cap / 2));
        for (int a = 0; a < qsa_n; ++a) {
            id<MTLBuffer> c = rt.buf((size_t) cap * qsa_dim), s = rt.buf((size_t) cap * (qsa_dim / 32) * 2);
            if (!c || !s) return false;
            if (qsa_cap > 0) {
                memcpy(c.contents, b_idx_codes[(size_t) a].contents, (size_t) qsa_cap * qsa_dim);
                memcpy(s.contents, b_idx_scale[(size_t) a].contents, (size_t) qsa_cap * (qsa_dim / 32) * 2);
            }
            b_idx_codes[(size_t) a] = c; b_idx_scale[(size_t) a] = s;
            kvp->bind_index(a, c.contents, s.contents, cap);
        }
        qsa_cap = cap;
        return true;
    }

    // Before anything of this chunk is encoded.
    bool qsa_begin(int T) {
        const int nb = (n_past + T) / qsa_ratio;
        if (!kvp->failed() && n_past + T <= opt.n_ctx && !qsa_grow_index(nb)) kvp->poison("no memory for the block index");
        if (!kvp->begin_eval(n_past, T, (int32_t *) b_qsa_rows.contents, UB)) { qsa_report(); return false; }
        if (!kvp->all_visible(n_past, T)) {
            const size_t need = (size_t) kvp->pass_queries(n_past, T, qsa_qmax) * (size_t) nb * sizeof(float);
            if (!b_qsa_scores || b_qsa_scores.length < need) b_qsa_scores = rt.buf(need + need / 4);
            if (!b_qsa_scores) { kvp->poison("no memory for the block scores"); qsa_report(); return false; }
        }
        return true;
    }
    // The command buffers of the step have completed.
    bool qsa_end() {
        if (ev_qsa_done.signaledValue < ev_qsa_seq) { // one of them failed before the GPU asked for its blocks
            { std::lock_guard<std::mutex> lk(qsa_mu); qsa_cancel = ev_qsa_seq; qsa_jobs.clear(); }
            kvp->poison("a GPU command buffer failed");
            ev_qsa_done.signaledValue = ev_qsa_seq;
        }
        const bool ok = kvp->end_eval();
        const auto & s = kvp->stats();
        st.kv_picks = s.picks; st.kv_hits = s.hits; st.kv_read_blocks = s.read_blocks; st.kv_write_blocks = s.write_blocks;
        st.t_kv_read = s.t_read; st.t_kv_write = s.t_write; st.t_kv_topk = s.t_topk;
        if (!ok) qsa_report();
        return ok;
    }
    void qsa_report() { fprintf(stderr, "smol: K/V store: %s\n", kvp->error_text().c_str()); }

    void qsa_serve() {
#if defined(__APPLE__)
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
#endif
        for (;;) @autoreleasepool {
            QsaJob j;
            {
                std::unique_lock<std::mutex> lk(qsa_mu);
                qsa_cv.wait(lk, [&] { return qsa_stop || !qsa_jobs.empty(); });
                if (qsa_stop) return;
                j = qsa_jobs.front();
                qsa_jobs.pop_front();
            }
            bool cancelled = false;
            while (!cancelled && ev_qsa_go.signaledValue < j.seq) {
                { std::lock_guard<std::mutex> lk(qsa_mu); if (qsa_stop) return; cancelled = j.seq <= qsa_cancel; }
                if (@available(macOS 12.0, *)) [ev_qsa_go waitUntilSignaledValue:j.seq timeoutMS:100];
                else std::this_thread::yield();
            }
            if (cancelled) continue;
            if (!kvp->select(j.a, j.pos0, j.t0, j.Q, (const float *) b_qsa_scores.contents, j.stride, qsa_list(j.a), qsa_meta(j.a))) {
                qsa_blank(j.a, j.t0, j.Q); // the GPU must not follow a half-made list; the caller sees the error after the step
            }
            ev_qsa_done.signaledValue = j.seq;
        }
    }
    void qsa_blank(int a, int t0, int Q) { for (int t = 0; t < Q; ++t) qsa_meta(a)[t0 + t] = {0, 0}; }

    void qsa_bar(id<MTLComputeCommandEncoder> e) { if (rt.use_concurrent) [e memoryBarrierWithScope:MTLBarrierScopeBuffers]; }
    id<MTLComputeCommandEncoder> qsa_enc(id<MTLCommandBuffer> cb) {
        return rt.use_concurrent ? [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent] : [cb computeCommandEncoder];
    }

    // The index projections, encoded beside those of q, k and v.
    void qsa_encode_proj(id<MTLComputeCommandEncoder> enc, int il, int T) {
        const auto & l = L[(size_t) il];
        proj(enc, l.idx_k, b_cur, 0, T, b_idx_kraw, 0);
        if (!kvp->all_visible(n_past, T)) proj(enc, l.idx_q, b_cur, 0, T, b_idx_qraw, 0);
    }

    // b_q, b_k, b_v and the index projections are ready. The attention output ends in b_q, as on the in-memory path.
    // enc may be replaced by a new encoder of the same command buffer.
    void qsa_encode(id<MTLCommandBuffer> cb, __strong id<MTLComputeCommandEncoder> & enc, int il, int T) {
        const auto & l = L[(size_t) il];
        const int a = qsa_of[(size_t) il], pos0 = n_past;
        const bool all = kvp->all_visible(pos0, T);

        struct { int32_t nh, nkv, D, rdim, pos0, T; float rbase, eps; } qa = {
            hp.n_head, hp.n_head_kv, hp.head_dim, hp.rope_dim, pos0, T, hp.rope_base, hp.rms_eps
        };
        [enc setComputePipelineState:rt.pipe("q4_qsa_prep_q")];
        [enc setBytes:&qa length:sizeof(qa) atIndex:0];
        [enc setBuffer:b_q offset:0 atIndex:1]; [enc setBuffer:res offset:l.attn_q_norm.buf_off atIndex:2];
        [enc setBuffer:b_attn_out offset:0 atIndex:3]; [enc setBuffer:b_q_gate offset:0 atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(hp.n_head, T, 1) threadsPerThreadgroup:MTLSizeMake(hp.head_dim, 1, 1)];

        [enc setComputePipelineState:rt.pipe("q4_qsa_prep_kv_q8_at")];
        [enc setBytes:&qa length:sizeof(qa) atIndex:0];
        [enc setBuffer:b_k offset:0 atIndex:1]; [enc setBuffer:b_v offset:0 atIndex:2];
        [enc setBuffer:res offset:l.attn_k_norm.buf_off atIndex:3];
        [enc setBuffer:kc[il] offset:0 atIndex:4]; [enc setBuffer:vc[il] offset:0 atIndex:5];
        [enc setBuffer:ks[il] offset:0 atIndex:6]; [enc setBuffer:vs[il] offset:0 atIndex:7];
        [enc setBuffer:b_qsa_rows offset:(size_t) a * UB * sizeof(int32_t) atIndex:8];
        [enc dispatchThreadgroups:MTLSizeMake(hp.n_head_kv, T, 1) threadsPerThreadgroup:MTLSizeMake(hp.head_dim, 1, 1)];

        struct { int32_t nh, dim, rdim, pos0, T, ring, block, block0; float rbase, eps; } ia = {
            qsa_heads, qsa_dim, hp.rope_dim, pos0, T, qsa_ring, qsa_ratio, pos0 / qsa_ratio, hp.rope_base, hp.rms_eps
        };
        [enc setComputePipelineState:rt.pipe("q4_qsa_idx_ring")];
        [enc setBytes:&ia length:sizeof(ia) atIndex:0];
        [enc setBuffer:b_idx_kraw offset:0 atIndex:1]; [enc setBuffer:b_idx_ring[(size_t) a] offset:0 atIndex:2];
        [enc dispatchThreads:MTLSizeMake(qsa_dim, T, 1) threadsPerThreadgroup:MTLSizeMake(qsa_dim, 1, 1)];
        if (!all) {
            [enc setComputePipelineState:rt.pipe("q4_qsa_idx_prep_q")];
            [enc setBytes:&ia length:sizeof(ia) atIndex:0];
            [enc setBuffer:b_idx_qraw offset:0 atIndex:1]; [enc setBuffer:res offset:l.idx_qn.buf_off atIndex:2];
            [enc setBuffer:b_idx_q offset:0 atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake(qsa_heads, T, 1) threadsPerThreadgroup:MTLSizeMake(qsa_dim, 1, 1)];
        }
        qsa_bar(enc);
        const int done = (pos0 + T) / qsa_ratio - pos0 / qsa_ratio;
        if (done > 0) {
            [enc setComputePipelineState:rt.pipe("q4_qsa_idx_pool")];
            [enc setBytes:&ia length:sizeof(ia) atIndex:0];
            [enc setBuffer:b_idx_ring[(size_t) a] offset:0 atIndex:1]; [enc setBuffer:res offset:l.idx_kn.buf_off atIndex:2];
            [enc setBuffer:b_idx_codes[(size_t) a] offset:0 atIndex:3]; [enc setBuffer:b_idx_scale[(size_t) a] offset:0 atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake(done, 1, 1) threadsPerThreadgroup:MTLSizeMake(qsa_dim, 1, 1)];
            qsa_bar(enc);
        }
        st.n_disp += 5;

        const int nb = (pos0 + T) / qsa_ratio;
        const int Q  = all ? T : kvp->pass_queries(pos0, T, qsa_qmax);
        if (all && !kvp->list_all(a, pos0, T, qsa_list(a), qsa_meta(a))) qsa_blank(a, 0, T);
        for (int t0 = 0; t0 < T; t0 += Q) {
            const int n = std::min(Q, T - t0);
            if (!all) {
                struct { int32_t nh, dim, t0, stride; } sa = {qsa_heads, qsa_dim, t0, nb};
                [enc setComputePipelineState:rt.pipe("q4_qsa_idx_score")];
                [enc setBytes:&sa length:sizeof(sa) atIndex:0];
                [enc setBuffer:b_idx_q offset:0 atIndex:1];
                [enc setBuffer:b_idx_codes[(size_t) a] offset:0 atIndex:2]; [enc setBuffer:b_idx_scale[(size_t) a] offset:0 atIndex:3];
                [enc setBuffer:b_qsa_scores offset:0 atIndex:4];
                [enc dispatchThreads:MTLSizeMake(nb, n, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                const uint64_t seq = ++ev_qsa_seq;
                [enc endEncoding];
                [cb encodeSignalEvent:ev_qsa_go value:seq];
                [cb encodeWaitForEvent:ev_qsa_done value:seq];
                enc = qsa_enc(cb);
                { std::lock_guard<std::mutex> lk(qsa_mu); qsa_jobs.push_back({seq, a, pos0, t0, n, nb}); }
                qsa_cv.notify_one();
            }
            struct { int32_t nh, nkv, D, t0; float scale; } aa = {
                hp.n_head, hp.n_head_kv, hp.head_dim, t0, 1.0f / sqrtf((float) hp.head_dim)
            };
            const bool shared = opt_gqa8_pf && T >= 16;
            [enc setComputePipelineState:rt.pipe(shared ? "q4_qsa_attn_q8_gqa8_sel" : "q4_qsa_attn_q8_sel")];
            [enc setBytes:&aa length:sizeof(aa) atIndex:0];
            [enc setBuffer:b_attn_out offset:0 atIndex:1];
            [enc setBuffer:kc[il] offset:0 atIndex:2]; [enc setBuffer:vc[il] offset:0 atIndex:3];
            [enc setBuffer:ks[il] offset:0 atIndex:4]; [enc setBuffer:vs[il] offset:0 atIndex:5];
            [enc setBuffer:b_q_gate offset:0 atIndex:6]; [enc setBuffer:b_q offset:0 atIndex:7];
            [enc setBuffer:b_qsa_list offset:(size_t) a * qsa_list_cap * sizeof(int32_t) atIndex:8];
            [enc setBuffer:b_qsa_meta offset:(size_t) a * UB * sizeof(KvSelMeta) atIndex:9];
            [enc dispatchThreadgroups:MTLSizeMake(shared ? hp.n_head_kv : hp.n_head, n, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 8, 1)];
            st.n_disp += 2;
            qsa_bar(enc);
        }
    }

    // ---- state that is small enough to copy: token history, DeltaNet, the raw index keys of the open block

    void qsa_pack(std::vector<uint8_t> & out) const {
        auto put = [&](const void * p, size_t n) { const size_t at = out.size(); out.resize(at + n); memcpy(out.data() + at, p, n); };
        out.clear();
        const uint32_t n = (uint32_t) n_past;
        put(&n, sizeof(n));
        put(tok_history.data(), (size_t) n * sizeof(int32_t));
        for (int il = 0; il < hp.n_layer; ++il) if (hp.is_recr[il]) {
            put(gdn_conv_st[il].contents, gdn_conv_st[il].length);
            put(gdn_ssm_st[il].contents, gdn_ssm_st[il].length);
        }
        if (ple_conv_st) put(ple_conv_st.contents, ple_conv_st.length);
        for (int a = 0; a < qsa_n; ++a) for (int p = n_past / qsa_ratio * qsa_ratio; p < n_past; ++p) {
            put((const float *) b_idx_ring[(size_t) a].contents + (size_t) (p % qsa_ring) * qsa_dim, (size_t) qsa_dim * sizeof(float));
        }
    }
    bool qsa_unpack(const std::vector<uint8_t> & in) {
        size_t at = 0;
        auto get = [&](void * p, size_t n) { if (at + n > in.size()) return false; memcpy(p, in.data() + at, n); at += n; return true; };
        uint32_t n = 0;
        if (!get(&n, sizeof(n)) || (size_t) n > in.size() / sizeof(int32_t)) return false;
        tok_history.resize(n);
        bool ok = get(tok_history.data(), (size_t) n * sizeof(int32_t));
        for (int il = 0; il < hp.n_layer; ++il) if (hp.is_recr[il]) {
            ok = ok && get(gdn_conv_st[il].contents, gdn_conv_st[il].length) && get(gdn_ssm_st[il].contents, gdn_ssm_st[il].length);
        }
        if (ple_conv_st) ok = ok && get(ple_conv_st.contents, ple_conv_st.length);
        for (int a = 0; a < qsa_n; ++a) for (int p = (int) n / qsa_ratio * qsa_ratio; p < (int) n; ++p) {
            ok = ok && get((float *) b_idx_ring[(size_t) a].contents + (size_t) (p % qsa_ring) * qsa_dim, (size_t) qsa_dim * sizeof(float));
        }
        n_past = (int) n;
        ver_valid = false; ver_T = 0; ver_n_past0 = -1;
        return ok && at == in.size();
    }

    struct QsaSnap { std::shared_ptr<KvFile> file; uint64_t tag; };
    static uint64_t qsa_tag() { std::random_device rd; return ((uint64_t) rd() << 32) ^ rd(); }

    void qsa_save(StateSnapshot & out) const {
        out.arch = "qwen4exp";
        out.n_past = n_past;
        out.ext.reset();
        qsa_pack(out.payload);
        auto s = std::make_shared<QsaSnap>();
        s->tag = qsa_tag();
        std::string err;
        s->file = kvp->snapshot(kvp->snapshot_name(), s->tag, false, err);
        // Without a clone the engine itself is still fine: the caller sees that ext is empty.
        if (!s->file) { fprintf(stderr, "smol: no snapshot: %s\n", err.c_str()); return; }
        out.ext = s;
    }
    void qsa_restore(const StateSnapshot & in) {
        const auto s = std::static_pointer_cast<QsaSnap>(in.ext);
        std::string err = "the snapshot has no K/V file";
        if (dflash.active) dflash.reset();
        if (!s || !qsa_grow_index(in.n_past / qsa_ratio) || !kvp->restore(s->file->path, in.n_past, s->tag, err) || !qsa_unpack(in.payload)) {
            kvp->poison("restoring failed: " + err);
        }
    }

    // A conversation on disk: BASE.kv (a clone of the K/V file) and BASE.state (everything else).
    struct SessionHeader { uint64_t magic, tag, fingerprint, bytes; };
    static constexpr uint64_t SESSION_MAGIC = 0x3153455353534c4dull;

    // What was written so far reaches the disk before anything later (the renames). Not every volume can do the cheap
    // kind; if none works the session is still good, unless the power fails in the next seconds, and then the tag shows it.
    static void on_disk_first(int fd) {
#if defined(F_BARRIERFSYNC)
        if (fcntl(fd, F_BARRIERFSYNC) != -1) return;
        if (fcntl(fd, F_FULLFSYNC) != -1) return;
#endif
        fsync(fd);
    }

    bool save_session(const std::string & base, std::string & err) override {
        if (!kvp) { err = "start with --kv-dir to store conversations"; return false; }
        if (broken || kvp->failed()) { err = broken ? "the last step was lost" : kvp->error_text(); return false; }
        std::vector<uint8_t> body;
        qsa_pack(body);
        const SessionHeader h{SESSION_MAGIC, qsa_tag(), kvp->config().fingerprint, body.size()};
        const std::string kv = base + ".kv", state = base + ".state";
        const auto f = kvp->snapshot(kv + ".tmp", h.tag, true, err);
        if (!f) return false;
        const int fd = open((state + ".tmp").c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0600);
        bool ok = fd >= 0 && write(fd, &h, sizeof(h)) == (ssize_t) sizeof(h);
        for (size_t at = 0; ok && at < body.size();) {
            const ssize_t n = write(fd, body.data() + at, std::min<size_t>(body.size() - at, 64u << 20));
            ok = n > 0;
            at += ok ? (size_t) n : 0;
        }
        if (ok) { on_disk_first(fd); on_disk_first(f->fd); }
        if (fd >= 0) close(fd);
        // Between the two renames the pair does not match. The tag shows that, and loading refuses it.
        ok = ok && rename((kv + ".tmp").c_str(), kv.c_str()) == 0 && rename((state + ".tmp").c_str(), state.c_str()) == 0;
        if (!ok) { err = "writing " + base + " failed: " + strerror(errno); unlink((kv + ".tmp").c_str()); unlink((state + ".tmp").c_str()); }
        return ok;
    }
    bool load_session(const std::string & base, std::string & err) override {
        if (!kvp) { err = "start with --kv-dir to load conversations"; return false; }
        SessionHeader h{};
        std::vector<uint8_t> body;
        const int fd = open((base + ".state").c_str(), O_RDONLY);
        struct stat sb;
        bool ok = fd >= 0 && fstat(fd, &sb) == 0 && read(fd, &h, sizeof(h)) == (ssize_t) sizeof(h) && h.magic == SESSION_MAGIC &&
                  h.fingerprint == kvp->config().fingerprint && (uint64_t) sb.st_size == sizeof(h) + h.bytes;
        if (ok) body.resize(h.bytes);
        for (size_t at = 0; ok && at < body.size();) {
            const ssize_t n = read(fd, body.data() + at, std::min<size_t>(body.size() - at, 64u << 20));
            ok = n > 0;
            at += ok ? (size_t) n : 0;
        }
        if (fd >= 0) close(fd);
        uint32_t n = 0;
        if (ok && body.size() >= sizeof(n)) memcpy(&n, body.data(), sizeof(n));
        if (!ok || n == 0 || (int64_t) n > opt.n_ctx) { err = base + ".state is missing, damaged or from another model"; return false; }
        reset();
        if (!qsa_grow_index((int) n / qsa_ratio)) { err = "no memory for the block index"; return false; }
        if (!kvp->restore(base + ".kv", (int) n, h.tag, err)) { reset(); return false; }
        if (!qsa_unpack(body)) { err = base + ".state does not fit this model"; reset(); return false; }
        return true;
    }
    const std::vector<int32_t> & history() const override { return tok_history; }
