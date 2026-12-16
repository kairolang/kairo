/* --- The Kairo Project ------------- Lib/os/include/start_hosted.cc --- *
 *
 *   The argument record of a hosted program (start_record.hh). The compiler
 *   links it into every program it links with the Kairo runtime, and its
 *   object goes first, so the init function below runs before every global
 *   initializer: on ELF by its priority, 101, ahead of the libraries' 102 to
 *   400 and the program's 401 and up; on Mach-O, which runs initializers in
 *   link order, by its place.
 *
 *   A wrapper around main would be too late: every initializer runs before
 *   main, and a global's initializer may read the arguments.
 *
 *   What each C library hands an init function:
 *     - macOS (dyld): argc, argv, envp and apple;
 *     - glibc and FreeBSD: argc, argv and envp, linked statically or not;
 *     - musl and NetBSD: nothing. By then environ is envp as the kernel
 *       laid it out on the initial stack (argc, argv[0..argc-1], a null,
 *       envp; the psABI's process initialization), so argv is found by
 *       walking down from environ to the slot that holds its own distance.
 *       A static link, which is every musl link Kairo makes, runs nothing
 *       before this that could move environ. Anything that did moved it off
 *       the stack, and the walk then records nothing rather than read
 *       memory that is not the stack.
 *   The same init function raises the main thread's stack limit to the
 *   toolchain's fixed stack size (__KAIRO_STACK_SIZE__, bytes), on the
 *   systems where the kernel sizes the main stack from RLIMIT_STACK: the
 *   soft limit goes up to the size, or to the hard limit when that is
 *   lower, and is never lowered. A raise the system refuses is silent: the
 *   stack is then what the system gave. The kernel grows the running main
 *   thread's stack against the limit at each fault, so no restart is needed.
 *
 *   Windows and WASI record nothing: their arguments are read from the OS
 *   when asked for.
 *
 *   The file also holds the stack-limit hook of runtime arrays,
 *   __kairo_stack_query, on Linux, macOS and Windows. The runtime's
 *   rt/stack_limit.c carries a weak one that answers "unknown", which sends
 *   every runtime array to the heap. This one is weak too and wins because
 *   this object is the link's first and stack_limit's links lazily, after it;
 *   a program's own strong definition still wins over both. It reports the lowest address the calling thread's stack can
 *   reach. The compiler's side caps that at the stack budget, adds its
 *   margin and keeps the answer in a thread-local slot, so it asks once per
 *   thread and nothing is cached here. Images with no OS do not link this
 *   file and keep the weak default and the linker script's floor.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#include "start_record.hh"

#if defined(__ELF__) || defined(__APPLE__)

// The driver defines the value for every file it builds; this is the value
// when a file is built without it.
#ifndef __KAIRO_STACK_SIZE__
#define __KAIRO_STACK_SIZE__ 8388608
#endif

// <sys/resource.h> is not available to this file (it builds with no libc
// headers): RLIMIT_STACK is 3 on every system below, and rlim_t is 64 bits
// everywhere but 32-bit glibc, where it is unsigned long.
#if defined(__GLIBC__)
typedef unsigned long os_rlim_t;
#else
typedef unsigned long long os_rlim_t;
#endif

struct os_rlimit {
    os_rlim_t cur, max;
};

extern "C" int getrlimit(int, os_rlimit *) noexcept;
extern "C" int setrlimit(int, const os_rlimit *) noexcept;

static void os_raise_stack_limit() {
    os_rlimit l;
    if (getrlimit(3, &l) != 0) {
        return;
    }

    os_rlim_t want = (os_rlim_t)(__KAIRO_STACK_SIZE__);
    if (want > l.max) {
        want = l.max;
    }

    if (want > l.cur) {
        l.cur = want;
        setrlimit(3, &l);
    }
}

#endif

#if defined(__APPLE__)

__attribute__((constructor(101), used)) static void os_start_hosted(int argc, char **argv, char **envp,
                                                                    char **apple) {
    os_raise_stack_limit();
    os::start_record(argc, argv, envp, apple);
}

#elif defined(__ELF__) && (defined(__GLIBC__) || defined(__FreeBSD__))

__attribute__((constructor(101), used)) static void os_start_hosted(int argc, char **argv, char **envp) {
    os_raise_stack_limit();
    os::start_record(argc, argv, envp, nullptr);
}

#elif defined(__ELF__) && (defined(__linux__) || defined(__NetBSD__))

extern "C" char **environ;

__attribute__((constructor(101), used)) static void os_start_hosted() {
    os_raise_stack_limit();
    char **envp = environ;
    // The initial stack lies above this frame; a moved environ (heap) does
    // not, and argv[argc] is the null just below envp.
    uintptr_t floor = (uintptr_t)__builtin_frame_address(0);
    if (envp == nullptr || (uintptr_t)envp <= floor || envp[-1] != nullptr) {
        return;
    }

    // argv[i] are pointers into the strings above the arrays, never a small
    // count, so the first slot equal to its distance k is argc.
    for (uintptr_t k = 0;; ++k) {
        char **at = envp - 2 - k;
        if ((uintptr_t)at <= floor) {
            return;
        }

        if ((uintptr_t)*at == k) {
            os::start_record((int)k, at + 1, envp, nullptr);
            return;
        }
    }
}

#endif

// The stack-limit hook (see the top of the file). false: not known, every
// runtime array of the thread takes the heap.
#if defined(__linux__) || defined(__APPLE__) || defined(_WIN32)
typedef __SIZE_TYPE__ os_size_t;
#endif

#if defined(__linux__)

// Larger and more aligned than any C library's pthread_attr_t: the type is
// opaque here, and pthread_getattr_np writes only its own size.
union os_pthread_attr {
    unsigned char bytes[128];
    long double align;
};

// pthread_t is unsigned long on glibc and a pointer on musl: both are one
// integer register wide.
extern "C" uintptr_t pthread_self() noexcept;
extern "C" int pthread_getattr_np(uintptr_t, os_pthread_attr *) noexcept;
extern "C" int pthread_attr_getstack(const os_pthread_attr *, void **, os_size_t *) noexcept;
extern "C" int pthread_attr_destroy(os_pthread_attr *) noexcept;
#if !defined(__GLIBC__)
extern "C" int getpid() noexcept;
extern "C" int gettid() noexcept;
#endif

extern "C" __attribute__((weak)) bool __kairo_stack_query(uintptr_t *low) noexcept {
    os_pthread_attr a;
    void *addr    = nullptr;
    os_size_t len = 0;
    if (pthread_getattr_np(pthread_self(), &a) != 0) {
        return false; // glibc's main thread needs /proc/self/maps
    }

    int got = pthread_attr_getstack(&a, &addr, &len);
    pthread_attr_destroy(&a);
    if (got != 0 || addr == nullptr) {
        return false;
    }

    uintptr_t lo = (uintptr_t)addr;
#if !defined(__GLIBC__)
    // musl's answer for the main thread is only the part mapped so far; the
    // stack grows from its top down to the soft limit. With no limit the
    // kernel grants at least the toolchain's size.
    if (getpid() == gettid()) {
        uintptr_t top = lo + len;
        os_rlimit l;
        if (getrlimit(3, &l) != 0) {
            return false;
        }

        os_rlim_t span = l.cur == (os_rlim_t)-1 ? (os_rlim_t)(__KAIRO_STACK_SIZE__) : l.cur;
        lo             = span < top ? top - (uintptr_t)span : 0;
    }
#endif
    *low = lo;
    return true;
}

#elif defined(__APPLE__)

extern "C" void *pthread_self() noexcept;
extern "C" void *pthread_get_stackaddr_np(void *) noexcept;
extern "C" os_size_t pthread_get_stacksize_np(void *) noexcept;

// The address libpthread gives is the stack's top; the main thread's size
// follows RLIMIT_STACK, raised above.
extern "C" __attribute__((weak)) bool __kairo_stack_query(uintptr_t *low) noexcept {
    void *t       = pthread_self();
    uintptr_t top = (uintptr_t)pthread_get_stackaddr_np(t);
    os_size_t len = pthread_get_stacksize_np(t);
    if (top == 0 || len == 0 || len > top) {
        return false;
    }

    *low = top - len;
    return true;
}

#elif defined(_WIN32)

// rt/stack_limit.c carries the weak default too:
// lld-link keeps the first of two weak definitions in MinGW mode, and with
// -lld-allow-duplicate-weak, which the toolchain passes, for MSVC.
extern "C" __declspec(dllimport) void __stdcall GetCurrentThreadStackLimits(uintptr_t *, uintptr_t *) noexcept;
extern "C" __declspec(dllimport) int __stdcall SetThreadStackGuarantee(unsigned long *) noexcept;

// The limits are the whole reservation (the image's for the main thread,
// CreateThread's for the others). Its lowest page never commits and the
// guard page sits above it; an overflow is raised there, with the stack
// guarantee kept for the handler, so the usable stack starts above all of
// them.
extern "C" __attribute__((weak)) bool __kairo_stack_query(uintptr_t *low) noexcept {
    uintptr_t lo = 0, hi = 0;
    GetCurrentThreadStackLimits(&lo, &hi);
    unsigned long keep = 0;
    SetThreadStackGuarantee(&keep); // 0 asks, changes nothing
    uintptr_t floor = lo + keep + 2 * 4096;
    if (lo == 0 || floor >= hi) {
        return false;
    }

    *low = floor;
    return true;
}

#endif
