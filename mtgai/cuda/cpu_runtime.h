// Runs CUDA kernels written for this repository as ordinary C++ on the CPU.
//
// Force-included ahead of a kernel source. CUDA keywords become plain C++,
// and each GPU thread of a block runs as a fiber on one OS thread.
// A fiber runs until it finishes or reaches __syncwarp, __ballot_sync or
// __syncthreads; when every live thread of its warp (or block) is waiting,
// the scheduler computes the ballot and resumes them. Blocks run one after
// another, so __shared__ storage is simply static. Results are the same as
// on the GPU for kernels that synchronize only through these calls.
#pragma once

#include <climits>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <sys/mman.h>
#include <ucontext.h>

#define __device__
#define __host__
#define __global__
#define __forceinline__ inline
#define __constant__
#define __shared__ static
#define __launch_bounds__(...)

struct mtg_dim3 {
    unsigned int x = 0, y = 0, z = 0;
};

static mtg_dim3 threadIdx, blockIdx, blockDim, gridDim;

inline int min(int a, int b) {
    return a < b ? a : b;
}
inline int max(int a, int b) {
    return a > b ? a : b;
}
inline long long min(long long a, long long b) {
    return a < b ? a : b;
}
inline long long max(long long a, long long b) {
    return a > b ? a : b;
}
inline unsigned int min(unsigned int a, unsigned int b) {
    return a < b ? a : b;
}
inline unsigned int max(unsigned int a, unsigned int b) {
    return a > b ? a : b;
}
inline int __popc(unsigned int v) {
    return __builtin_popcount(v);
}
inline int __ffs(int v) {
    return __builtin_ffs(v);
}

namespace mtg_cpu {

enum State { RUNNABLE, WAITING, DONE };
enum Wait { WARP, BALLOT, BLOCK };
constexpr int WARP_SIZE = 32;
constexpr size_t STACK_BYTES = size_t(8) << 20;
constexpr size_t GUARD_BYTES = 4096;

// Switching stacks is the hot path: glibc's swapcontext makes a system call
// on every switch to save the signal mask. On x86-64 a few instructions
// save the callee-saved registers and the floating-point control words.
#if defined(__x86_64__)
extern "C" void mtg_cpu_switch(void **from, void *to);
asm(R"(
    .text
    .p2align 4
    .type mtg_cpu_switch, @function
mtg_cpu_switch:
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8, %rsp
    stmxcsr (%rsp)
    fnstcw 4(%rsp)
    movq %rsp, (%rdi)
    movq %rsi, %rsp
    ldmxcsr (%rsp)
    fldcw 4(%rsp)
    addq $8, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    ret
    .size mtg_cpu_switch, .-mtg_cpu_switch
)");
#endif

struct Fiber {
    void *sp = nullptr;
#if !defined(__x86_64__)
    ucontext_t context;
#endif
    char *stack = nullptr;
    State state = DONE;
    Wait wait = WARP;
    int predicate = 0;
    void *site = nullptr;
    unsigned int result = 0;
};

static Fiber *fibers = nullptr;
static int fiber_capacity = 0;
static int current = 0;
static void (*entry)(void **) = nullptr;
static void **arguments = nullptr;
static char failure[512];
#if defined(__x86_64__)
static void *scheduler_sp = nullptr;
#else
static ucontext_t scheduler;
#endif

static void to_scheduler() {
#if defined(__x86_64__)
    mtg_cpu_switch(&fibers[current].sp, scheduler_sp);
#else
    swapcontext(&fibers[current].context, &scheduler);
#endif
}

static void to_fiber(int t) {
    current = t;
    threadIdx.x = t;
#if defined(__x86_64__)
    mtg_cpu_switch(&scheduler_sp, fibers[t].sp);
#else
    swapcontext(&scheduler, &fibers[t].context);
#endif
}

static void run_fiber() {
    entry(arguments);
    fibers[current].state = DONE;
    to_scheduler();
    abort(); // A finished fiber is never resumed.
}

// Make a fiber start at run_fiber the next time it is switched to.
static void start(Fiber &fiber) {
#if defined(__x86_64__)
    uintptr_t top = (reinterpret_cast<uintptr_t>(fiber.stack) + STACK_BYTES) & ~uintptr_t(15);
    void **frame = reinterpret_cast<void **>(top);
    *--frame = nullptr; // Alignment, as if run_fiber had been called.
    *--frame = reinterpret_cast<void *>(&run_fiber);
    for (int reg = 0; reg < 6; ++reg) {
        *--frame = nullptr;
    }
    *--frame = nullptr;
    uint32_t *control = reinterpret_cast<uint32_t *>(frame);
    control[0] = 0x1F80; // Default MXCSR.
    control[1] = 0x037F; // Default x87 control word.
    fiber.sp = frame;
#else
    getcontext(&fiber.context);
    fiber.context.uc_stack.ss_sp = fiber.stack + GUARD_BYTES;
    fiber.context.uc_stack.ss_size = STACK_BYTES - GUARD_BYTES;
    fiber.context.uc_link = &scheduler;
    makecontext(&fiber.context, run_fiber, 0);
#endif
    fiber.state = RUNNABLE;
    fiber.result = 0;
}

static unsigned int wait(Wait kind, int predicate, void *site) {
    Fiber &fiber = fibers[current];
    fiber.state = WAITING;
    fiber.wait = kind;
    fiber.predicate = predicate;
    fiber.site = site;
    to_scheduler();
    return fiber.result;
}

static bool reserve(int threads) {
    if (threads <= fiber_capacity) {
        return true;
    }
    Fiber *grown = new Fiber[threads];
    for (int t = 0; t < fiber_capacity; ++t) {
        grown[t].stack = fibers[t].stack;
    }
    delete[] fibers;
    fibers = grown;
    for (int t = fiber_capacity; t < threads; ++t) {
        void *stack = mmap(nullptr, STACK_BYTES, PROT_READ | PROT_WRITE,
            MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE | MAP_STACK, -1, 0);
        if (stack == MAP_FAILED) {
            return false;
        }
        // A guard page at the low end turns a stack overflow into a crash.
        mprotect(stack, GUARD_BYTES, PROT_NONE);
        fibers[t].stack = static_cast<char *>(stack);
    }
    fiber_capacity = threads;
    return true;
}

// Resume every runnable fiber until it waits or finishes.
//
// Lanes run from the highest index down. Kernels written for lockstep warps
// often have every lane read shared state and then lane 0 write it before
// the next synchronization; running lane 0 last keeps the others reading
// the values they would have read on the GPU.
static void run_until_quiet(int threads) {
    for (int t = threads - 1; t >= 0; --t) {
        if (fibers[t].state == RUNNABLE) {
            to_fiber(t);
        }
    }
}

// Release warps whose live lanes all wait at a warp operation, else a block
// whose live threads all wait at __syncthreads. Returns false on deadlock.
static bool divergent = false;

static bool release(int threads, bool &finished) {
    finished = true;
    bool released = false;
    for (int base = 0; base < threads; base += WARP_SIZE) {
        int end = base + WARP_SIZE < threads ? base + WARP_SIZE : threads;
        bool live = false, ready = true, ballot = false, warp = false;
        void *site = nullptr;
        unsigned int mask = 0;
        for (int t = base; t < end; ++t) {
            if (fibers[t].state == DONE) {
                continue;
            }
            live = true;
            finished = false;
            if (fibers[t].wait == BLOCK) {
                ready = false;
            } else if (fibers[t].wait == BALLOT) {
                if (ballot && fibers[t].site != site) {
                    divergent = true;
                }
                ballot = true;
                site = fibers[t].site;
                mask |= fibers[t].predicate ? 1U << (t - base) : 0U;
            } else {
                warp = true;
            }
        }
        // Every live lane must reach the same vote; anything else would
        // give a vote the GPU never computes.
        if (live && ready && ballot && warp) {
            divergent = true;
        }
        if (divergent) {
            return false;
        }
        if (live && ready) {
            for (int t = base; t < end; ++t) {
                if (fibers[t].state == WAITING) {
                    fibers[t].result = mask;
                    fibers[t].state = RUNNABLE;
                }
            }
            released = true;
        }
    }
    if (finished || released) {
        return true;
    }
    for (int t = 0; t < threads; ++t) {
        if (fibers[t].state == WAITING && fibers[t].wait != BLOCK) {
            return false;
        }
    }
    for (int t = 0; t < threads; ++t) {
        if (fibers[t].state == WAITING) {
            fibers[t].state = RUNNABLE;
        }
    }
    return true;
}

} // namespace mtg_cpu

// Each expansion has its own static variable, so its address names the call site.
#define mtg_cpu_site() ([]() -> void * { static char here; return &here; }())

#define __syncwarp(...) mtg_cpu::wait(mtg_cpu::WARP, 0, nullptr)
#define __ballot_sync(mask, predicate) \
    mtg_cpu::wait(mtg_cpu::BALLOT, (predicate) != 0, mtg_cpu_site())
#define __syncthreads() mtg_cpu::wait(mtg_cpu::BLOCK, 0, nullptr)

// Launch a kernel over blocks * threads, as cuLaunchKernel would. Returns
// zero, or nonzero with a message in mtg_cpu_error().
extern "C" int mtg_cpu_launch(
    void (*kernel)(void **), void **kernel_arguments, int blocks, int threads) {
    using namespace mtg_cpu;
    if (threads < 1 || blocks < 0 || !reserve(threads)) {
        snprintf(failure, sizeof failure, "Cannot run %d threads per block", threads);
        return 1;
    }
    entry = kernel;
    arguments = kernel_arguments;
    blockDim = {unsigned(threads), 1, 1};
    gridDim = {unsigned(blocks), 1, 1};
    for (int block = 0; block < blocks; ++block) {
        blockIdx = {unsigned(block), 0, 0};
        for (int t = 0; t < threads; ++t) {
            start(fibers[t]);
        }
        for (;;) {
            run_until_quiet(threads);
            bool finished = false;
            if (!release(threads, finished)) {
                snprintf(failure, sizeof failure,
                    divergent ? "Lanes of a warp in block %d reached different votes"
                              : "Threads of block %d wait at different synchronization points",
                    block);
                divergent = false;
                return 2;
            }
            if (finished) {
                break;
            }
        }
    }
    return 0;
}

extern "C" const char *mtg_cpu_error() {
    return mtg_cpu::failure;
}
