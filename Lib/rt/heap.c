/* --- The Kairo Project ---------------------------------- Lib/rt/heap.c --- */
/*
 *   The runtime heap's out-of-line half: resize and realloc for every size,
 *   and the large-block path (anonymous mappings grown with mremap, and the
 *   cache of freed ones) rt/heap.h describes. System and the weak
 *   kairo_global_* both call these, so the two agree on every block.
 *
 *   Also the thread-exit call that frees a thread's scope stack storage
 *   (rt/alloc.h kairo_rt_scope_at_thread_exit).
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 */
/* musl and glibc declare mremap and MREMAP_MAYMOVE only under _GNU_SOURCE,
 * which has to come before the first system header. */
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE 1
#endif

#include "rt/heap.h"

#include <stdint.h>
#include <string.h>

#if KAIRO_RT_HEAP_LARGE
#include <pthread.h>
#include <sched.h>
#include <sys/mman.h>
#endif

/* mimalloc's entry points (rt/mimalloc.c), declared as rt/global_alloc.c does. */
void *mi_malloc(size_t size);
void *mi_zalloc(size_t size);
void *mi_realloc(void *p, size_t newsize);
void *mi_expand(void *p, size_t newsize);
void  mi_free(void *p);
void *mi_malloc_aligned(size_t size, size_t alignment);
void *mi_zalloc_aligned(size_t size, size_t alignment);
void *mi_realloc_aligned(void *p, size_t newsize, size_t alignment);
_Bool mi_is_in_heap_region(const void *p);

/* A block from mimalloc at any size and alignment. A block of at most
 * KAIRO_RT_HEAP_SMALL_MAX bytes at no more than KAIRO_RT_HEAP_MAX_ALIGN
 * comes from a small page, as rt/alloc.h's small free requires. */
static unsigned char *mi_side_alloc(size_t size, size_t align, int zeroed) {
    KAIRO_RT_HEAP_SMALL(size, align, zeroed);
    unsigned char *p;
    if (align <= KAIRO_RT_HEAP_MAX_ALIGN) {
        p = (unsigned char *)(zeroed ? mi_zalloc(size) : mi_malloc(size));
    } else {
        p = (unsigned char *)(zeroed ? mi_zalloc_aligned(size, align) : mi_malloc_aligned(size, align));
    }
    KAIRO_RT_HEAP_FALLBACK(p, size, align, zeroed);
    return p;
}

/* mimalloc's resize and realloc: a block shrunk from a large page into the
 * small range moves, since the small free could not release it (rt/alloc.h).
 * Where StaticHeap may hold a block too (rt/heap.h), its own go to it, and
 * a realloc mimalloc fails moves the block there. */
static _Bool mi_side_resize(unsigned char *ptr, size_t old_size, size_t new_size, size_t align) {
#if defined(__KAIRO_SYSTEM_STATIC_HEAP__)
    if (kairo_rt_heap_mixed && kairo_rt_heap_is_static(ptr)) {
        return kairo_rt_heap_static_resize(ptr, old_size, new_size, align);
    }
#endif
    if (new_size > old_size) { return mi_expand(ptr, new_size) != NULL; }
    return !(align <= KAIRO_RT_HEAP_MAX_ALIGN && new_size <= KAIRO_RT_HEAP_SMALL_MAX && old_size > KAIRO_RT_HEAP_SMALL_MAX);
}

static unsigned char *mi_side_realloc_mi(unsigned char *ptr, size_t old_size, size_t new_size, size_t align) {
    if (align > KAIRO_RT_HEAP_MAX_ALIGN) { return (unsigned char *)mi_realloc_aligned(ptr, new_size, align); }
    if (new_size <= KAIRO_RT_HEAP_SMALL_MAX && old_size > KAIRO_RT_HEAP_SMALL_MAX) {
        unsigned char *q = mi_side_alloc(new_size, align, 0);
        if (q == NULL) { return NULL; }
        memcpy(q, ptr, new_size);
        mi_free(ptr);
        return q;
    }
    return (unsigned char *)mi_realloc(ptr, new_size);
}

static unsigned char *mi_side_realloc(unsigned char *ptr, size_t old_size, size_t new_size, size_t align) {
#if defined(__KAIRO_SYSTEM_STATIC_HEAP__)
    if (kairo_rt_heap_mixed && kairo_rt_heap_is_static(ptr)) {
        return kairo_rt_heap_static_realloc(ptr, old_size, new_size, align);
    }
    unsigned char *q = mi_side_realloc_mi(ptr, old_size, new_size, align);
    if (q == NULL && new_size != 0) {
        q = kairo_rt_heap_static_alloc(new_size, align, 0);
        if (q != NULL) {
            memcpy(q, ptr, old_size < new_size ? old_size : new_size);
            mi_free(ptr);
        }
    }
    return q;
#else
    return mi_side_realloc_mi(ptr, old_size, new_size, align);
#endif
}

#if KAIRO_RT_HEAP_LARGE

/* mimalloc's AddressSanitizer tracking (MI_TRACK_ASAN, on the runtime's
 * lines under -fsanitize-address) poisons only mimalloc's own blocks; a
 * mapping of ours would be a block ASan never checks. So under it nothing
 * is mapped: every large block, and every growth past the threshold, stays
 * mimalloc's, and the page map then holds every block Kairo made. The
 * large-path entry points stay, since rt/alloc.h's inline size test in
 * every Kairo TU still calls them. */
#if defined(MI_TRACK_ASAN) && MI_TRACK_ASAN
#define KAIRO_RT_HEAP_MAPS 0
#else
#define KAIRO_RT_HEAP_MAPS 1
#endif

/* A mapped block's layout: the mapping starts on a page, the block starts
 * hdr_len(align) bytes into it (at least 16, and a multiple of the
 * alignment, which the mapping's page start then gives), and the two words
 * just below the block hold its slot in the live list (below) and the
 * mapping's length with that offset / 16 in its low 12 bits, which a length
 * of whole 4096-byte pages leaves zero (the offset is at most 2048). The
 * length is the mapping's own, which may be up to twice what the block's
 * size needs: a block that takes a longer cached mapping keeps all of it,
 * so growing into it costs neither a system call nor a page fault. */
#define KAIRO_RT_HEAP_HDR_MIN ((size_t)16)

static size_t hdr_len(size_t align) { return align > KAIRO_RT_HEAP_HDR_MIN ? align : KAIRO_RT_HEAP_HDR_MIN; }

/* The mapping length a block of `size` bytes behind a `hdr`-byte header
 * needs: rounded up to KAIRO_RT_HEAP_LARGE_ALIGN, as the kernel rounds every
 * length up to its own page, so a size maps to one length on every page
 * size. 0 when the sum wraps. */
static size_t map_len(size_t size, size_t hdr) {
    if (size > SIZE_MAX - hdr - (KAIRO_RT_HEAP_LARGE_ALIGN - 1)) { return 0; }
    return (size + hdr + (KAIRO_RT_HEAP_LARGE_ALIGN - 1)) & ~(KAIRO_RT_HEAP_LARGE_ALIGN - 1);
}

#define KAIRO_RT_HEAP_PAGE_BITS (KAIRO_RT_HEAP_LARGE_ALIGN - 1)

/* Sets the offset and length word; the slot word is the live list's. */
static unsigned char *hdr_set(unsigned char *base, size_t hdr, size_t len) {
    unsigned char *ptr  = base + hdr;
    size_t         word = len | (hdr >> 4);
    memcpy(ptr - 8, &word, sizeof word);
    return ptr;
}
static size_t hdr_word(const unsigned char *ptr) {
    size_t word;
    memcpy(&word, ptr - 8, sizeof word);
    return word;
}
static size_t hdr_of(const unsigned char *ptr) { return (hdr_word(ptr) & KAIRO_RT_HEAP_PAGE_BITS) << 4; }
static size_t len_of(const unsigned char *ptr) { return hdr_word(ptr) & ~KAIRO_RT_HEAP_PAGE_BITS; }

/* The live list: every mapped block handed out and not freed, so a heap
 * walk (kairo_rt_heap_visit_mapped) reads them beside mimalloc's blocks.
 * Only a program that includes Compiler/Native/Shims.hh, where the walk is,
 * keeps it: that header defines kairo_rt_heap_listed. Elsewhere
 * every block's slot is LIVE_NONE and nothing is locked, so a block freed or
 * grown by another image of the runtime (a loaded library) carries no index
 * that could be read against this image's list.
 * A dense array in a mapping of its own (never a block of the heap it
 * lists), each block's slot in the word at ptr - 16, so adding, removing
 * (the last entry moves into the hole) and moving a block are O(1). One
 * spin lock guards it, held across a mremap that moves or shrinks a listed
 * block, so a walk never reads a mapping that is gone or a stale length.
 * A block the list had no room for (its own mmap failed) gets slot
 * LIVE_NONE and is still a correct block, only not walked. The word stored is
 * the slot xor the block's address and SLOT_KEY, so the header of another
 * block, copied or made of constants, does not read as this block's: is_mapped
 * knows a mapped block by it. */
#define LIVE_NONE SIZE_MAX
#define SLOT_KEY ((size_t)0x96afb7ae1db14f2fu)
/* Hidden: each image says for itself whether it walks its heap. */
extern const char kairo_rt_heap_listed __attribute__((weak, visibility("hidden")));
#define LISTED (&kairo_rt_heap_listed != NULL)
static unsigned char **live_blocks;
static size_t          live_n, live_cap;
static _Bool           live_busy;

/* The lock is held across a mremap and a whole debug scan: a waiter yields
 * its core after a few hundred spins instead of burning it. */
static void live_lock(void) {
    if (!LISTED) { return; }
    while (__atomic_test_and_set(&live_busy, __ATOMIC_ACQUIRE)) {
        for (unsigned spins = 0; __atomic_load_n(&live_busy, __ATOMIC_RELAXED); ++spins) {
            if (spins >= 256) {
                sched_yield();
                spins = 0;
            }
#if defined(__x86_64__) || defined(__i386__)
            __builtin_ia32_pause();
#elif defined(__aarch64__) || defined(__ARM_ARCH_6K__) || defined(__ARM_ARCH_6KZ__) \
    || (defined(__arm__) && __ARM_ARCH >= 7)
            __asm__ __volatile__("yield"); // a hint from ARMv6K on; plain ARMv6 spins without it
#endif
        }
    }
}
static void live_unlock(void) { __atomic_clear(&live_busy, __ATOMIC_RELEASE); }

static size_t slot_key(const unsigned char *ptr) { return SLOT_KEY ^ (size_t)(uintptr_t)ptr; }
static void slot_set(unsigned char *ptr, size_t i) {
    i ^= slot_key(ptr);
    memcpy(ptr - 16, &i, sizeof i);
}
static size_t slot_of(const unsigned char *ptr) {
    size_t i;
    memcpy(&i, ptr - 16, sizeof i);
    return i ^ slot_key(ptr);
}

/* Under the lock. */
static int live_grow(void) {
    size_t cap = live_cap == 0 ? KAIRO_RT_HEAP_LARGE_ALIGN / sizeof *live_blocks : live_cap * 2;
    void  *p   = live_cap == 0 ? mmap(NULL, cap * sizeof *live_blocks, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0)
                               : mremap(live_blocks, live_cap * sizeof *live_blocks, cap * sizeof *live_blocks, MREMAP_MAYMOVE);
    if (p == MAP_FAILED) { return 0; }
    live_blocks = (unsigned char **)p;
    live_cap    = cap;
    return 1;
}

/* A child forked while another thread held the lock gets only the forking
 * thread, so no holder: free the lock or its first large block hangs. */
static void live_fork_child(void) { __atomic_clear(&live_busy, __ATOMIC_RELAXED); }

static unsigned char *live_add(unsigned char *ptr) {
    static _Bool atfork_set;
    if (!LISTED) {
        slot_set(ptr, LIVE_NONE);
        return ptr;
    }
    live_lock();
    if (!atfork_set) {
        atfork_set = 1;
        (void)pthread_atfork(NULL, NULL, live_fork_child);
    }
    if (live_n < live_cap || live_grow()) {
        slot_set(ptr, live_n);
        live_blocks[live_n++] = ptr;
    } else {
        slot_set(ptr, LIVE_NONE);
    }
    live_unlock();
    return ptr;
}

/* Under the lock. */
static void live_remove(const unsigned char *ptr) {
    size_t i = slot_of(ptr);
    if (!LISTED || i == LIVE_NONE) { return; }
    unsigned char *last = live_blocks[--live_n];
    live_blocks[i]      = last;
    slot_set(last, i);
}

/* A large-sized block is a mapping of ours, or mimalloc's: one below the
 * threshold, one realloc kept, one made when mmap failed, one aligned to
 * KAIRO_RT_HEAP_LARGE_ALIGN, or the C heap's. A mapped block starts 16 to
 * 2048 bytes into a page (hdr_len), so a block nearer to a page's start is
 * not one, and nothing below it is read; further in, the two words below it
 * are in the block's own page. A mapped block says so in its slot word, which
 * also tells another image's mapping (a loaded library's) from that image's
 * mimalloc block; the latter goes to mi_free, which returns it to its own
 * heap. A program with the live list has indices in its slots instead, and
 * takes every block that far into a page that its own page map does not hold
 * for a mapping. */
static int is_mapped(const unsigned char *ptr) {
    return KAIRO_RT_HEAP_MAPS && ((uintptr_t)ptr & KAIRO_RT_HEAP_PAGE_BITS) >= KAIRO_RT_HEAP_HDR_MIN
        && (LISTED ? !mi_is_in_heap_region(ptr) : slot_of(ptr) == LIVE_NONE);
}

/* A block aligned to KAIRO_RT_HEAP_LARGE_ALIGN would start on a page, where
 * only a read of the page below could tell whose it is, and that page may not
 * be readable: it is never mapped. */
static int mappable(size_t align) { return KAIRO_RT_HEAP_MAPS && align < KAIRO_RT_HEAP_LARGE_ALIGN; }

/* The cache: freed mappings, each with its length in its first word (the
 * mapping is free, so the word is ours), and that length again in
 * large_cache_len as a hint for choosing a slot. A slot is taken by
 * exchanging it with null, so a mapping is never read after another thread
 * may have claimed it; the length read from the mapping itself decides. A
 * mapping goes back by a compare-and-swap from null. */
static unsigned char *large_cache[KAIRO_RT_HEAP_CACHE_SLOTS];
static size_t         large_cache_len[KAIRO_RT_HEAP_CACHE_SLOTS];

/* A block of KAIRO_RT_HEAP_CACHE_MAX bytes maps one page more for its
 * header; the cache takes that mapping too. */
static int cacheable(size_t len) { return len <= KAIRO_RT_HEAP_CACHE_MAX + KAIRO_RT_HEAP_LARGE_ALIGN; }

static int cache_put(unsigned char *base, size_t len) {
    if (!cacheable(len)) { return 0; }
    memcpy(base, &len, sizeof len);
    for (int i = 0; i < KAIRO_RT_HEAP_CACHE_SLOTS; ++i) {
        unsigned char *expected = NULL;
        if (__atomic_load_n(&large_cache[i], __ATOMIC_RELAXED) == NULL
            && __atomic_compare_exchange_n(&large_cache[i], &expected, base, 0, __ATOMIC_RELEASE, __ATOMIC_RELAXED)) {
            __atomic_store_n(&large_cache_len[i], len, __ATOMIC_RELAXED);
            return 1;
        }
    }
    return 0;
}

/* The length of the shortest cached mapping of `len` to `max` bytes, or 0,
 * and its slot; a hint, since another thread may take it first. */
static size_t cache_shortest(size_t len, size_t max, int *slot) {
    int    best     = -1;
    size_t best_len = 0;
    for (int i = 0; i < KAIRO_RT_HEAP_CACHE_SLOTS; ++i) {
        if (__atomic_load_n(&large_cache[i], __ATOMIC_RELAXED) == NULL) { continue; }
        size_t hint = __atomic_load_n(&large_cache_len[i], __ATOMIC_RELAXED);
        if (hint >= len && hint <= max && (best < 0 || hint < best_len)) {
            best     = i;
            best_len = hint;
        }
    }
    *slot = best;
    return best_len;
}

/* The shortest cached mapping of `len` to twice `len` bytes, whole, its
 * length in *have. Its pages stay resident, so neither the caller's first
 * writes nor a growth within it fault. A longer one stays cached for a
 * block it fits: a mapped block never holds more than twice the length its
 * size needs, so a short block kept alive cannot pin a long freed mapping,
 * and cutting the mapping instead would fault its tail back in for the
 * next block that needs it. */
static unsigned char *cache_take(size_t len, size_t *have) {
    int slot;
    if (cache_shortest(len, len > SIZE_MAX / 2 ? SIZE_MAX : 2 * len, &slot) == 0) { return NULL; }
    unsigned char *base = __atomic_exchange_n(&large_cache[slot], (unsigned char *)NULL, __ATOMIC_ACQUIRE);
    if (base == NULL) { return NULL; }
    memcpy(have, base, sizeof *have);
    if (*have >= len && *have / 2 <= len) { return base; }
    if (!cache_put(base, *have)) { munmap(base, *have); }
    return NULL;
}

/* Where a block of large size goes when no cached mapping serves it: a
 * fresh mapping at or above the threshold, mimalloc below it, whose freed
 * memory stays resident and so costs no page faults when it is reused.
 * Every mapping the cache has no room for raises the threshold past its
 * length (glibc's mmap threshold rule), so a program that keeps freeing
 * blocks of a size, or growing blocks to it, stops paying a fresh mapping's
 * faults for each one.
 *
 * Two thresholds, because the cache serves only lengths up to
 * KAIRO_RT_HEAP_CACHE_MAX (and a header page): fresh_min_cacheable gates a fresh allocation of
 * such a length and rises only when one of those finds the cache full;
 * fresh_min gates every other fresh allocation and every growth by realloc
 * out of mimalloc, and rises with every unmapped block. So a block too long
 * for the cache, once freed, keeps longer blocks and growing ones in
 * mimalloc without sending cacheable allocations there too. Neither has a
 * cap: mimalloc reuses a block of any size. is_mapped tells every free which
 * of the two a block is. */
static size_t fresh_min           = KAIRO_RT_HEAP_LARGE_MIN;
static size_t fresh_min_cacheable = KAIRO_RT_HEAP_LARGE_MIN;

static void raise_threshold(size_t *threshold, size_t len) {
    if (len >= __atomic_load_n(threshold, __ATOMIC_RELAXED)) { __atomic_store_n(threshold, len + 1, __ATOMIC_RELAXED); }
}

/* A mapped block for `size` bytes: a cached mapping (not for a zeroed
 * block: a cached one holds old bytes), else a fresh one, which is zero.
 * Out of mappings (vm.max_map_count) is not out of memory: mimalloc's arenas
 * may still have room, and is_mapped tells the free. */
static unsigned char *map_block(size_t size, size_t align, int zeroed, int fresh_ok) {
    if (!mappable(align)) { return mi_side_alloc(size, align, zeroed); }
    size_t hdr = hdr_len(align), len = map_len(size, hdr);
    if (len == 0) { return NULL; }
    if (!zeroed) {
        size_t         have;
        unsigned char *c = cache_take(len, &have);
        if (c != NULL) { return live_add(hdr_set(c, hdr, have)); }
    }
    if (fresh_ok) {
        void *p = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (p != MAP_FAILED) { return live_add(hdr_set((unsigned char *)p, hdr, len)); }
    }
    return mi_side_alloc(size, align, zeroed);
}

unsigned char *kairo_rt_heap_large_alloc(size_t size, size_t align, int zeroed) {
    size_t *threshold = cacheable(map_len(size, hdr_len(align))) ? &fresh_min_cacheable : &fresh_min;
    return map_block(size, align, zeroed, size >= __atomic_load_n(threshold, __ATOMIC_RELAXED));
}

void kairo_rt_heap_large_free(unsigned char *ptr, size_t size) {
    (void)size;
    if (!is_mapped(ptr)) {
        mi_free(ptr);
        return;
    }
    size_t         len  = len_of(ptr);
    unsigned char *base = ptr - hdr_of(ptr);
    live_lock();
    live_remove(ptr);
    live_unlock();
    if (cache_put(base, len)) { return; }
    munmap(base, len);
    raise_threshold(&fresh_min, len);
    if (cacheable(len)) { raise_threshold(&fresh_min_cacheable, len); }
}

/* A mapped block resized from `old_size` to `new_size` (at least
 * KAIRO_RT_HEAP_LARGE_MIN) without moving: within its mapping's length
 * nothing changes, except that a shrink to half that length or less gives
 * the tail back; a growth past it extends the mapping where the address
 * space after it is free. */
static _Bool mapped_resize(unsigned char *ptr, size_t old_size, size_t new_size) {
    size_t hdr = hdr_of(ptr), len = len_of(ptr), need = map_len(new_size, hdr);
    if (need == 0) { return 0; }
    if (need <= len && (new_size >= old_size || need > len / 2)) { return 1; }
    live_lock();
    _Bool done = mremap(ptr - hdr, len, need, 0) != MAP_FAILED;
    if (done) { hdr_set(ptr - hdr, hdr, need); }
    live_unlock();
    return done || need < len;
}

#endif /* KAIRO_RT_HEAP_LARGE */

void kairo_rt_heap_visit_mapped(KAIRO_RT_BOOL (*visit)(void *block, size_t size, void *arg), void *arg) {
#if KAIRO_RT_HEAP_LARGE
    live_lock();
    for (size_t i = 0; i < live_n; ++i) {
        unsigned char *p = live_blocks[i];
        if (!visit(p, len_of(p) - hdr_of(p), arg)) { break; }
    }
    live_unlock();
#else
    (void)visit;
    (void)arg;
#endif
}

_Bool kairo_rt_heap_resize(unsigned char *ptr, size_t old_size, size_t new_size, size_t align) {
#if KAIRO_RT_HEAP_LARGE
    if (KAIRO_RT_HEAP_IS_LARGE(old_size, align) && is_mapped(ptr)) {
        /* A mapped block below the threshold would get mimalloc's free. */
        if (new_size < KAIRO_RT_HEAP_LARGE_MIN) { return 0; }
        return mapped_resize(ptr, old_size, new_size);
    }
#endif
    return mi_side_resize(ptr, old_size, new_size, align);
}

unsigned char *kairo_rt_heap_realloc(unsigned char *ptr, size_t old_size, size_t new_size, size_t align) {
#if KAIRO_RT_HEAP_LARGE
    int old_mapped = KAIRO_RT_HEAP_IS_LARGE(old_size, align) && is_mapped(ptr);
    int new_large  = KAIRO_RT_HEAP_IS_LARGE(new_size, align);
    if (old_mapped && new_large) {
        if (mapped_resize(ptr, old_size, new_size)) { return ptr; }
        /* mremap moves page table entries rather than bytes: no copy. */
        size_t hdr = hdr_of(ptr), len = len_of(ptr), need = map_len(new_size, hdr);
        if (need == 0) { return NULL; }
        live_lock();
        size_t         i = slot_of(ptr);
        void          *q = mremap(ptr - hdr, len, need, MREMAP_MAYMOVE);
        unsigned char *r = q == MAP_FAILED ? NULL : hdr_set((unsigned char *)q, hdr, need);
        /* the slot word names its address, which may have changed */
        if (r != NULL) {
            slot_set(r, i);
            if (LISTED && i != LIVE_NONE) { live_blocks[i] = r; }
        }
        live_unlock();
        return r;
    }
    if (!old_mapped && new_large) {
        /* mimalloc's block stays mimalloc's unless it grows past both its
         * usable size and the threshold: a shrink, a growth mi_expand
         * serves, and a growth below the threshold are mimalloc's realloc,
         * in place where it can be. So is a growth that only a cached
         * mapping more than twice its length could serve: cut to length,
         * the mapping's resident tail would be lost to the block's next
         * growths, which reach it whole once they need half of it. */
        if (!mappable(align) || new_size <= old_size || new_size < __atomic_load_n(&fresh_min, __ATOMIC_RELAXED)) {
            return mi_side_realloc(ptr, old_size, new_size, align);
        }
        size_t need = map_len(new_size, hdr_len(align));
        int    slot;
        if (cache_shortest(need, SIZE_MAX, &slot) / 2 > need) { return mi_side_realloc(ptr, old_size, new_size, align); }
        if (mi_expand(ptr, new_size) != NULL) { return ptr; }
        unsigned char *q = map_block(new_size, align, 0, 1);
        if (q == NULL) { return NULL; }
        memcpy(q, ptr, old_size);
        mi_free(ptr);
        return q;
    }
    if (old_mapped) {
        /* Below the large range: the block becomes mimalloc's, so it moves. */
        unsigned char *q = mi_side_alloc(new_size, align, 0);
        if (q == NULL) { return NULL; }
        memcpy(q, ptr, new_size);
        kairo_rt_heap_large_free(ptr, old_size);
        return q;
    }
#endif
    return mi_side_realloc(ptr, old_size, new_size, align);
}

/* --- thread exit: the scope stack's storage ------------------------------- */

typedef _Bool (*scope_release_fn)(void *record, _Bool last);

/* release is the record's first member; false: not yet, call again */
static _Bool scope_release_call(void *record, _Bool last) { return (*(scope_release_fn *)record)(record, last); }

#if defined(__KAIRO_SYSTEM_STATIC_HEAP__)

/* The os layer's thread exit (Lib/os/include/thread_rt.c) makes the call once,
 * after the thread's destructors */
static _Thread_local void *scope_record;

void kairo_rt_scope_at_thread_exit(void *record) { scope_record = record; }

void kairo_rt_scope_thread_end(void) {
    void *record = scope_record;
    if (record != NULL) {
        scope_record = NULL;
        (void)scope_release_call(record, 1);
    }
}

#elif defined(_WIN32)

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

static _Thread_local void *scope_record;

static void NTAPI scope_thread_detach(PVOID module, DWORD reason, PVOID reserved) {
    (void)module;
    (void)reserved;
    void *record = scope_record;
    if (reason == DLL_THREAD_DETACH && record != NULL) {
        scope_record = NULL;
        (void)scope_release_call(record, 1);
    }
}

/* The loader calls a module's TLS callbacks in section name order: this one
 * after the thread_local destructors (.CRT$XLB with MinGW, .CRT$XLD with
 * MSVC) and winpthreads' keys (.CRT$XLF), before mimalloc ends the thread's
 * heap (.CRT$XLY). It is part of its module, so an unload takes it along. */
__attribute__((used, section(".CRT$XLX"))) static PIMAGE_TLS_CALLBACK scope_thread_detach_entry = scope_thread_detach;

void kairo_rt_scope_at_thread_exit(void *record) { scope_record = record; }

#elif (!defined(__wasm__) \
       && (defined(__linux__) || defined(__APPLE__) || defined(__FreeBSD__) || defined(__NetBSD__) \
           || defined(__OpenBSD__))) \
    || (defined(__wasm__) && defined(_REENTRANT))

#include <limits.h>
#include <pthread.h>

static pthread_key_t  scope_key;
static pthread_once_t scope_once = PTHREAD_ONCE_INIT;
static int            scope_key_users;

/* the key's users: the module, until exit() or its unload, and each thread
 * about to set the key. The last one out deletes it, so its index is no other
 * key's while a thread sets it.
 * Only a count above 0 has a key behind it, 0 is before the key is made and
 * after its delete. glibc runs a pthread_once routine again in a fork() child
 * if the fork caught it halfway, so there two exit handlers can end the one
 * use: the count can end below 0, and a thread still setting the key at exit()
 * doesnt hold up the delete */
static _Bool scope_key_enter(void) {
    int n = __atomic_load_n(&scope_key_users, __ATOMIC_RELAXED);
    while (n > 0 && !__atomic_compare_exchange_n(&scope_key_users, &n, n + 1, 1, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) {}
    return n > 0;
}

static void scope_key_leave(void) {
    if (__atomic_sub_fetch(&scope_key_users, 1, __ATOMIC_ACQ_REL) == 0) { (void)pthread_key_delete(scope_key); }
}

/* The key's value is the thread's record, with the key rounds seen so far in
 * its two low bits.
 *
 * Key destructors and thread_local destructors have no order that holds
 * everywhere (musl runs the latter from a key of libc++abi's, at whatever index
 * it got), so the first round releases nothing. Later rounds ask the record,
 * which declines while blocks are out and a round is left. The key is set again
 * in every round but the last, released or not: a destructor may make a new
 * record, and the count has to have missed no round by then. A thread whose
 * first record is made inside a key destructor counts from there, and what it
 * still holds after the last round stays. */
_Static_assert(PTHREAD_DESTRUCTOR_ITERATIONS <= 4, "the rounds fit two bits");

static void scope_key_exit(void *value) {
    uintptr_t rounds = ((uintptr_t)value & 3) + 1;
    void     *record = (void *)((uintptr_t)value & ~(uintptr_t)3);
    _Bool     last   = rounds >= PTHREAD_DESTRUCTOR_ITERATIONS;
    if (record && rounds > 1 && scope_release_call(record, last)) { record = NULL; }
    if (!last && scope_key_enter()) {
        (void)pthread_setspecific(scope_key, (void *)((uintptr_t)record | rounds));
        scope_key_leave();
    }
}

/* the C++ ABI's exit handler, run at exit() or at the unload of the module that
 * dso names. No C header has to declare the two */
extern int   __cxa_atexit(void (*fn)(void *), void *arg, void *dso);
extern void *__dso_handle __attribute__((visibility("hidden")));

static void scope_key_module_exit(void *arg) {
    (void)arg;
    scope_key_leave();
}

/* An unloaded library's key would call unmapped code, so the module's use of
 * it ends with the module, and the handler has to name the module: NetBSD's
 * atexit doesnt, dlclose skips its handlers, and FreeBSD's unload misses one
 * registered while it runs.
 * Two calls into unmapped code stay possible: from a thread already past the
 * read of the destructor at the unload, and in a fork() child that unloads the
 * library, if the fork caught another thread between enter and leave (its use
 * never ends there, so the key stays).
 * Registered here and not as a static destructor, so a program that opens no
 * scope carries none of this. Counted first, since exit() on another thread
 * may run the handler before __cxa_atexit returns. */
static void scope_key_make(void) {
    if (pthread_key_create(&scope_key, scope_key_exit) != 0) { return; }
    __atomic_store_n(&scope_key_users, 1, __ATOMIC_RELEASE);
    if (__cxa_atexit(scope_key_module_exit, NULL, &__dso_handle) != 0) { scope_key_leave(); }
}

void kairo_rt_scope_at_thread_exit(void *record) {
    (void)pthread_once(&scope_once, scope_key_make);
    /* no key left: the storage stays, as with no hook at all */
    if (scope_key_enter()) {
        uintptr_t rounds = (uintptr_t)pthread_getspecific(scope_key) & 3;
        (void)pthread_setspecific(scope_key, (void *)((uintptr_t)record | rounds));
        scope_key_leave();
    }
}

#else

/* no threads to end */
void kairo_rt_scope_at_thread_exit(void *record) { (void)record; }

#endif
