// Reading the model from the SSD: threads, scatter reads, and what happens when a read fails.
// Plain C++17, tested on Linux (tests/test_expert_store.cpp).
//
// A failed read must never go unnoticed: the model would go on computing with whatever was in that memory before.
// Every read is tried again for about a second and a half (a disk that wakes up, a cable that was moved); a file on
// a volume that came back is opened again. After that the caller gets `false` and has to stop.
#pragma once

#include <atomic>
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <deque>
#include <map>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include <fcntl.h>
#include <pthread.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <unistd.h>

namespace smol {

// The files that may be opened again under the same number when reading them fails.
class FileWatch {
public:
    static FileWatch & get() { static FileWatch w; return w; }
    void add(int fd, const std::string & path, bool nocache) {
        struct stat s;
        if (fd < 0 || fstat(fd, &s) != 0) return;
        std::lock_guard<std::mutex> l(m);
        files[fd] = {path, s.st_size, s.st_mtime, nocache};
    }
    void drop(int fd) { std::lock_guard<std::mutex> l(m); files.erase(fd); }
    // True when fd is a freshly opened handle of the same file now.
    bool reopen(int fd) {
        std::lock_guard<std::mutex> l(m);
        const auto it = files.find(fd);
        if (it == files.end()) return false;
        const int n = ::open(it->second.path.c_str(), O_RDONLY);
        if (n < 0) return false;
        struct stat s;
        bool ok = fstat(n, &s) == 0 && s.st_size == it->second.size && s.st_mtime == it->second.mtime;
#if defined(F_NOCACHE)
        if (ok && it->second.nocache) fcntl(n, F_NOCACHE, 1);
#endif
        ok = ok && dup2(n, fd) == fd; // other threads keep using the same number
        close(n);
        return ok;
    }
    std::atomic<int> test_fail{0}; // tests: this many reads fail with EIO
    std::atomic<int> test_delay_ms{0};
private:
    struct File { std::string path; off_t size; time_t mtime; bool nocache; };
    std::mutex m;
    std::map<int, File> files;
};

// One stretch of a file into up to three places in memory.
struct ReadParts { uint8_t * dst[3] = {nullptr, nullptr, nullptr}; size_t len[3] = {0, 0, 0}; };

inline bool read_exact(int fd, uint64_t off, const ReadParts & p) {
    const size_t total = p.len[0] + p.len[1] + p.len[2];
    static constexpr int wait_ms[] = {5, 50, 300, 1200};
    size_t got = 0;
    int tries = 0;
    while (got < total) {
        struct iovec v[3];
        int n = 0;
        size_t skip = got;
        for (int i = 0; i < 3; ++i) {
            if (skip >= p.len[i]) { skip -= p.len[i]; continue; }
            v[n++] = {p.dst[i] + skip, p.len[i] - skip};
            skip = 0;
        }
        ssize_t r;
        auto & w = FileWatch::get();
        if (const int d = w.test_delay_ms.load(std::memory_order_relaxed)) usleep((useconds_t) d * 1000);
        if (w.test_fail.load(std::memory_order_relaxed) > 0 && w.test_fail.fetch_sub(1) > 0) { r = -1; errno = EIO; }
        else r = n == 1 ? pread(fd, v[0].iov_base, v[0].iov_len, (off_t) (off + got)) : preadv(fd, v, n, (off_t) (off + got));
        if (r > 0) { got += (size_t) r; continue; }
        if (r < 0 && errno == EINTR) continue;
        const int e = r < 0 ? errno : 0;
        if (r == 0 || tries == 4) { // the end of the file, or nothing helps
            fprintf(stderr, "smol: reading %zu bytes at %llu failed: %s\n", total, (unsigned long long) off, r == 0 ? "the file is too short" : strerror(e));
            return false;
        }
        usleep((useconds_t) wait_ms[tries++] * 1000);
        w.reopen(fd);
    }
    return true;
}
inline bool read_exact(int fd, uint64_t off, void * dst, size_t len) {
    ReadParts p; p.dst[0] = (uint8_t *) dst; p.len[0] = len;
    return read_exact(fd, off, p);
}

// SSD I/O threads.
class IOPool {
public:
    struct Job {
        int                fd = -1;
        uint64_t           off = 0;
        size_t             len = 0;
        uint8_t *          dst = nullptr;
        std::atomic<int> * counter = nullptr; // counted down when the job is over, good or bad
        std::atomic<int> * bad = nullptr;     // set to 1 before that if the read failed
        uint8_t *          dst2 = nullptr, * dst3 = nullptr; // the bytes that follow, for other places
        size_t             len2 = 0, len3 = 0;
    };

    void start(int n) {
        if (!th.empty()) return;
        for (int i = 0; i < n; ++i) th.emplace_back([this] { run(); });
    }

    ~IOPool() {
        { std::lock_guard<std::mutex> l(m); quit = true; }
        cv.notify_all();
        for (auto & t : th) if (t.joinable()) t.join();
    }

    // Urgent jobs go before all others, in the given order.
    void submit_batch(const std::vector<Job> & jobs, bool urgent) {
        if (jobs.empty()) return;
        {
            std::lock_guard<std::mutex> l(m);
            if (urgent) q.insert(q.begin(), jobs.begin(), jobs.end());
            else        q.insert(q.end(), jobs.begin(), jobs.end());
        }
        if (jobs.size() == 1) cv.notify_one(); else cv.notify_all();
    }

    void wait(std::atomic<int> * c) {
        if (!c || c->load(std::memory_order_acquire) <= 0) return;
        std::unique_lock<std::mutex> l(m);
        cv_done.wait(l, [&] { return c->load(std::memory_order_acquire) <= 0; });
    }

    // The same for at most so many seconds. False: it is not done yet.
    bool wait_for(std::atomic<int> * c, double seconds) {
        if (c->load(std::memory_order_acquire) <= 0) return true;
        if (seconds <= 0) return false;
        std::unique_lock<std::mutex> l(m);
        return cv_done.wait_for(l, std::chrono::duration<double>(seconds), [&] { return c->load(std::memory_order_acquire) <= 0; });
    }

    // False when one of these jobs failed. Earlier failures don't count.
    bool run_all(std::vector<Job> & jobs) {
        if (jobs.empty()) return true;
        std::atomic<int> c((int) jobs.size()), bad(0);
        for (auto & j : jobs) { j.counter = &c; j.bad = &bad; }
        submit_batch(jobs, true);
        wait(&c);
        return bad.load() == 0;
    }

private:
    void run() {
#if defined(__APPLE__)
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
#endif
        for (;;) {
            Job j;
            {
                std::unique_lock<std::mutex> l(m);
                cv.wait(l, [&] { return quit || !q.empty(); });
                if (quit) return;
                j = q.front();
                q.pop_front();
            }
            ReadParts p;
            p.dst[0] = j.dst; p.dst[1] = j.dst2; p.dst[2] = j.dst3;
            p.len[0] = j.len; p.len[1] = j.len2; p.len[2] = j.len3;
            if (!read_exact(j.fd, j.off, p) && j.bad) j.bad->store(1);
            if (j.counter && j.counter->fetch_sub(1, std::memory_order_acq_rel) == 1) {
                std::lock_guard<std::mutex> l(m);
                cv_done.notify_all();
            }
        }
    }

    std::vector<std::thread> th;
    std::mutex m;
    std::condition_variable cv, cv_done;
    std::deque<Job> q;
    bool quit = false;
};

} // namespace smol
