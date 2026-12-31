#include "tools/hold.h"
#include <cstdio>
#include <cstdlib>
#include <thread>
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAILED %s:%d: %s\n", __FILE__, __LINE__, #c); exit(1); } } while (0)
static void ms(int n) { std::this_thread::sleep_for(std::chrono::milliseconds(n)); }
int main() {
    Hold h; std::atomic<bool> stop{false}, end{false}; std::atomic<int> steps{0}, meanwhile{0};
    std::thread t([&] { while (!end) { h.pass([&] { ++meanwhile; }, stop); ++steps; ms(1); } });
    while (steps < 5) ms(1);
    CHECK(!h.standing());
    h.set(true); while (!h.standing()) ms(1);
    const int at = steps; ms(700); CHECK(steps == at && meanwhile >= 2 && h.on());
    h.set(false); while (steps == at) ms(1); CHECK(!h.on());
    h.set(true, 0.3); while (!h.standing()) ms(1);
    const int b = steps; while (steps == b) ms(1); CHECK(!h.on()); // ends by itself
    h.set(true); while (!h.standing()) ms(1);
    end = true; stop = true; t.join(); // shutting down does not wait for it
    printf("hold: passed\n");
}
