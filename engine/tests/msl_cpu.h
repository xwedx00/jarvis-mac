// Runs Metal kernels on a CPU: just enough of the Metal language for kernels/qsa_paged.metal, the original QSA
// kernels and the matrix kernels of llama.cpp that the experts use. Every GPU thread is a fiber; barriers and simd_* functions switch between them.
// It checks the arithmetic, the indexing and the barriers. It says nothing about speed or about Apple's compiler.
#pragma once
#include <cmath>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <cstdio>
#include <functional>
#include <vector>
#include <signal.h>
#include <ucontext.h>
#include <unistd.h>

// Switching a million times a second: ucontext makes a system call each time, these few lines don't.
#if defined(__x86_64__)
extern "C" void msl_switch(void ** save, void * load);
__asm__(".text\n.globl msl_switch\nmsl_switch:\n push %rbp\n push %rbx\n push %r12\n push %r13\n push %r14\n push %r15\n"
        " mov %rsp,(%rdi)\n mov %rsi,%rsp\n pop %r15\n pop %r14\n pop %r13\n pop %r12\n pop %rbx\n pop %rbp\n ret\n");
#define MSL_FAST 1
#endif

using half = _Float16;
using ushort = unsigned short;
using uint = unsigned int;

template <class T> struct vec4 {
    T v[4];
    vec4() = default;
    vec4(float x) { for (auto & e : v) e = (T) x; }
    vec4(T a, T b, T c, T d) : v{a, b, c, d} {}
    template <class U> explicit vec4(const vec4<U> & o) { for (int i = 0; i < 4; ++i) v[i] = (T) o.v[i]; }
    T & operator[](int i) { return v[i]; }
    const T & operator[](int i) const { return v[i]; }
};
using float4 = vec4<float>;
using half4  = vec4<half>;
using char4  = vec4<signed char>;
using ushort4 = vec4<ushort>;
using int4   = vec4<int>;
template <class T> struct vec2 {
    T v[2];
    vec2() = default;
    vec2(float x) : v{(T) x, (T) x} {}
    T & operator[](int i) { return v[i]; }
};
using float2 = vec2<float>;
using half2  = vec2<half>;
template <class T> vec4<T> operator*(vec4<T> a, T b) { for (auto & e : a.v) e = (T) (e * b); return a; }
template <class T> vec4<T> operator*(vec4<T> a, vec4<T> b) { for (int i = 0; i < 4; ++i) a.v[i] = (T) (a.v[i] * b.v[i]); return a; }
template <class T> vec4<T> operator/(float a, vec4<T> b) { for (auto & e : b.v) e = (T) (a / e); return b; }
template <class T> vec4<T> operator+(vec4<T> a, vec4<T> b) { for (int i = 0; i < 4; ++i) a.v[i] = (T) (a.v[i] + b.v[i]); return a; }
template <class T> vec4<T> operator+(float a, vec4<T> b) { for (auto & e : b.v) e = (T) (a + e); return b; }
template <class T> vec4<T> operator-(vec4<T> a) { for (auto & e : a.v) e = -e; return a; }
template <class T> vec4<T> & operator+=(vec4<T> & a, vec4<T> b) { a = a + b; return a; }
template <class T> T dot(vec4<T> a, vec4<T> b) { T s = 0; for (int i = 0; i < 4; ++i) s = (T) (s + (T) (a.v[i] * b.v[i])); return s; }
inline float4 exp(float4 a) { for (auto & e : a.v) e = std::exp(e); return a; }

struct uint2 { uint x, y; };
struct uint3 { uint x, y, z; uint3() = default; uint3(uint a, uint b, uint c) : x(a), y(b), z(c) {} };

namespace msl {
struct Fiber { ucontext_t ctx; void * sp; std::vector<char> stack; bool done; };
struct Sync  { int arrived = 0; uint64_t gen = 0; float in[32]; float out[2]; float all[2][32]; };
inline std::vector<Fiber> fibers;
inline ucontext_t home;
inline void * home_sp;
inline int cur = 0, width = 32;
inline Sync group;
inline std::vector<Sync> simd;
inline const std::function<void(int)> * body;

inline void yield() {
    const int me = cur;
    const int n = (int) fibers.size();
    int nx = me;
    do nx = (nx + 1) % n; while (fibers[nx].done && nx != me);
    if (nx == me) return;
    cur = nx;
#ifdef MSL_FAST
    msl_switch(&fibers[me].sp, fibers[nx].sp);
#else
    swapcontext(&fibers[me].ctx, &fibers[nx].ctx);
#endif
}
template <class F> float meet(Sync & s, int members, F finish) {
    const uint64_t g = s.gen;
    if (++s.arrived == members) { s.out[g & 1] = finish(); s.arrived = 0; s.gen++; }
    long spins = 0;
    while (s.gen == g) { if (++spins > 100000) { fprintf(stderr, "msl: a barrier is not reached by all threads\n"); abort(); } yield(); }
    return s.out[g & 1];
}
inline void entry() {
    (*body)(cur);
    void * gone; (void) gone;
    fibers[cur].done = true;
#ifdef MSL_FAST
    for (int i = 0; i < (int) fibers.size(); ++i) if (!fibers[i].done) { cur = i; msl_switch(&gone, fibers[i].sp); }
    msl_switch(&gone, home_sp);
#else
    for (int i = 0; i < (int) fibers.size(); ++i) if (!fibers[i].done) { cur = i; setcontext(&fibers[i].ctx); }
    setcontext(&home);
#endif
}
// One threadgroup of n threads.
inline void run_group(int n, const std::function<void(int)> & f) {
    if ((int) fibers.size() != n) { fibers.clear(); fibers.resize(n); for (auto & x : fibers) x.stack.resize(64 << 10); }
    body = &f; group = {}; simd.assign((n + width - 1) / width, {});
#ifdef MSL_FAST
    for (auto & x : fibers) {
        x.done = false;
        // Shifted per fiber: equal offsets in 256 stacks would all fall into the same few cache lines.
        const size_t shift = (size_t) (&x - fibers.data()) * 832 % 32768;
        void ** top = (void **) (((uintptr_t) x.stack.data() + x.stack.size() - shift) & ~(uintptr_t) 15);
        *--top = nullptr;            // keeps the stack aligned as after a call
        *--top = (void *) entry;
        for (int i = 0; i < 6; ++i) *--top = nullptr;
        x.sp = top;
    }
    cur = 0;
    msl_switch(&home_sp, fibers[0].sp);
    return;
#endif
    for (auto & x : fibers) {
        getcontext(&x.ctx);
        x.ctx.uc_stack.ss_sp = x.stack.data(); x.ctx.uc_stack.ss_size = x.stack.size(); x.ctx.uc_link = nullptr;
        x.done = false;
        makecontext(&x.ctx, entry, 0);
    }
    cur = 0;
    swapcontext(&home, &fibers[0].ctx);
}
inline int simd_members() { const int sg = cur / width, n = (int) fibers.size(); return std::min(width, n - sg * width); }
inline float simd_op(float v, bool is_max) {
    Sync & s = simd[cur / width];
    const int n = simd_members();
    s.in[cur % width] = v;
    return meet(s, n, [&] {
        float a = s.in[0];
        for (int i = 1; i < n; ++i) a = is_max ? std::max(a, s.in[i]) : a + s.in[i];
        return a;
    });
}
// For tests with memory that ends in a wall: say so and stop, instead of dumping gigabytes of address space.
inline void stop_at_walls() {
    static char stack[16 << 10];
    stack_t st{}; st.ss_sp = stack; st.ss_size = sizeof(stack); sigaltstack(&st, nullptr);
    struct sigaction a{}; a.sa_flags = SA_ONSTACK;
    a.sa_handler = [](int) { static const char m[] = "FAILED: a kernel used memory that is not its own\n"; (void) !write(2, m, sizeof(m) - 1); _exit(1); };
    sigaction(SIGSEGV, &a, nullptr); sigaction(SIGBUS, &a, nullptr);
}
// What every lane gave, for the shuffles.
inline float simd_from(float v, int lane) {
    Sync & s = simd[cur / width];
    const uint64_t g = s.gen & 1;
    s.in[cur % width] = v;
    meet(s, simd_members(), [&] { std::memcpy(s.all[g], s.in, sizeof(s.in)); return 0.0f; });
    return s.all[g][lane];
}
} // namespace msl

inline float simd_shuffle_xor(float v, ushort m) { return msl::simd_from(v, (msl::cur % msl::width) ^ m); }
inline float simd_sum(float v) { return msl::simd_op(v, false); }
inline float simd_max(float v) { return msl::simd_op(v, true); }
enum class mem_flags { mem_threadgroup };
inline void threadgroup_barrier(mem_flags) { msl::meet(msl::group, (int) msl::fibers.size(), [] { return 0.0f; }); }
inline int select(int no, int yes, bool c) { return c ? yes : no; }
inline float rsqrt(float x) { return 1.0f / std::sqrt(x); }
inline float clamp(float x, float a, float b) { return std::min(std::max(x, a), b); }
using std::max; using std::min; using std::fabs; using std::rint; using std::exp2; using std::pow; using std::cos; using std::sin; using std::exp;

#define kernel
#define device
#define constant
// `threadgroup` arrays are declared static by the build step (sed), pointers to them are plain pointers.
#define threadgroup
