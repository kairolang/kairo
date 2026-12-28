/* --- The Kairo Project ---------------------------------- Lib/rt/heap.h --- */
/*
 *   The runtime heap's out-of-line entry points (rt/heap.c), shared by
 *   System (Lib/builtin/alloc_raw.k, through rt/alloc.h) and the weak
 *   kairo_global_* definitions (rt/global_alloc.c), so a block either one
 *   made is one the other can free, resize and reallocate.
 *
 *   Large blocks. Where KAIRO_RT_HEAP_LARGE is 1 (Linux), a block of at
 *   least KAIRO_RT_HEAP_LARGE_MIN bytes at no more than
 *   KAIRO_RT_HEAP_LARGE_ALIGN alignment takes the large path. At a smaller
 *   alignment than that it may sit in an anonymous mapping of its own,
 *   outside mimalloc, behind a header of 16 bytes (or of its alignment,
 *   when that is more) that records the mapping's length and the block's
 *   slot on a list of the mapped blocks in use. A fresh allocation reuses
 *   a cached mapping, else maps at or above a
 *   threshold that rises the way glibc's mmap threshold does (rt/heap.c),
 *   else is mimalloc's. A mimalloc block that realloc grows past its usable
 *   size and that threshold moves to a mapping, unless the only cached
 *   mapping that fits is more than twice its length; any other realloc of
 *   it stays in mimalloc. A mapped block holds at most twice the length its
 *   size needs, and:
 *
 *     - grows and shrinks within its mapping's length with no system call;
 *       a shrink to half that length or less gives the tail back;
 *     - realloc past the mapping is mremap, which moves page table entries
 *       rather than bytes (no copy, at any size); resize past it extends
 *       the mapping where the address space after it is free;
 *     - once freed, a mapping for at most KAIRO_RT_HEAP_CACHE_MAX bytes
 *       waits in a process-wide cache of KAIRO_RT_HEAP_CACHE_SLOTS mappings;
 *       the next large allocation (not a zeroed one) takes the shortest that
 *       fits and is at most twice its length, whole and resident, so an
 *       allocate / free or a grow / free loop maps nothing and faults
 *       nothing after its first round. The cache holds at most
 *       KAIRO_RT_HEAP_CACHE_SLOTS mappings of KAIRO_RT_HEAP_CACHE_MAX bytes
 *       and a header page each.
 *
 *   That list is only for walking the heap (kairo_rt_heap_visit_mapped), and
 *   only a program that walks keeps it. Nothing outside a mapped block records
 *   which heap holds it: every free, resize and realloc gets the size and
 *   alignment the block was last made with (alloc.k's contract), and where
 *   the block starts in its page and its slot word decide (the page map too,
 *   in a program with the list).
 *   A block smaller than KAIRO_RT_HEAP_LARGE_MIN is always mimalloc's: a
 *   mapped block never shrinks below it in place (resize refuses, realloc
 *   moves it). A block of at least that size is mapped or mimalloc's: it is
 *   mimalloc's when fresh below the threshold, kept there by realloc,
 *   allocated when mmap failed, aligned to KAIRO_RT_HEAP_LARGE_ALIGN, or
 *   made by the C heap.
 *
 *   Consequence on the targets where mimalloc is also the C heap (ELF): C
 *   or C++ must not free() or realloc() a large block Kairo allocated, since
 *   it is not mimalloc's. The other direction, Kairo freeing a large C-heap
 *   block, works.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 */
#ifndef KAIRO_RT_HEAP_H
#define KAIRO_RT_HEAP_H

#include <stddef.h>

#include "rt/defs.h"

/* mremap is Linux's; no other target has a way to grow a mapping without a
 * copy, so everywhere else every block stays mimalloc's. */
#if defined(__linux__) && !defined(__EMSCRIPTEN__) && !defined(__wasm__)
#define KAIRO_RT_HEAP_LARGE 1
#else
#define KAIRO_RT_HEAP_LARGE 0
#endif

/* glibc's default mmap threshold: below it a block stays in mimalloc's
 * pages, where an allocation costs no system call. */
#define KAIRO_RT_HEAP_LARGE_MIN ((size_t)128 * 1024)
/* The smallest page any supported Linux kernel uses: every mapping starts
 * on one, so any lesser alignment comes with the mapping. */
#define KAIRO_RT_HEAP_LARGE_ALIGN ((size_t)4096)
#define KAIRO_RT_HEAP_CACHE_SLOTS 4
#define KAIRO_RT_HEAP_CACHE_MAX ((size_t)4 * 1024 * 1024)

/* True when a block of this size and alignment takes the large path. A
 * constant false where there is none, so the branch folds even at -O0.
 * The size is tested first and on its own, as an unlikely branch: a block
 * past mimalloc's small-object paths then pays one compare for it. */
#if KAIRO_RT_HEAP_LARGE
#define KAIRO_RT_HEAP_IS_LARGE(size, align) \
    (__builtin_expect((size) >= KAIRO_RT_HEAP_LARGE_MIN, 0) && (align) <= KAIRO_RT_HEAP_LARGE_ALIGN)
#else
#define KAIRO_RT_HEAP_IS_LARGE(size, align) 0
#endif

/* the size classes of the small paths, shared by heap.c and global_alloc.c */
#define KAIRO_RT_HEAP_MAX_ALIGN (2 * sizeof(void *))
#define KAIRO_RT_HEAP_SMALL_MAX (128 * sizeof(void *))

#ifdef __cplusplus
extern "C" {
#endif

/* Precondition of the two below: KAIRO_RT_HEAP_IS_LARGE(size, align). */
/* A large block, zeroed when `zeroed` is nonzero; null on failure. */
unsigned char *kairo_rt_heap_large_alloc(size_t size, size_t align, int zeroed) KAIRO_RT_NOEXCEPT;
/* Frees a block made with this large size: unmapped, cached, or (when
 * mimalloc holds it) mimalloc's free. */
void kairo_rt_heap_large_free(unsigned char *ptr, size_t size) KAIRO_RT_NOEXCEPT;

/* The Resizer and Reallocator halves of System, for every size: resize
 * never moves the block (false: nothing changed); realloc may (null:
 * nothing changed). */
KAIRO_RT_BOOL kairo_rt_heap_resize(unsigned char *ptr, size_t old_size, size_t new_size, size_t align) KAIRO_RT_NOEXCEPT;
unsigned char *kairo_rt_heap_realloc(unsigned char *ptr, size_t old_size, size_t new_size, size_t align) KAIRO_RT_NOEXCEPT;

/* Calls visit on every mapped block in use, with the bytes from the block's
 * start to its mapping's end, until it returns false; nothing where no block
 * is mapped. A heap walk's other half beside mimalloc's (a debug scan): the
 * blocks cannot be freed, moved or shrunk while it runs, so visit must not
 * allocate, free or resize a large block. */
void kairo_rt_heap_visit_mapped(KAIRO_RT_BOOL (*visit)(void *block, size_t size, void *arg), void *arg) KAIRO_RT_NOEXCEPT;

#if defined(__KAIRO_SYSTEM_STATIC_HEAP__) && !defined(__kairo_env_code16__)
/* Where the os layer supplies the runtime, StaticHeap is mimalloc's page
 * source, and the global heap itself on a machine too small for an arena
 * (rt/mimalloc_prim.h): `small` once mimalloc could not get its first
 * arena, `mixed` once any live block may be StaticHeap's. The paths that
 * allocate check `small` and fall back when mimalloc fails; the paths that
 * free ask the block's origin only once `mixed` is set. */
extern int kairo_rt_heap_small;
extern int kairo_rt_heap_mixed;
unsigned char     *kairo_rt_heap_static_alloc(size_t size, size_t align, int zero) KAIRO_RT_NOEXCEPT;
int                kairo_rt_heap_is_static(const void *ptr) KAIRO_RT_NOEXCEPT;
int                kairo_rt_heap_static_free(unsigned char *ptr, size_t size, size_t align) KAIRO_RT_NOEXCEPT;
KAIRO_RT_BOOL kairo_rt_heap_static_resize(unsigned char *ptr, size_t old_size, size_t new_size, size_t align) KAIRO_RT_NOEXCEPT;
unsigned char     *kairo_rt_heap_static_realloc(unsigned char *ptr, size_t old_size, size_t new_size, size_t align) KAIRO_RT_NOEXCEPT;
#define KAIRO_RT_HEAP_SMALL(size, align, zero) \
    if (__builtin_expect(kairo_rt_heap_small, 0)) return kairo_rt_heap_static_alloc(size, align, zero)
#define KAIRO_RT_HEAP_FALLBACK(p, size, align, zero) \
    if (__builtin_expect((p) == 0, 0)) (p) = kairo_rt_heap_static_alloc(size, align, zero)
#define KAIRO_RT_HEAP_STATIC_FREE(p, size, align) \
    if (__builtin_expect(kairo_rt_heap_mixed, 0) && kairo_rt_heap_static_free(p, size, align)) return
#else
#define KAIRO_RT_HEAP_SMALL(size, align, zero)
#define KAIRO_RT_HEAP_FALLBACK(p, size, align, zero)
#define KAIRO_RT_HEAP_STATIC_FREE(p, size, align)
#endif

#ifdef __cplusplus
}
#endif

#endif /* KAIRO_RT_HEAP_H */
