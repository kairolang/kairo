/* --- The Kairo Project -------------------- Lib/os/include/nolibc_rt.c --- *
 *
 *   What the builtin library and the backend expect of a C library, on a
 *   target whose os layer stands in for one (UEFI, x86 with no OS). The
 *   firmware or machine specific half is uefi_rt.c or legacy_rt.c.
 *
 *     memory functions   memcpy, memmove, memset, memcmp, strlen. The backend
 *                        calls them on its own (a struct copy is a memcpy).
 *     heap               malloc and friends, and the global allocator's
 *                        default (the weak kairo_global_* of
 *                        rt/global_alloc.h), over StaticHeap through the C
 *                        names Lib/builtin/base/static_heap.k defines. Kairo
 *                        code allocates from the same heap (System). A
 *                        malloc block carries its size in a header of two
 *                        words, since free does not get it. Only with the
 *                        builtin library (__KAIRO_SYSTEM_STATIC_HEAP__): a
 *                        --freestanding program links the rest of this file
 *                        and has no StaticHeap.
 *     exit hooks         atexit and __cxa_atexit register nothing: nothing
 *                        runs after the program.
 *     faults             os_fault: the message and signal of a CPU fault
 *                        (rt/crash.h's table) to the program's
 *                        @signal_handler, else its @crash_handler with
 *                        128 + signal, else kairo_rt_signal.
 *
 *   The memory functions, the exit hooks and abort are weak: a program that
 *   brings its own (a --freestanding one often does) keeps them when this
 *   object joins the link for kairo_rt_div_zero or os_fault.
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

__attribute__((weak)) void *memcpy(void *dst, const void *src, size_t n) {
    unsigned char       *d = dst;
    const unsigned char *s = src;
    while (n--) {
        *d++ = *s++;
    }
    return dst;
}

__attribute__((weak)) void *memmove(void *dst, const void *src, size_t n) {
    unsigned char       *d = dst;
    const unsigned char *s = src;
    if (d < s) {
        while (n--) {
            *d++ = *s++;
        }
    } else {
        while (n--) {
            d[n] = s[n];
        }
    }
    return dst;
}

__attribute__((weak)) void *memset(void *dst, int c, size_t n) {
    unsigned char *d = dst;
    while (n--) {
        *d++ = (unsigned char)c;
    }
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

/* StaticHeap, by the C names static_heap.k gives its functions */
unsigned char *kairo_static_heap_alloc(size_t size, size_t align);
unsigned char *kairo_static_heap_alloc_zeroed(size_t size, size_t align);
void           kairo_static_heap_free(unsigned char *ptr, size_t size, size_t align);
_Bool          kairo_static_heap_resize(unsigned char *ptr, size_t old_size, size_t new_size, size_t align);
unsigned char *kairo_static_heap_realloc(unsigned char *ptr, size_t old_size, size_t new_size, size_t align);

/* what malloc promises, and the header in front of its block */
#define OS_MALLOC_ALIGN (2 * sizeof(void *))

static size_t *os_malloc_head(void *p) { return (size_t *)p - 2; }

static void *os_malloc(size_t size, int zeroed) {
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

void *malloc(size_t size) { return os_malloc(size, 0); }

void *calloc(size_t count, size_t size) {
    if (size && count > (size_t)-1 / size) {
        return 0;
    }
    return os_malloc(count * size, 1);
}

void free(void *p) {
    if (p) {
        kairo_static_heap_free((unsigned char *)os_malloc_head(p), *os_malloc_head(p) + OS_MALLOC_ALIGN, OS_MALLOC_ALIGN);
    }
}

void *realloc(void *p, size_t size) {
    if (!p) {
        return os_malloc(size, 0);
    }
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

/* The global allocator's default, as rt/global_alloc.c defines it for a
 * hosted target: weak, so a @set_global_allocator replaces all five. */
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
#if defined(KAIRO_RT_SIGNAL_HANDLER)
    kairo_signal_handler(msg, len, sig);
#elif defined(KAIRO_RT_CRASH_HANDLER)
    kairo_crash_handler(msg, len, 128 + sig);
#else
    kairo_rt_signal(msg, len, sig);
#endif
}
