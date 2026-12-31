// Several conversations on one engine. The engine holds one at a time; this book keeps the others on disk
// (Engine::save_session) and finds the one that a new request continues. Agents that take turns then pay for
// their own new tokens only, and a restart of the server loses nothing.
//
//   DIR/talk-<n>.kv, .state   written by the engine
//   DIR/talk-<n>.tok          the tokens, to recognise the conversation
//   DIR/lock                  held while a server uses the directory
//
// A stored conversation can stand for hours of reading, so files are only removed when there are more than the
// limit, when a newer version replaces them, or when they are leftovers without a .tok.
// Plain C++, tested on Linux (tests/test_talk_book.cpp).
#pragma once

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <functional>
#include <string>
#include <vector>

#include <dirent.h>
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

class TalkBook {
public:
    using Save = std::function<bool(const std::string & base, std::string & err)>;
    // Must fail unless the engine then holds exactly these tokens.
    using Load = std::function<bool(const std::string & base, const std::vector<int32_t> & tokens, std::string & err)>;
    static constexpr size_t MIN_TOKENS = 256; // shorter ones are read again faster than they are stored

    TalkBook() = default;
    TalkBook(const TalkBook &) = delete;
    TalkBook & operator=(const TalkBook &) = delete;
    ~TalkBook() { if (lock_fd >= 0) close(lock_fd); }

    // False when another server uses the directory. With keep = 0 the book stays closed and touches nothing.
    bool open(const std::string & directory, int keep, Save save_fn, Load load_fn, std::string & err) {
        dir = directory; limit = std::max(0, keep); save = std::move(save_fn); load = std::move(load_fn);
        talks.clear(); current = -1;
        if (limit == 0) return true;
        if (lock_fd < 0) lock_fd = ::open((dir + "/lock").c_str(), O_RDWR | O_CREAT | O_CLOEXEC, 0600);
        if (lock_fd < 0 || flock(lock_fd, LOCK_EX | LOCK_NB) != 0) {
            err = dir + " is in use by another server (or one that is still shutting down)";
            return false;
        }
        std::vector<std::string> parts;
        if (DIR * d = opendir(dir.c_str())) {
            while (dirent * e = readdir(d)) {
                int id = 0, end = 0;
                if (sscanf(e->d_name, "talk-%d.%n", &id, &end) == 1 && end > 0) parts.push_back(e->d_name);
                end = 0;
                if (sscanf(e->d_name, "talk-%d.tok%n", &id, &end) != 1 || end == 0 || e->d_name[end] != 0) continue;
                Talk t; t.id = id;
                if (read_tokens(base(id) + ".tok", t) && t.tokens.size() >= MIN_TOKENS) talks.push_back(std::move(t));
                next_id = std::max(next_id, id + 1);
            }
            closedir(d);
        }
        std::sort(talks.begin(), talks.end(), [](const Talk & a, const Talk & b) { return a.used < b.used; });
        clock = talks.empty() ? 0 : talks.back().used;
        for (const auto & p : parts) { // leftovers of a crash: no readable .tok, or a .tmp
            int id = 0;
            sscanf(p.c_str(), "talk-%d.", &id);
            next_id = std::max(next_id, id + 1);
            if (find(id) < 0 || (p.size() > 4 && p.compare(p.size() - 4, 4, ".tmp") == 0)) unlink((dir + "/" + p).c_str());
        }
        return true;
    }
    bool active() const { return limit > 0; }
    size_t size() const { return talks.size(); }

    // Store what the engine holds now, unless nothing changed since it was stored or loaded.
    bool put(const std::vector<int32_t> & tokens, std::string & err) {
        if (!active() || tokens.size() < MIN_TOKENS) return true;
        int i = find(current);
        if (i >= 0 && talks[(size_t) i].tokens == tokens) return true;
        // The same conversation, further on: replace it. Another one that begins the same stays.
        if (i >= 0 && !begins_with(tokens, talks[(size_t) i].tokens)) i = -1;
        const int id = i >= 0 ? talks[(size_t) i].id : next_id++;
        unlink((base(id) + ".tok").c_str()); // while it is being replaced it doesn't exist
        if (!save(base(id), err)) {
            // The older version is untouched (or the engine refuses it when loading): it stays in the book.
            if (i >= 0) write_tokens(base(id) + ".tok", talks[(size_t) i]); else remove(id);
            return false;
        }
        Talk t; t.id = id; t.used = ++clock; t.tokens = tokens;
        if (!write_tokens(base(id) + ".tok", t)) { // the engine's files are newer than any token list we have: useless
            err = "cannot write " + base(id) + ".tok";
            if (i >= 0) drop((size_t) i); else remove(id);
            return false;
        }
        if (i >= 0) talks.erase(talks.begin() + i);
        talks.push_back(std::move(t));
        current = id;
        while ((int) talks.size() > limit) drop(0);
        return true;
    }

    // Load the longest stored conversation that `prompt` continues, if it saves more than `at_least` tokens.
    // Returns the number of tokens the engine holds afterwards, 0 when nothing was loaded.
    size_t take(const std::vector<int32_t> & prompt, size_t at_least, std::string & err) {
        for (;;) {
            int best = -1;
            for (size_t i = 0; i < talks.size(); ++i) {
                const auto & t = talks[i].tokens;
                if (t.size() > at_least && t.size() < prompt.size() && begins_with(prompt, t) &&
                    (best < 0 || t.size() > talks[(size_t) best].tokens.size())) best = (int) i;
            }
            if (best < 0) return 0;
            if (load(base(talks[(size_t) best].id), talks[(size_t) best].tokens, err)) {
                Talk t = std::move(talks[(size_t) best]);
                talks.erase(talks.begin() + best);
                t.used = ++clock;
                current = t.id;
                const size_t n = t.tokens.size();
                talks.push_back(std::move(t));
                return n;
            }
            // Damaged, from another model or context size, or a passing disk error. Forget it for this run, keep the files.
            if (talks[(size_t) best].id == current) current = -1;
            talks.erase(talks.begin() + best);
        }
    }
    // The engine was reset or restored to something that is not in the book.
    void leave() { current = -1; }

private:
    struct Talk { int id = 0; uint64_t used = 0; std::vector<int32_t> tokens; };
    std::string dir;
    int limit = 0, next_id = 1, current = -1, lock_fd = -1;
    uint64_t clock = 0;
    std::vector<Talk> talks; // oldest first
    Save save;
    Load load;

    std::string base(int id) const { return dir + "/talk-" + std::to_string(id); }
    int find(int id) const { for (size_t i = 0; i < talks.size(); ++i) if (talks[i].id == id) return (int) i; return -1; }
    static bool begins_with(const std::vector<int32_t> & a, const std::vector<int32_t> & head) {
        return head.size() <= a.size() && std::equal(head.begin(), head.end(), a.begin());
    }
    void remove(int id) const { for (const char * e : {".tok", ".state", ".kv"}) unlink((base(id) + e).c_str()); }
    void drop(size_t i) { if (talks[i].id == current) current = -1; remove(talks[i].id); talks.erase(talks.begin() + (long) i); }

    static bool write_tokens(const std::string & path, const Talk & t) {
        FILE * f = fopen((path + ".tmp").c_str(), "wb");
        if (!f) return false;
        const uint64_t h[2] = {t.used, t.tokens.size()};
        bool ok = fwrite(h, sizeof(h), 1, f) == 1 && fwrite(t.tokens.data(), sizeof(int32_t), t.tokens.size(), f) == t.tokens.size();
        ok = fclose(f) == 0 && ok;
        return ok && rename((path + ".tmp").c_str(), path.c_str()) == 0;
    }
    static bool read_tokens(const std::string & path, Talk & t) {
        FILE * f = fopen(path.c_str(), "rb");
        if (!f) return false;
        uint64_t h[2] = {0, 0};
        bool ok = fread(h, sizeof(h), 1, f) == 1 && h[1] <= (1u << 24);
        if (ok) { t.used = h[0]; t.tokens.resize(h[1]); ok = fread(t.tokens.data(), sizeof(int32_t), h[1], f) == h[1]; }
        fclose(f);
        return ok;
    }
};
