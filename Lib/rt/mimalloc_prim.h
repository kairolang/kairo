/* --- The Kairo Project ------------------------- Lib/rt/mimalloc_prim.h --- */
/*
 *   mimalloc's primitives on a target with no OS (UEFI, x86 with no OS),
 *   included by rt/mimalloc.c in place of mimalloc's src/prim/prim.c. A
 *   header, not a .c, so the driver compiles it only through that file.
 *
 *   Memory comes from StaticHeap (Lib/builtin/base/static_heap.k), the
 *   heap of the os layer's start code: its static buffer, the firmware's
 *   pages through its grow hook, the boot loader's memory map. StaticHeap
 *   is single-threaded, so every call into it here holds one mutex
 *   (nolibc/pthread.h, which blocks in the os layer's scheduler), which a
 *   crash's owner keeps (kairo_rt_heap_crash_keep). Nothing
 *   else reaches it once threads run: the C heap and sys's page stand-in go
 *   through mimalloc.
 *
 *   The machine maps nothing lazily, so reserving is allocating and every
 *   page is committed: no overcommit, no partial free, no virtual reserve,
 *   and commit, decommit, reset and protect have nothing to do. A block is
 *   given back whole, with the size it was taken with.
 *
 *   A machine too small for an arena (32 MiB, 8 MiB on 32-bit: a bare
 *   image with only StaticHeap's 64 KiB buffer, or a few MiB of memory)
 *   still allocates: when mimalloc's first arena cannot be had, StaticHeap
 *   serves the global heap itself from then on, and any allocation
 *   mimalloc fails falls back to it too. mimalloc's page map says which
 *   heap a block came from, so a free goes back to it.
 *
 *   Modelled on mimalloc's src/prim/wasi/prim.c (Copyright (c) 2018-2023,
 *   Microsoft Research, Daan Leijen; MIT, see rt/mimalloc.c), the other
 *   target whose memory only a single growing source provides.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 */

#include "mimalloc.h"
#include "mimalloc/internal.h"
#include "mimalloc/prim.h"

#include <pthread.h>

unsigned char *kairo_static_heap_alloc(size_t size, size_t align);
void           kairo_static_heap_free(unsigned char *ptr, size_t size, size_t align);
void           os_rt_say(const unsigned char *msg, size_t len);
void           os_thread_yield(void);
uint64_t       os_thread_clock_ms(void);

int            os_crash_mine(void);

static pthread_mutex_t kairo_rt_mi_heap_lock = PTHREAD_MUTEX_INITIALIZER;
static int             kairo_rt_mi_heap_kept; /* a crash's owner has the lock for good */

/* The crash gate's winner (nolibc_rt.c), before the other threads stop:
 * the lock's holder may be one of them, and the report or a handler may
 * need pages. Tries for up to 10 ms, so a holder on another core finishes,
 * then keeps the lock whether it got it or not: from here the lock is a
 * no-op for the owner and blocks every other thread for good. Interrupts
 * off; no clock yet (no scheduler) is one try. */
void kairo_rt_heap_crash_keep(void) {
    uint64_t t0 = os_thread_clock_ms();
    while (pthread_mutex_trylock(&kairo_rt_mi_heap_lock) != 0) {
        uint64_t t = os_thread_clock_ms();
        if (t == 0 || t - t0 >= 10) {
            break;
        }
    }
    __atomic_store_n(&kairo_rt_mi_heap_kept, 1, __ATOMIC_RELEASE);
}

static int kairo_rt_mi_heap_owner(void) { return __atomic_load_n(&kairo_rt_mi_heap_kept, __ATOMIC_ACQUIRE) && os_crash_mine(); }

static void kairo_rt_mi_heap_take(void) {
    if (!kairo_rt_mi_heap_owner()) {
        pthread_mutex_lock(&kairo_rt_mi_heap_lock);
        /* got it after the owner's keep (which may have timed out on a holder
         * that has since let go): never touch the heap, the owner may be in it */
        while (__atomic_load_n(&kairo_rt_mi_heap_kept, __ATOMIC_ACQUIRE)) {
            os_thread_yield();
        }
    }
}

static void kairo_rt_mi_heap_give(void) {
    if (!kairo_rt_mi_heap_owner()) {
        pthread_mutex_unlock(&kairo_rt_mi_heap_lock);
    }
}

/* --- where a block came from ---------------------------------------------- */

static int kairo_rt_mi_arena; /* mimalloc has held an arena */

/* rt/heap.h: StaticHeap serves everything; some live block is StaticHeap's */
int kairo_rt_heap_small;
int kairo_rt_heap_mixed;

/* --- StaticHeap as the global heap (rt/heap.h) ---------------------------- */

unsigned char *kairo_static_heap_alloc_zeroed(size_t size, size_t align);
_Bool          kairo_static_heap_resize(unsigned char *ptr, size_t old_size, size_t new_size, size_t align);
unsigned char *kairo_static_heap_realloc(unsigned char *ptr, size_t old_size, size_t new_size, size_t align);

/* A StaticHeap block of the global heap carries its size and alignment in
 * the two words before it, whichever API took it (rt/heap.h's paths, C's
 * malloc): C's free has no size, and a block may be freed through the
 * other API. The block starts `align` bytes before the pointer. */
#define KAIRO_RT_HEAP_HEAD (2 * sizeof(size_t))

static size_t *kairo_rt_heap_head(unsigned char *p) { return (size_t *)p - 2; }

unsigned char *kairo_rt_heap_static_alloc(size_t size, size_t align, int zero) {
    if (align < KAIRO_RT_HEAP_HEAD) {
        align = KAIRO_RT_HEAP_HEAD;
    }
    if (size > SIZE_MAX - align) {
        return NULL;
    }
    kairo_rt_mi_heap_take();
    unsigned char *b = zero ? kairo_static_heap_alloc_zeroed(size + align, align) : kairo_static_heap_alloc(size + align, align);
    kairo_rt_mi_heap_give();
    if (b == NULL) {
        return NULL;
    }
    unsigned char *p        = b + align;
    kairo_rt_heap_head(p)[0] = size;
    kairo_rt_heap_head(p)[1] = align;
    mi_atomic_store_relaxed((_Atomic(int) *)&kairo_rt_heap_mixed, 1);
    return p;
}

/* Whether `p` is StaticHeap's: every block mimalloc gives out lies in a page
 * its page map holds, which nothing else does. */
int kairo_rt_heap_is_static(const void *p) { return p != NULL && !mi_is_in_heap_region(p); }

/* Frees `p` when it is StaticHeap's, whatever size and alignment the caller
 * passes (the header says); 0 when it is mimalloc's. */
int kairo_rt_heap_static_free(unsigned char *p, size_t size, size_t align) {
    MI_UNUSED(size);
    MI_UNUSED(align);
    if (!kairo_rt_heap_is_static(p)) {
        return 0;
    }
    size_t *h = kairo_rt_heap_head(p);
    kairo_rt_mi_heap_take();
    kairo_static_heap_free(p - h[1], h[0] + h[1], h[1]);
    kairo_rt_mi_heap_give();
    return 1;
}

_Bool kairo_rt_heap_static_resize(unsigned char *p, size_t old_size, size_t new_size, size_t align) {
    MI_UNUSED(old_size);
    MI_UNUSED(align);
    size_t *h = kairo_rt_heap_head(p), a = h[1];
    if (new_size > SIZE_MAX - a) {
        return 0;
    }
    kairo_rt_mi_heap_take();
    _Bool ok = kairo_static_heap_resize(p - a, h[0] + a, new_size + a, a);
    kairo_rt_mi_heap_give();
    if (ok) {
        h[0] = new_size;
    }
    return ok;
}

unsigned char *kairo_rt_heap_static_realloc(unsigned char *p, size_t old_size, size_t new_size, size_t align) {
    MI_UNUSED(old_size);
    MI_UNUSED(align);
    size_t *h = kairo_rt_heap_head(p), a = h[1];
    if (new_size > SIZE_MAX - a) {
        return NULL;
    }
    kairo_rt_mi_heap_take();
    unsigned char *b = kairo_static_heap_realloc(p - a, h[0] + a, new_size + a, a);
    kairo_rt_mi_heap_give();
    if (b == NULL) {
        return NULL;
    }
    /* the header moved with the bytes: only the size changes */
    kairo_rt_heap_head(b + a)[0] = new_size;
    return b + a;
}

/* --- memory ---------------------------------------------------------------- */

void _mi_prim_mem_init(mi_os_mem_config_t *config) {
    config->page_size           = 4096;
    config->alloc_granularity   = 4096;
    config->has_overcommit      = false;
    config->has_partial_free    = false;
    config->has_virtual_reserve = false;
#if MI_INTPTR_SIZE > 4
    config->virtual_address_bits = 48;
#else
    config->virtual_address_bits = 32;
#endif
}

int _mi_prim_free(void *addr, size_t size) {
    kairo_rt_mi_heap_take();
    kairo_static_heap_free((unsigned char *)addr, size, 4096);
    kairo_rt_mi_heap_give();
    return 0;
}

/* StaticHeap honours any alignment; past 64 KiB (an arena slice) the hint
 * would only cost a large skip, and mimalloc aligns by over-allocating when
 * the block it gets is not aligned. */
int _mi_prim_alloc(void *hint_addr, size_t size, size_t try_alignment, bool commit, bool allow_large, bool *is_large,
                   bool *is_zero, void **addr) {
    MI_UNUSED(hint_addr);
    MI_UNUSED(commit);
    MI_UNUSED(allow_large);
    size_t align = try_alignment < 4096 ? 4096 : try_alignment;
    if (align > 65536) {
        align = 4096;
    }
    kairo_rt_mi_heap_take();
    *addr = kairo_static_heap_alloc(size, align);
    if (*addr != NULL && size >= MI_ARENA_MIN_SIZE) {
        kairo_rt_mi_arena = 1;
    } else if (*addr == NULL && !kairo_rt_mi_arena) {
        /* before its first arena (the page map comes first) mimalloc cannot
         * get what it needs: StaticHeap serves the global heap from now on */
        mi_atomic_store_relaxed((_Atomic(int) *)&kairo_rt_heap_small, 1);
    }
    kairo_rt_mi_heap_give();
    *is_large = false;
    *is_zero  = false;
    return *addr != NULL ? 0 : ENOMEM;
}

int _mi_prim_commit(void *addr, size_t size, bool *is_zero) {
    MI_UNUSED(addr);
    MI_UNUSED(size);
    *is_zero = false;
    return 0;
}

int _mi_prim_decommit(void *addr, size_t size, bool *needs_recommit) {
    MI_UNUSED(addr);
    MI_UNUSED(size);
    *needs_recommit = false;
    return 0;
}

int _mi_prim_reset(void *addr, size_t size) {
    MI_UNUSED(addr);
    MI_UNUSED(size);
    return 0;
}

int _mi_prim_reuse(void *addr, size_t size) {
    MI_UNUSED(addr);
    MI_UNUSED(size);
    return 0;
}

int _mi_prim_protect(void *addr, size_t size, bool protect) {
    MI_UNUSED(addr);
    MI_UNUSED(size);
    MI_UNUSED(protect);
    return 0;
}

int _mi_prim_alloc_huge_os_pages(void *hint_addr, size_t size, int numa_node, bool *is_zero, void **addr) {
    MI_UNUSED(hint_addr);
    MI_UNUSED(size);
    MI_UNUSED(numa_node);
    *is_zero = false;
    *addr    = NULL;
    return ENOSYS;
}

size_t _mi_prim_numa_node(void) { return 0; }

size_t _mi_prim_numa_node_count(void) { return 1; }

/* --- clock, process, output, environment, randomness ----------------------- */

/* Milliseconds on the counter the os layer calibrates; 0 before it knows
 * the counter's rate, which only delays a purge, and purging does nothing
 * here. */
mi_msecs_t _mi_prim_clock_now(void) { return (mi_msecs_t)os_thread_clock_ms(); }

void _mi_prim_process_info(mi_process_info_t *pinfo) { MI_UNUSED(pinfo); }

void _mi_prim_out_stderr(const char *msg) { os_rt_say((const unsigned char *)msg, _mi_strlen(msg)); }

/* No environment: every option keeps its default. */
int _mi_prim_getenv(const char *name, char *result, size_t result_size) {
    MI_UNUSED(name);
    MI_UNUSED(result);
    MI_UNUSED(result_size);
    return 0;
}

/* No entropy source is assumed (RDRAND is optional and firmware's RNG
 * protocol is a boot service): mimalloc seeds its keys from addresses and
 * the clock instead, as on WASI. */
bool _mi_prim_random_buf(void *buf, size_t buf_len) {
    MI_UNUSED(buf);
    MI_UNUSED(buf_len);
    return false;
}

/* --- threads ----------------------------------------------------------------- */

/* The os layer's thread exit calls mi_thread_done itself. */
void _mi_prim_thread_init_auto_done(void) {}

void _mi_prim_thread_done_auto_done(void) {}

void _mi_prim_thread_associate_default_theap(mi_theap_t *theap) { MI_UNUSED(theap); }

bool _mi_prim_thread_is_in_threadpool(void) { return false; }

void _mi_prim_thread_yield(void) { os_thread_yield(); }

/* --- process start and end: what src/prim/prim.c does for other targets --- */

/* The start code runs the constructors, highest priority first. */
static void __attribute__((constructor(101))) kairo_rt_mi_process_attach(void) { _mi_auto_process_init(); }

bool _mi_is_redirected(void) { return false; }

bool _mi_allocator_init(const char **message) {
    if (message != NULL) {
        *message = NULL;
    }
    return true;
}

void _mi_allocator_done(void) {}
