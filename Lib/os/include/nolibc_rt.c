/* --- The Kairo Project -------------------- Lib/os/include/nolibc_rt.c --- *
 *
 *   What the builtin library and the backend expect of a C library, on a
 *   target whose os layer stands in for one (UEFI, a machine with no OS). The
 *   firmware or machine specific half is uefi_rt.c, legacy_rt.c or virt_rt.c.
 *
 *     memory functions   memcpy, memmove, memset, memcmp, strlen. The backend
 *                        calls them on its own (a struct copy is a memcpy).
 *     heap               malloc and friends over mimalloc (rt/mimalloc.c,
 *                        whose pages come from StaticHeap), the heap Kairo
 *                        code allocates from too (System), with StaticHeap
 *                        itself serving what mimalloc cannot (rt/heap.h).
 *                        16-bit code keeps StaticHeap alone, through the C
 *                        names Lib/builtin/base/static_heap.k defines, and
 *                        the global allocator's default (the weak
 *                        kairo_global_* of rt/global_alloc.h) with it.
 *                        Only with the builtin library
 *                        (__KAIRO_SYSTEM_STATIC_HEAP__): a --freestanding
 *                        program links the rest of this file and has no
 *                        StaticHeap, no mimalloc and no scheduler.
 *     errno              nolibc/errno.h's, per thread.
 *     arguments          the table the start code fills (args.h).
 *     environment        getenv (the environment is empty) and strtol.
 *     exit hooks         atexit and __cxa_atexit register nothing: nothing
 *                        runs after the program.
 *     static guards      __cxa_guard_acquire, release and abort: a
 *                        function-local static is built once, whichever
 *                        thread reaches it first.
 *     faults             os_fault: the message and signal of a CPU fault
 *                        (rt/crash.h's table) to the program's
 *                        @handler(signal), else its @handler(crash) with
 *                        128 + signal, else kairo_rt_signal.
 *
 *   The memory functions, the exit hooks, the static guards and abort are
 *   weak: a program that brings its own (a --freestanding one often does)
 *   keeps them when this object joins the link for kairo_rt_div_zero or
 *   os_fault.
 *
 *   Compiled unoptimized, so no loop below is turned back into the call it
 *   implements.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stddef.h>

#include "rt/crash.h"

#pragma clang optimize off

/* --- memory functions ---------------------------------------------------- */

#include <stdint.h>

/* x86 copies and fills with the string instructions, which current cores
 * run a cache line at a time (ERMS); the others move a word at a time once
 * both pointers are word-aligned. A byte loop would cost a realloc that
 * moves its block one iteration per byte, unoptimized. The operands are
 * named so that 16-bit code gets the address-size prefix: a bare
 * `rep movsb` there moves through SI, DI and CX, and its heap lies above
 * 64 KiB. */
#define OS_W sizeof(uintptr_t)

__attribute__((weak)) void *memcpy(void *dst, const void *src, size_t n) {
#if defined(__i386__) || defined(__x86_64__)
    void *d = dst;
    __asm__ volatile("rep movsb (%1), %%es:(%0)" : "+D"(d), "+S"(src), "+c"(n) : : "memory");
#else
    unsigned char       *d = dst;
    const unsigned char *s = src;
    if ((((uintptr_t)d ^ (uintptr_t)s) & (OS_W - 1)) == 0) {
        while (n && ((uintptr_t)d & (OS_W - 1))) {
            *d++ = *s++;
            --n;
        }
        for (; n >= OS_W; n -= OS_W, d += OS_W, s += OS_W) {
            *(uintptr_t *)d = *(const uintptr_t *)s;
        }
    }
    while (n--) {
        *d++ = *s++;
    }
#endif
    return dst;
}

__attribute__((weak)) void *memmove(void *dst, const void *src, size_t n) {
    unsigned char       *d = dst;
    const unsigned char *s = src;
    if (d <= s || d >= s + n) {
        return memcpy(dst, src, n);
    }
#if defined(__i386__) || defined(__x86_64__)
    /* backwards, from the last byte; DF is clear again before any C runs */
    d += n - 1;
    s += n - 1;
    __asm__ volatile("std\n rep movsb (%1), %%es:(%0)\n cld" : "+D"(d), "+S"(s), "+c"(n) : : "memory");
#else
    if ((((uintptr_t)d ^ (uintptr_t)s) & (OS_W - 1)) == 0) {
        while (n && ((uintptr_t)(d + n) & (OS_W - 1))) {
            --n;
            d[n] = s[n];
        }
        while (n >= OS_W) {
            n -= OS_W;
            *(uintptr_t *)(d + n) = *(const uintptr_t *)(s + n);
        }
    }
    while (n--) {
        d[n] = s[n];
    }
#endif
    return dst;
}

__attribute__((weak)) void *memset(void *dst, int c, size_t n) {
#if defined(__i386__) || defined(__x86_64__)
    void *d = dst;
    __asm__ volatile("rep stosb %%al, %%es:(%0)" : "+D"(d), "+c"(n) : "a"(c) : "memory");
#else
    unsigned char *d = dst;
    uintptr_t      w = (unsigned char)c;
    w |= w << 8;
    w |= w << 16;
#if UINTPTR_MAX > 0xFFFFFFFFu
    w |= w << 32;
#endif
    while (n && ((uintptr_t)d & (OS_W - 1))) {
        *d++ = (unsigned char)c;
        --n;
    }
    for (; n >= OS_W; n -= OS_W, d += OS_W) {
        *(uintptr_t *)d = w;
    }
    while (n--) {
        *d++ = (unsigned char)c;
    }
#endif
    return dst;
}

__attribute__((weak)) int memcmp(const void *a, const void *b, size_t n) {
    const unsigned char *x = a;
    const unsigned char *y = b;
    for (; n--; ++x, ++y) {
        if (*x != *y) {
            return *x < *y ? -1 : 1;
        }
    }
    return 0;
}

__attribute__((weak)) size_t strlen(const char *s) {
    size_t n = 0;
    while (s[n]) {
        ++n;
    }
    return n;
}

/* --- heap ---------------------------------------------------------------- */

#ifdef __KAIRO_SYSTEM_STATIC_HEAP__

#include "rt/heap.h"

#define OS_MALLOC_ALIGN (2 * sizeof(void *))

unsigned char *kairo_static_heap_alloc(size_t size, size_t align);
unsigned char *kairo_static_heap_alloc_zeroed(size_t size, size_t align);
void           kairo_static_heap_free(unsigned char *ptr, size_t size, size_t align);
_Bool          kairo_static_heap_resize(unsigned char *ptr, size_t old_size, size_t new_size, size_t align);
unsigned char *kairo_static_heap_realloc(unsigned char *ptr, size_t old_size, size_t new_size, size_t align);

#if defined(__kairo_env_code16__)
/* 16-bit code: StaticHeap is the heap, and a malloc block carries its size
 * in a header of two words, since free does not get it. Its C names take
 * the heap's lock (static_heap.k), defined here. */
#include "rt/heap_lock.h"

static size_t *os_malloc_head(void *p) { return (size_t *)p - 2; }

static void *os_static_malloc(size_t size, int zeroed) {
    if (size > (size_t)-1 - OS_MALLOC_ALIGN) {
        return 0;
    }
    unsigned char *b = zeroed ? kairo_static_heap_alloc_zeroed(size + OS_MALLOC_ALIGN, OS_MALLOC_ALIGN)
                              : kairo_static_heap_alloc(size + OS_MALLOC_ALIGN, OS_MALLOC_ALIGN);
    if (!b) {
        return 0;
    }
    *(size_t *)b = size;
    return b + OS_MALLOC_ALIGN;
}

static void os_static_free(void *p) {
    kairo_static_heap_free((unsigned char *)os_malloc_head(p), *os_malloc_head(p) + OS_MALLOC_ALIGN, OS_MALLOC_ALIGN);
}

static void *os_static_realloc(void *p, size_t size) {
    if (size > (size_t)-1 - OS_MALLOC_ALIGN) {
        return 0;
    }
    size_t        *h = os_malloc_head(p);
    unsigned char *b = kairo_static_heap_realloc((unsigned char *)h, *h + OS_MALLOC_ALIGN, size + OS_MALLOC_ALIGN, OS_MALLOC_ALIGN);
    if (!b) {
        return 0;
    }
    *(size_t *)b = size;
    return b + OS_MALLOC_ALIGN;
}
#else
/* mimalloc (rt/mimalloc.c): its own malloc is not built here */
void  *mi_malloc(size_t size);
void  *mi_calloc(size_t count, size_t size);
void  *mi_realloc(void *p, size_t size);
void   mi_free(void *p);
size_t mi_usable_size(const void *p);

/* StaticHeap's blocks of the global heap: the locked paths of
 * rt/mimalloc_prim.h, whose header (size and alignment) every such block
 * carries, so one taken here frees through Kairo's heap and the other way
 * round. A machine too small for a mimalloc arena, or an allocation
 * mimalloc failed (rt/heap.h). */
static void *os_static_malloc(size_t size, int zeroed) { return kairo_rt_heap_static_alloc(size, OS_MALLOC_ALIGN, zeroed); }
static void  os_static_free(void *p) { (void)kairo_rt_heap_static_free(p, 0, 0); }
static void *os_static_realloc(void *p, size_t size) { return kairo_rt_heap_static_realloc(p, 0, size, 0); }
#endif

#if !defined(__kairo_env_code16__)
/* a block of StaticHeap's: only possible once one was ever given out */
static int os_is_static(const void *p) { return kairo_rt_heap_mixed && kairo_rt_heap_is_static(p); }
#endif

void *malloc(size_t size) {
#if !defined(__kairo_env_code16__)
    if (!kairo_rt_heap_small) {
        void *p = mi_malloc(size);
        if (p) {
            return p;
        }
    }
#endif
    return os_static_malloc(size, 0);
}

void *calloc(size_t count, size_t size) {
    if (size && count > (size_t)-1 / size) {
        return 0;
    }
#if !defined(__kairo_env_code16__)
    if (!kairo_rt_heap_small) {
        void *p = mi_calloc(count, size);
        if (p) {
            return p;
        }
    }
#endif
    return os_static_malloc(count * size, 1);
}

void free(void *p) {
    if (!p) {
        return;
    }
#if !defined(__kairo_env_code16__)
    if (!os_is_static(p)) {
        mi_free(p);
        return;
    }
#endif
    os_static_free(p);
}

void *realloc(void *p, size_t size) {
    if (!p) {
        return malloc(size);
    }
#if !defined(__kairo_env_code16__)
    if (!os_is_static(p)) {
        void *q = mi_realloc(p, size);
        if (q || size == 0) {
            return q;
        }
        /* mimalloc has no room left: the block moves to StaticHeap */
        size_t old = mi_usable_size(p);
        q          = os_static_malloc(size, 0);
        if (q) {
            memcpy(q, p, old < size ? old : size);
            mi_free(p);
        }
        return q;
    }
#endif
    return os_static_realloc(p, size);
}

#if defined(__kairo_env_code16__)
/* The global allocator's default, as rt/global_alloc.c defines it over
 * mimalloc elsewhere: weak, so a @global_allocator replaces all five. */
__attribute__((weak)) unsigned char *kairo_global_alloc(size_t size, size_t align) {
    return kairo_static_heap_alloc(size, align);
}
__attribute__((weak)) unsigned char *kairo_global_alloc_zeroed(size_t size, size_t align) {
    return kairo_static_heap_alloc_zeroed(size, align);
}
__attribute__((weak)) void kairo_global_free(unsigned char *ptr, size_t size, size_t align) {
    kairo_static_heap_free(ptr, size, align);
}
__attribute__((weak)) _Bool kairo_global_resize(unsigned char *ptr, size_t old_size, size_t new_size, size_t align) {
    return kairo_static_heap_resize(ptr, old_size, new_size, align);
}
__attribute__((weak)) unsigned char *kairo_global_realloc(unsigned char *ptr, size_t old_size, size_t new_size, size_t align) {
    return kairo_static_heap_realloc(ptr, old_size, new_size, align);
}
#endif

/* --- errno --------------------------------------------------------------- */

/* nolibc/errno.h's errno: one per thread where threads exist */
#if defined(__kairo_env_code16__) && !defined(__KAIRO_SYSTEM_STATIC_HEAP__)
static int os_errno;
#else
static __thread int os_errno;
#endif
int *os_errno_location(void) { return &os_errno; }

/* --- environment and number parsing -------------------------------------- */

/* The environment of a program with no OS is empty. */
char *getenv(const char *name) {
    (void)name;
    return 0;
}

/* C17 7.22.1.4: optional space and sign, a 0x prefix for base 16 or 0, a
 * leading 0 meaning octal for base 0; ERANGE and LONG_MIN or LONG_MAX on
 * overflow; *end at the first unused character, or at s when no digit was
 * read. */
long strtol(const char *s, char **end, int base) {
    const char *p = s;
    while (*p == ' ' || (*p >= '\t' && *p <= '\r')) {
        ++p;
    }
    int neg = 0;
    if (*p == '+' || *p == '-') {
        neg = *p == '-';
        ++p;
    }
    if ((base == 0 || base == 16) && p[0] == '0' && (p[1] == 'x' || p[1] == 'X')
        && ((p[2] >= '0' && p[2] <= '9') || ((p[2] | 0x20) >= 'a' && (p[2] | 0x20) <= 'f'))) {
        p += 2;
        base = 16;
    } else if (base == 0) {
        base = *p == '0' ? 8 : 10;
    }
    if (base < 2 || base > 36) {
        if (end) {
            *end = (char *)s;
        }
        *os_errno_location() = 22; /* EINVAL */
        return 0;
    }
    unsigned long limit = (unsigned long)__LONG_MAX__ + (neg ? 1u : 0u); /* |LONG_MIN| or LONG_MAX */
    unsigned long v     = 0;
    int           any = 0, over = 0;
    for (;; ++p) {
        int d;
        if (*p >= '0' && *p <= '9') {
            d = *p - '0';
        } else if ((*p | 0x20) >= 'a' && (*p | 0x20) <= 'z') {
            d = (*p | 0x20) - 'a' + 10;
        } else {
            break;
        }
        if (d >= base) {
            break;
        }
        any = 1;
        if (over || v > (limit - (unsigned long)d) / (unsigned long)base) {
            over = 1;
        } else {
            v = v * (unsigned long)base + (unsigned long)d;
        }
    }
    if (end) {
        *end = (char *)(any ? p : s);
    }
    if (over) {
        *os_errno_location() = 34; /* ERANGE */
        return neg ? -__LONG_MAX__ - 1L : __LONG_MAX__;
    }
    return neg ? (long)(0 - v) : (long)v;
}

#endif /* __KAIRO_SYSTEM_STATIC_HEAP__ */

/* --- exit hooks ---------------------------------------------------------- */

/* A static destructor's registration. Nothing runs after the program: the
 * firmware reclaims a UEFI image, and a machine with no OS halts. */
__attribute__((weak)) int atexit(void (*fn)(void)) {
    (void)fn;
    return 0;
}

/* The Itanium ABI's form of the same registration, on the ELF targets. */
__attribute__((weak)) int __cxa_atexit(void (*fn)(void *), void *arg, void *dso) {
    (void)fn;
    (void)arg;
    (void)dso;
    return 0;
}
__attribute__((weak)) void *__dso_handle = &__dso_handle;

/* --- crash --------------------------------------------------------------- */

/* Who reports the crash: 0, or the address of the reporting thread's errno
 * (one per thread). Every crash path enters through kairo_rt_crash_enter
 * (rt/crash.h) before anything else runs, the program's @handler(crash) or
 * @handler(signal) included (the builtin's crash intrinsics call it first):
 * it masks interrupts, so the scheduler's timer cannot switch to another
 * thread in the middle, then takes the word. A thread that finds another
 * owner halts for good, silently, or parks in the scheduler where the
 * owner finishes on its core (os_thread_crash_park), so exactly one
 * handler runs and one report is written, and the owner's handler may
 * still yield or wait. The owner comes back as one path crashes through another (the
 * builtin, a handler's own crash!, the runtime); a fifth entry is a fault
 * inside the crash path, and it halts rather than loops. */
static uintptr_t os_crash_owner;
static int       os_crash_depth;

/* Whether this runtime's thread register is set (os_thread_boot to
 * os_thread_boot_undo). Before and after, a thread-local is read through
 * the firmware's or the loader's register, which may point anywhere, so
 * the crash gate names its owner without one: only the boot thread runs
 * then. */
int os_tls_live;

/* The scheduler (thread_rt.c) is there with the whole os runtime: not in
 * a --freestanding build, which runs one thread. */
#if defined(__KAIRO_SYSTEM_STATIC_HEAP__)
#define OS_CRASH_THREADS 1
int  os_thread_crash_park(void); /* returns only when it cannot park */
void os_thread_crash_stop(void); /* the owner stops the other cores */
void kairo_rt_heap_crash_keep(void); /* rt/heap_lock.h: the heap's lock */
#endif

/* The core stops for good: interrupts masked, then halted (a wake-up just
 * halts again). The one halt of the os runtime (thread_rt.c, uefi_rt.c). */
__attribute__((noreturn)) void os_halt(void) {
#if defined(__aarch64__)
    __asm__ volatile("msr daifset, #2" ::: "memory");
#elif defined(__riscv)
    __asm__ volatile("csrci sstatus, 2" ::: "memory");
#elif defined(__loongarch__)
    register uintptr_t m __asm__("$t0") = 4; /* CRMD.IE */
    uintptr_t          v                = 0;
    __asm__ volatile("csrxchg %0, %1, 0x0" : "+r"(v) : "r"(m) : "memory");
#endif
    for (;;) {
#if defined(__i386__) || defined(__x86_64__)
        __asm__ volatile("cli; hlt" ::: "memory");
#elif defined(__aarch64__) || defined(__riscv)
        __asm__ volatile("wfi" ::: "memory");
#elif defined(__loongarch__)
        __asm__ volatile("idle 0" ::: "memory");
#else
        __builtin_trap();
#endif
    }
}

/* The name of the calling thread for the crash gate and the static guards. */
static uintptr_t os_crash_me(void) {
#if defined(OS_CRASH_THREADS)
    return __atomic_load_n(&os_tls_live, __ATOMIC_ACQUIRE) ? (uintptr_t)&os_errno : 1;
#else
    return 1;
#endif
}

/* Whether the calling thread owns the crash. Its output never waits on a
 * lock: a thread that holds one may be parked for good (kernels bust their
 * console locks in a panic the same way), so its partial output may
 * interleave with the report. */
int os_crash_mine(void) { return __atomic_load_n(&os_crash_owner, __ATOMIC_ACQUIRE) == os_crash_me(); }

/* Whether any thread owns a crash. */
int os_crash_active(void) { return __atomic_load_n(&os_crash_owner, __ATOMIC_ACQUIRE) != 0; }

void kairo_rt_crash_enter(void) {
#if defined(__i386__) || defined(__x86_64__)
    __asm__ volatile("cli" ::: "memory");
#elif defined(__aarch64__)
    __asm__ volatile("msr daifset, #2" ::: "memory");
#elif defined(__riscv)
    __asm__ volatile("csrci sstatus, 2" ::: "memory");
#elif defined(__loongarch__)
    register uintptr_t m __asm__("$t0") = 4; /* CRMD.IE */
    uintptr_t          v                = 0;
    __asm__ volatile("csrxchg %0, %1, 0x0" : "+r"(v) : "r"(m) : "memory");
#endif
    uintptr_t me = os_crash_me(), none = 0;
    if (!__atomic_compare_exchange_n(&os_crash_owner, &none, me, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)
        && none != me) {
#if defined(OS_CRASH_THREADS)
        os_thread_crash_park();
#endif
        os_halt();
    }
#if defined(OS_CRASH_THREADS)
    if (none == 0) {
        kairo_rt_heap_crash_keep();
        os_thread_crash_stop();
    }
#endif
    if (++os_crash_depth > 4) {
        os_halt();
    }
}

/* --- the program's arguments ---------------------------------------------- */

#include "args.h"

struct os_args os_args_table;

/* argument 0 alone, for a start that filled nothing */
static char  os_args_empty[1];
static char *os_args_alone[2] = {os_args_empty, 0};

int os_args_count(void) { return os_args_table.count ? os_args_table.count : 1; }

char **os_args_vector(void) { return os_args_table.count ? os_args_table.argv : os_args_alone; }

/* --- function-local statics ---------------------------------------------- */

/* The Itanium ABI's one-time guard, 64 bits on every target of this file.
 * The caller tests byte 0, set once the object is built, before it calls in
 * here; the second word names the thread that is building it, 0 for none.
 * The others wait for byte 0, yielding where there is a scheduler. */
#if defined(OS_CRASH_THREADS)
void os_thread_yield(void);
#endif

__attribute__((weak)) int __cxa_guard_acquire(uint64_t *g) {
    uint32_t *owner = (uint32_t *)g + 1;
    uint32_t  me    = (uint32_t)os_crash_me() | 1; /* never 0: errno is aligned */
    while (!__atomic_load_n((unsigned char *)g, __ATOMIC_ACQUIRE)) {
        uint32_t none = 0;
        if (__atomic_compare_exchange_n(owner, &none, me, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
            return 1;
        }
#if defined(OS_CRASH_THREADS)
        /* without the scheduler a core has no name of its own */
        if (none == me) {
            static const char msg[] = "kairo: recursive initialization of a static";
            kairo_rt_crash((const unsigned char *)msg, sizeof msg - 1);
        }
        os_thread_yield();
#endif
    }
    return 0;
}

__attribute__((weak)) void __cxa_guard_release(uint64_t *g) {
    __atomic_store_n((unsigned char *)g, 1, __ATOMIC_RELEASE);
}

__attribute__((weak)) void __cxa_guard_abort(uint64_t *g) {
    __atomic_store_n((uint32_t *)g + 1, 0, __ATOMIC_RELEASE);
}

__attribute__((noreturn, cold)) void kairo_rt_div_zero(void) {
    static const char msg[] = "kairo: division by zero";
    kairo_rt_crash((const unsigned char *)msg, sizeof msg - 1);
}

__attribute__((weak, noreturn)) void abort(void) {
    static const char msg[] = "kairo: abort";
    kairo_rt_crash((const unsigned char *)msg, sizeof msg - 1);
}

/* --- faults -------------------------------------------------------------- */

/* The program's handlers, under the C names the compiler gives them; the
 * driver defines the macros for the runtime's sources of a program that has
 * one. */
#ifdef KAIRO_RT_SIGNAL_HANDLER
__attribute__((noreturn)) void kairo_signal_handler(const unsigned char *msg, size_t len, int sig);
#endif
#ifdef KAIRO_RT_CRASH_HANDLER
__attribute__((noreturn)) void kairo_crash_handler(const unsigned char *msg, size_t len, int code);
#endif

__attribute__((noreturn)) void os_fault(const unsigned char *msg, size_t len, int sig) {
    kairo_rt_crash_enter();
#if defined(KAIRO_RT_SIGNAL_HANDLER)
    kairo_signal_handler(msg, len, sig);
#elif defined(KAIRO_RT_CRASH_HANDLER)
    kairo_crash_handler(msg, len, 128 + sig);
#else
    kairo_rt_signal(msg, len, sig);
#endif
}
