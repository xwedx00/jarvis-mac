#include "tools/talk_book.h"
#include <map>
#include <random>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <sys/stat.h>
static int checks = 0;
#define CHECK(c) do { ++checks; if (!(c)) { fprintf(stderr, "FAILED %s:%d: %s\n", __FILE__, __LINE__, #c); exit(1); } } while (0)

int main() {
    char tmpl[] = "/tmp/talkXXXXXX"; const std::string dir = mkdtemp(tmpl);
    // The engine is a vector here; its "files" are a map.
    std::vector<int32_t> engine; std::map<std::string, std::vector<int32_t>> disk; bool fail_save = false, fail_load = false;
    auto save = [&](const std::string & b, std::string & e) { if (fail_save) { e = "full"; return false; } disk[b] = engine; return true; };
    auto load = [&](const std::string & b, const std::vector<int32_t> & t, std::string & e) { if (fail_load || !disk.count(b)) { e = "bad"; return false; } engine = disk[b]; if (engine != t) { e = "other tokens"; return false; } return true; };
    std::string err;

    // Six agents take turns in random order. The engine must always hold a true beginning of the prompt.
    {
        TalkBook book; CHECK(book.open(dir, 6, save, load, err));
        std::mt19937 g(3); std::vector<std::vector<int32_t>> agent(6);
        for (int a = 0; a < 6; ++a) for (int i = 0; i < 300; ++i) agent[a].push_back(i < 100 ? i : a * 100000 + i); // the first 100 are shared
        size_t read_again = 0, fresh = 0;
        for (int turn = 0; turn < 300; ++turn) {
            auto & p = agent[g() % 6];
            for (int i = 0; i < 40; ++i) p.push_back((int32_t) g());
            size_t have = 0;
            if (engine.size() < p.size() && !engine.empty() && std::equal(engine.begin(), engine.end(), p.begin())) have = engine.size();
            else { CHECK(book.put(engine, err)); have = book.take(p, 0, err); if (!have) { engine.clear(); book.leave(); fresh++; } }
            CHECK(have == engine.size() && std::equal(engine.begin(), engine.end(), p.begin()));
            read_again += p.size() - have;
            engine = p;
            CHECK(book.size() <= 6);
        }
        CHECK(fresh == 6);                     // every agent is read from the start once
        CHECK(read_again == 6 * 300 + 300 * 40); // after that only new tokens
        CHECK(book.put(engine, err));
    }
    // A restart finds them again. A second server is refused while the first one lives.
    {
        TalkBook book; CHECK(book.open(dir, 6, save, load, err)); CHECK(book.size() == 6);
        { TalkBook second; CHECK(!second.open(dir, 6, save, load, err) && err.find("in use") != std::string::npos); }
        auto p = engine; p.push_back(1); engine.clear();
        CHECK(book.take(p, 0, err) == p.size() - 1);
        CHECK(book.take(p, p.size(), err) == 0);     // not worth it
    }
    { TalkBook none; CHECK(none.open(dir, 0, save, load, err) && !none.active() && none.size() == 0 && none.put(engine, err)); }
    // Switching the feature off for a while, or asking for fewer, deletes nothing by itself.
    { TalkBook book; CHECK(book.open(dir, 2, save, load, err)); CHECK(book.size() == 6); }
    // Errors that pass do not cost a stored conversation.
    {
        auto p = engine; p.push_back(1);
        { TalkBook book; CHECK(book.open(dir, 6, save, load, err)); fail_load = true; CHECK(book.take(p, 0, err) == 0); fail_load = false; }
        TalkBook book; CHECK(book.open(dir, 6, save, load, err)); CHECK(book.size() == 6);
        CHECK(book.take(p, 0, err) == p.size() - 1);
        const auto before = engine;
        engine.push_back(5); engine.push_back(6);
        fail_save = true; CHECK(!book.put(engine, err)); fail_save = false;
        engine.clear(); CHECK(book.size() == 6);
        CHECK(book.take(p, 0, err) == before.size() && engine == before); // the older version is still there
        engine.push_back(5); CHECK(book.put(engine, err));
    }
    // Killed in the middle of storing a longer version, or no room for its list: the older version is still there.
    {
        char t2[] = "/tmp/talkXXXXXX"; const std::string live = mkdtemp(t2), dead = live + "-killed";
        auto touch = [](const std::string & p) { fclose(fopen(p.c_str(), "w")); };
        int kill = 0, block = 0;
        auto save2 = [&](const std::string & b, std::string & e) {
            touch(b + ".kv");
            if (kill == 1) std::filesystem::copy(live, dead);
            touch(b + ".state");
            if (kill == 2) std::filesystem::copy(live, dead);
            if (block) mkdir((b + ".tok.tmp").c_str(), 0700); // the list cannot be written
            return save(b, e);
        };
        auto load2 = [&](const std::string & b, const std::vector<int32_t> & t, std::string & e) {
            if (access((b + ".kv").c_str(), F_OK) != 0 || access((b + ".state").c_str(), F_OK) != 0) { e = "files are gone"; return false; }
            return load(live + b.substr(b.rfind('/')), t, e);
        };
        TalkBook book; CHECK(book.open(live, 6, save2, load2, err));
        engine.assign(1000, 7); CHECK(book.put(engine, err));
        for (kill = 1; kill <= 2; ++kill) {
            const size_t old = engine.size();
            for (int i = 0; i < 50; ++i) engine.push_back(i);
            const auto longer = engine;
            CHECK(book.put(engine, err) && book.size() == 1);
            { TalkBook after; CHECK(after.open(dead, 6, save2, load2, err)); CHECK(after.size() == 1);
              auto p = longer; p.push_back(1); engine.clear(); CHECK(after.take(p, 0, err) == old && engine.size() == old); }
            std::filesystem::remove_all(dead);
            engine = longer;
        }
        kill = 0; block = 1;
        const auto before = engine; engine.push_back(5); auto p = engine; p.push_back(1);
        CHECK(!book.put(engine, err) && book.size() == 1); block = 0;
        engine.clear(); CHECK(book.take(p, 0, err) == before.size() && engine == before);
        engine.push_back(5); CHECK(book.put(engine, err) && book.size() == 1);
        int files = 0; for (const auto & f : std::filesystem::directory_iterator(live)) files += f.is_regular_file();
        CHECK(files == 4); // one conversation (.kv, .state, .tok) and the lock
        std::filesystem::remove_all(live);
    }
    // Files that changed behind the list are refused, and leftovers without a list go.
    {
        auto p = engine; p.push_back(1);
        for (auto & d : disk) d.second.push_back(9);
        fclose(fopen((dir + "/talk-77.kv").c_str(), "w")); fclose(fopen((dir + "/talk-77.state.tmp").c_str(), "w"));
        TalkBook book; CHECK(book.open(dir, 6, save, load, err));
        CHECK(access((dir + "/talk-77.kv").c_str(), F_OK) != 0 && access((dir + "/talk-77.state.tmp").c_str(), F_OK) != 0);
        CHECK(book.take(p, 0, err) == 0);
        engine.assign(300, 3); CHECK(book.put(engine, err));
    }
    // More than the limit: the oldest go.
    {
        TalkBook book; CHECK(book.open(dir, 1, save, load, err));
        engine.assign(400, 4); CHECK(book.put(engine, err)); CHECK(book.size() == 1);
    }
    for (const char * f : {"lock"}) unlink((dir + "/" + f).c_str());
    int tok = 0; { DIR * d = opendir(dir.c_str()); while (dirent * e = readdir(d)) if (strstr(e->d_name, ".tok")) { ++tok; unlink((dir + "/" + e->d_name).c_str()); } closedir(d); }
    CHECK(tok == 1);
    int left = 0; DIR * d = opendir(dir.c_str()); while (dirent * e = readdir(d)) left += e->d_name[0] != '.'; closedir(d);
    CHECK(left == 0); rmdir(dir.c_str());
    printf("talk book: %d checks passed\n", checks);
}
