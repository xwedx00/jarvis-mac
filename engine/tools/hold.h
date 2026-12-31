// "Stand still": while the person speaks, the speech models get the whole Mac. The engine stops at the next point where
// nothing runs (between two tokens, or two layers of a long prompt), keeps the connection open and goes on from there.
// Ends by itself, so that a crashed caller cannot stop the engine for ever. Plain C++ (tests/test_hold.cpp).
#pragma once

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <functional>
#include <mutex>

class Hold {
public:
    static constexpr double LONGEST = 600; // seconds

    void set(bool on, double longest = LONGEST) {
        { std::lock_guard<std::mutex> l(m); on_ = on; end = now() + longest; }
        cv.notify_all();
    }
    bool on() { std::lock_guard<std::mutex> l(m); return check(); }
    // True while a caller of pass() really stands still.
    bool standing() const { return stands.load(); }

    // Called where nothing runs. Returns at once, or when the hold is over or `stop` is set. `meanwhile` runs five times
    // a second during the hold (the memory may have to be given back just then).
    void pass(const std::function<void()> & meanwhile, const std::atomic<bool> & stop) {
        std::unique_lock<std::mutex> l(m);
        while (check() && !stop.load()) {
            l.unlock();
            meanwhile();
            stands = true;
            l.lock();
            if (check()) cv.wait_for(l, std::chrono::milliseconds(200));
        }
        stands = false;
    }

private:
    static double now() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
    bool check() { if (on_ && now() >= end) on_ = false; return on_; }
    std::mutex m;
    std::condition_variable cv;
    bool on_ = false;
    double end = 0;
    std::atomic<bool> stands{false};
};
