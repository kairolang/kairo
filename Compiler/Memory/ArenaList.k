/// --- The Kairo Project --------------------------- Memory/ArenaList.k --- ///
///
///   ArenaList: a slab-indexed growable array allocated from an arena.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Placement.hh" // construct_at
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c" import "stddef.h" // max_align_t

import Memory::ArenaAllocator::ArenaAllocator
import std
import std::io

/// Initial capacity of an ArenaList's chunk-descriptor table. Module scope
/// rather than a static member: Kairo has no class-level constant.
pub
const ARENA_LIST_DESCRIPTOR_INIT: usize = 8

/// ArenaList<T> arena-backed, slab-indexed dynamic array.
///
/// Design:
///   A growable list where all memory is bump-allocated from an internal
///   ArenaAllocator. Data is stored across fixed-size slabs (chunks),
///   each holding exactly _slab_size entries. This uniform slab size is
///   an invariant it enables O(1) random access via integer division:
///     chunk = idx / _slab_size,  offset = idx % _slab_size
///
/// Why not std::vector:
///   vector must maintain a single contiguous buffer, which means
///   geometric reallocation (copy entire contents on growth). For a
///   compiler processing millions of AST nodes / tokens in a single
///   pass, this is catastrophic each doubling copies all prior data,
///   and peak memory is 3 > live data (old + new + copy overlap).
///   ArenaList never copies, never moves, never reallocates existing
///   data. Growth is always append-only: allocate a new slab from the
///   arena and start filling it. Existing pointers remain valid forever
///   (until destroy). The tradeoff is non-contiguous memory, which
///   means slightly worse linear scan prefetch vs vector but for
///   random access and pointer stability, this wins decisively.
///
/// Chunk descriptor table:
///   A separate arena-allocated array of Chunk structs (base pointer,
///   count, capacity) that maps chunk index -> slab. The table grows
///   by doubling (old table is abandoned in the arena no free needed).
///   This is a few hundred bytes even for huge lists.
///
/// Memory ownership:
///   All memory (slabs + descriptor table) lives in the ArenaAllocator.
///   clear() resets metadata without touching memory O(1), slabs are
///   reused on next push. clear_zero() does a full SIMD-accelerated
///   arena reset for cases where zeroed memory is required. destroy()
///   returns all arena blocks to GlobalRecycler.
///
/// API:
///   push(val)   copy val to end of list
///   slot()      return pointer to uninitialized memory at end, caller
///                 constructs. avoids wasted default-construct of emplace.
///   emplace()   slot() + default construct, returns pointer
///   pop()       remove and return last element
///   get(idx)    O(1) random access by slab division, null if OOB
///   at          bounds-checked get, crashes on OOB
///   front/back  pointer to first/last element
///   op in       yield-based iteration across all chunks
///
/// Thread safety:
///   None. Single-owner. One ArenaList per thread or per pass.
///   The underlying ArenaAllocator's GlobalRecycler interaction is
///   the only cross-thread touchpoint, and that's lock-free.
///
/// Complexity:
///   push/slot/emplace O(1) amortized (slab alloc on exhaustion)
///   pop               O(1)
///   get/at            O(1)
///   front/back/size   O(1)
///   clear             O(1)
///   clear_zero        O(arena bytes touched)
///   destroy           O(arena blocks)
///   op in             O(n)
///
pub class <T> ArenaList {
    struct Chunk {
        var base:     unsafe *T
        var count:    usize
        var capacity: usize
    }

    priv var _owned_arena: ArenaAllocator ///< only used when arena is internal
    /// The arena in use: &_owned_arena when the list owns it, else a borrowed
    /// one; null only after destroy().
    priv var _arena:       unsafe *ArenaAllocator = &null
    priv var _chunks:      unsafe *Self::Chunk    = &null
    priv var _chunk_count: usize                  = 0
    priv var _total:       usize                  = 0
    priv var _chunk_cap:   usize                  = 0
    priv var _slab_size:   usize                  = 0

    /// Default constructor owns its own internal ArenaAllocator.
    /// Use for temporary lists during parsing that don't need to share memory.
    pub fn ArenaList(self) {
        var slab_size: usize = 256
        self._slab_size = if slab_size > 0 => slab_size else => 256

        var padding = 2 * (alignof(max_align_t) - 1)
        var arena_sz = self._slab_size * sizeof(T) + ARENA_LIST_DESCRIPTOR_INIT * sizeof(Self::Chunk) + padding

        // Lazily: the first push makes the block. Every AST node's annotation
        // list is built here and then handed the context's arena by
        // init_annotations (set_allocator), so an eager block, and the debug
        // line formatted for it whatever the log level, would cost a malloc, a free
        // and an f-string per node: ~7.5M of each on the self-host graph.
        self._owned_arena.init_lazy(arena_sz)
        self._arena = unsafe &self._owned_arena
    }

    pub fn ArenaList(self, slab_size: usize) {
        self._slab_size = if slab_size > 0 => slab_size else => 256

        var padding = 2 * (alignof(max_align_t) - 1)
        var arena_sz = self._slab_size * sizeof(T) + ARENA_LIST_DESCRIPTOR_INIT * sizeof(Self::Chunk) + padding

        // Lazily: the first push makes the block. Every AST node's annotation
        // list is built here and then handed the context's arena by
        // init_annotations (set_allocator), so an eager block, and the debug
        // line formatted for it whatever the log level, would cost a malloc, a free
        // and an f-string per node: ~7.5M of each on the self-host graph.
        self._owned_arena.init_lazy(arena_sz)
        self._arena = unsafe &self._owned_arena
    }

    // Move-only (the owned arena is). An owning list's _arena points into
    // itself, so the target re-points it at its own _owned_arena or it would
    // keep the source's: dangling once the source dies, and destroy() would
    // skip the arena it now holds. Slabs and the chunk table live in arena
    // blocks, not in the list, so they move as plain pointers. The source is
    // left an empty list over the arena it had (its own, emptied, or the
    // borrowed one): its destructor frees nothing and a push still works.
    @move fn ArenaList(self, other: Self) {
        var owned = other._arena == unsafe &other._owned_arena
        self._owned_arena = std::move(other._owned_arena)
        self._arena       = other._arena
        if owned {
            self._arena = unsafe &self._owned_arena
        }

        self._chunks      = other._chunks
        self._chunk_count = other._chunk_count
        self._total       = other._total
        self._chunk_cap   = other._chunk_cap
        self._slab_size   = other._slab_size

        other._chunks      = &null
        other._chunk_count = 0
        other._total       = 0
        other._chunk_cap   = 0
    }

    /// External-arena constructor does NOT own the arena.
    ///
    /// The caller guarantees the arena outlives this list.
    /// destroy() will NOT tear down the arena.
    /// Use when the list's contents need to outlive the list itself
    /// (e.g. AST node child arrays that live in the node arena).
    fn ArenaList(self, arena: *ArenaAllocator, slab_size: usize = 256) {
        self._slab_size = if slab_size > 0 => slab_size else => 256
        self._arena     = unsafe (arena as unsafe *ArenaAllocator)  ///< external not owned
    }

    pub fn set_allocator(self, arena: *ArenaAllocator, slab_size: usize = 256) {
        if self._total > 0 {
            kairo::std::ice_fail(
                "ArenaList::set_allocator: cannot switch allocator on non-empty list",
            )
        }

        if self._arena == unsafe &self._owned_arena {
            self._owned_arena.destroy()
        }

        self._chunks      = &null
        self._chunk_count = 0
        self._chunk_cap   = 0
        self._total       = 0
        self._slab_size   = if slab_size > 0 => slab_size else => 256
        self._arena       = unsafe (arena as unsafe *ArenaAllocator)
        // no allocation of descriptor table or slab here
    }

    pub fn has_allocator(const self) -> bool {
        return self._arena != &null
    }

    pub fn push(self, val: T) -> *T {
        self.ensure_space()
        var unsafe *chunk = unsafe &self._chunks[self._chunk_count - 1]
        var        dst    = unsafe &chunk->base[chunk->count]
        kairo::construct_at<T>(unsafe (dst as unsafe *void), std::move(val))

        chunk->count += 1
        self._total += 1
        return unsafe ((unsafe &chunk->base[chunk->count - 1]) as *T)
    }

    pub fn slot(self) -> *T {
        self.ensure_space()
        var unsafe *chunk = unsafe &self._chunks[self._chunk_count - 1]
        var        ptr    = unsafe &chunk->base[chunk->count]
        chunk->count += 1
        self._total += 1
        return unsafe (ptr as *T)
    }

    fn emplace(self) -> *T {
        self.ensure_space()
        var unsafe *chunk = unsafe &self._chunks[self._chunk_count - 1]
        var        slot   = unsafe &chunk->base[chunk->count]
        kairo::construct_at<T>(unsafe (slot as unsafe *void))
        chunk->count += 1
        self._total += 1
        return unsafe (slot as *T)
    }

    pub fn pop(self) -> T {
        if self._total == 0 {
            kairo::Logger::fatal(
                kairo::Logger::Stage::Driver,
                "ArenaList::pop: underflow on empty list",
            )

            kairo::std::ice_fail("ArenaList::pop: list is empty")
        }

        var unsafe *chunk = unsafe &self._chunks[self._chunk_count - 1]
        chunk->count -= 1
        self._total -= 1

        // Move out, then destroy the slot: a copy would leave the original
        // alive and never destroyed, and a move-only T (IntData and the other
        // Immediate payloads own a pointer) cannot be copied at all.
        var *slot = &chunk->base[chunk->count]
        var val   = std::move(*slot)
        eval if !is_trivially_destructible!(T) {
            __builtin_destruct_at<T>(unsafe (slot as *T))
        }

        if chunk->count == 0 && self._chunk_count > 1 {
            self._chunk_count -= 1
        }

        return val
    }

    /// The element at `idx`, which must exist: an index past the end is a
    /// fatal error, never a null (a caller that may run off the end tests
    /// size() first).
    pub fn get(const self, idx: usize) -> *T {
        if idx >= self._total {
            kairo::Logger::fatal(
                kairo::Logger::Stage::Driver,
                f"ArenaList::get: OOB idx={idx} size={self._total}",
            )

            kairo::std::ice_fail(
                f"ArenaList::get: index {idx} out of bounds (size={self._total})",
            )
        }

        var chunk  = idx / self._slab_size
        var offset = idx % self._slab_size
        return unsafe ((unsafe &self._chunks[chunk].base[offset]) as *T)
    }

    fn back(const self) -> *T? {
        if self._total == 0 {
            return null
        }

        var unsafe *chunk = unsafe &self._chunks[self._chunk_count - 1]
        return unsafe ((unsafe &chunk->base[chunk->count - 1]) as *T)
    }

    fn front(const self) -> *T? {
        if self._total == 0 {
            return null
        }

        return unsafe ((unsafe &self._chunks[0].base[0]) as *T)
    }

    /// Return a raw contiguous pointer to the first element.
    ///
    /// Only valid if slab_size >= total element count (single slab).
    /// Use freeze() for the safe multi-slab version that copies into
    /// a fresh contiguous block.
    fn raw(const self) -> unsafe *T {
        if self._chunk_count == 0 {
            return &null
        }

        return self._chunks[0].base
    }

    /// Copy all elements into a fresh contiguous block allocated
    /// from the given arena, then return a pointer to it.
    ///
    /// Use this to bake the list into an AST node's fixed array field:
    ///
    ///   node->stmts     = list.freeze(ctx->node_arena);
    ///   node->num_stmts = list.size();
    ///
    /// After freeze() the list can be destroyed or cleared the frozen
    /// array lives in the target arena and is independent of this list.
    pub fn freeze(const self, arena: *ArenaAllocator) -> unsafe *T {
        if self._total == 0 {
            return &null
        }

        var arr = unsafe (arena->alloc(self._total * sizeof(T), alignof(T)) as unsafe *T)

        var dst: usize = 0
        for var c: usize = 0; c < self._chunk_count; ++c {
            var unsafe *chunk = unsafe &self._chunks[c]
            __builtin_copy(
                unsafe ((arr + dst) as unsafe *u8),
                unsafe (chunk->base as unsafe *const u8),
                chunk->count * sizeof(T),
            )

            dst += chunk->count
        }

        return arr
    }

    pub fn size(const self) -> usize {
        return self._total
    }

    pub fn empty(const self) -> bool {
        return self._total == 0
    }

    pub fn clear(self) {
        // chunk storage is allocated lazily on first push clear() on a
        // never-pushed list must be a no-op, not a null write to _chunks[0].
        if self._chunks == &null || self._chunk_count == 0 {
            self._total = 0
            return
        }

        eval if !is_trivially_destructible!(T) {
            for var c: usize = 0; c < self._chunk_count; ++c {
                for var i: usize = 0; i < self._chunks[c].count; ++i {
                    __builtin_destruct_at<T>(
                        unsafe (unsafe &self._chunks[c].base[i] as *T),
                    )
                }
            }
        }

        self._chunks[0].count = 0
        self._chunk_count     = 1
        self._total           = 0
    }

    fn clear_zero(self) {
        self._total       = 0
        self._chunk_count = 0
        self._arena->reset()
        self.alloc_descriptor_table(ARENA_LIST_DESCRIPTOR_INIT)
        self.alloc_slab()
    }

    pub fn destroy(self) {
        eval if !is_trivially_destructible!(T) {
            for var c: usize = 0; c < self._chunk_count; ++c {
                for var i: usize = 0; i < self._chunks[c].count; ++i {
                    __builtin_destruct_at<T>(
                        unsafe (unsafe &self._chunks[c].base[i] as *T),
                    )
                }
            }
        }

        self._chunks      = &null
        self._chunk_count = 0
        self._chunk_cap   = 0
        self._total       = 0

        // only destroy if we own the arena
        if self._arena == unsafe &self._owned_arena {
            self._owned_arena.destroy()
        }

        self._arena = &null
    }

    fn op finally(self) {
        self.destroy()
    }

    /// Same as get(); kept for the callers that read better with it.
    pub fn at(const self, idx: usize) -> *T {
        return self.get(idx)
    }

    priv fn ensure_space(self) {
        if self._chunk_count == 0 {
            self.alloc_slab()
            return
        }

        var unsafe *chunk = unsafe &self._chunks[self._chunk_count - 1]
        if chunk->count < chunk->capacity {
            return
        }

        self.alloc_slab()
    }

    priv fn alloc_slab(self) {
        if self._chunk_count >= self._chunk_cap {
            var new_cap = if (self._chunk_cap > 0) => (self._chunk_cap * 2)
                          else => ARENA_LIST_DESCRIPTOR_INIT
            var unsafe *new_table = unsafe (self._arena->alloc(new_cap * sizeof(Self::Chunk), alignof(Self::Chunk)) as unsafe *Self::Chunk)

            if self._chunks != &null {
                __builtin_copy(
                    unsafe (new_table as unsafe *u8),
                    unsafe (self._chunks as unsafe *const u8),
                    self._chunk_count * sizeof(Self::Chunk),
                )
            }

            self._chunks    = new_table
            self._chunk_cap = new_cap
        }

        var base = unsafe (self._arena->alloc(self._slab_size * sizeof(T), alignof(T)) as unsafe *T)

        self._chunks[self._chunk_count] = Self::Chunk {
            base:     base,
            count:    0,
            capacity: self._slab_size,
        }

        self._chunk_count += 1
    }

    priv fn alloc_descriptor_table(self, cap: usize) {
        self._chunks = unsafe (self._arena->alloc(cap * sizeof(Self::Chunk), alignof(Self::Chunk)) as unsafe *Self::Chunk)
        self._chunk_cap   = cap
        self._chunk_count = 0
    }
}

// --- Test() ------------------------------------------------------------------
// Moves of a list: returned from a callee, pushed into a vector that then
// grows, assigned over a live list, and handed off through a pointer. Each
// moved list is pushed to afterwards, and every element counts its own
// destruction.

class ArenaListChecks {
    var failed: i32 = 0

    fn that(self, ok: bool, what: string) {
        if !ok {
            io::println(f"ArenaList: {what}")
            self.failed += 1
        }
    }
}

/// Counts its destructions into `hits`. A move leaves the source counting
/// nothing, so `hits` is the number of elements destroyed.
class ArenaListCounted {
    var hits:  *i32? = null
    var value: i32   = 0

    fn ArenaListCounted(self) = default

    fn ArenaListCounted(self, hits: *i32, value: i32) {
        self.hits  = hits
        self.value = value
    }

    @move
    fn ArenaListCounted(self, other: Self) {
        self.hits  = other.hits
        self.value = other.value
        other.hits = null
    }

    fn op finally(self) {
        var *h? = self.hits
        if h? {
            *h += 1
        }
    }
}

fn arena_list_test_owns(l: *ArenaList<ArenaListCounted>) -> bool {
    return l->_arena == unsafe &l->_owned_arena
}

fn arena_list_test_fill(l: *ArenaList<ArenaListCounted>, hits: *i32, from: i32, n: i32) {
    for var i: i32 = 0; i < n; ++i {
        l->push(ArenaListCounted(hits, from + i))
    }
}

fn arena_list_test_sum(l: *ArenaList<ArenaListCounted>) -> i32 {
    var sum: i32 = 0
    for var i: usize = 0; i < l->size(); ++i {
        sum += l->get(i)->value
    }

    return sum
}

/// Two candidates, so the returned list cannot be built in the caller's
/// place: the return moves it.
fn arena_list_test_make(hits: *i32, second: bool) -> ArenaList<ArenaListCounted> {
    var a = ArenaList<ArenaListCounted>(4)
    var b = ArenaList<ArenaListCounted>(4)
    arena_list_test_fill(&a, hits, 0, 10)
    arena_list_test_fill(&b, hits, 100, 10)
    if second {
        return b
    }

    return a
}

fn arena_list_test_returned(c: *ArenaListChecks) {
    var hits: i32 = 0
    {
        var l = arena_list_test_make(&hits, true)
        c->that(hits == 10, "the list the callee kept is destroyed there")
        c->that(
            arena_list_test_owns(&l),
            "a returned owning list points at its own arena",
        )

        c->that(
            l.size() == 10 && arena_list_test_sum(&l) == 1045,
            "a returned list keeps its elements",
        )

        arena_list_test_fill(&l, &hits, 200, 10)
        c->that(
            l.size() == 20 && arena_list_test_sum(&l) == 3090,
            "a returned list grows after the callee's frame is gone",
        )

        l.destroy()
        c->that(hits == 30, "destroy() destroys each element once")
        c->that(
            l._owned_arena.head == &null,
            "destroy() releases the arena the returned list owns",
        )
    }

    c->that(hits == 30, "the end of scope after destroy() destroys nothing")
}

fn arena_list_test_container(c: *ArenaListChecks) {
    var hits: i32 = 0
    {
        var v: [ArenaList<ArenaListCounted>] = []
        for var k: i32 = 0; k < 5; ++k {
            var l = ArenaList<ArenaListCounted>(4)
            arena_list_test_fill(&l, &hits, k * 100, 10)
            v.push(l)
        }

        c->that(hits == 0, "moving a list into a vector destroys no element")
        for var k: usize = 0; k < v.size(); ++k {
            var *l = &v[k]
            c->that(
                arena_list_test_owns(l),
                "a list moved into a growing vector points at its own arena",
            )

            arena_list_test_fill(l, &hits, 1000, 6)
            c->that(
                l->size() == 16,
                "a list in a vector grows after its source is gone",
            )
        }
    }

    c->that(
        hits == 80,
        "each element of each list in a vector is destroyed once",
    )
}

fn arena_list_test_assign(c: *ArenaListChecks) {
    var hits: i32 = 0
    {
        var a = ArenaList<ArenaListCounted>(4)
        arena_list_test_fill(&a, &hits, 0, 5)
        var b = ArenaList<ArenaListCounted>(4)
        arena_list_test_fill(&b, &hits, 10, 5)
        a = b
        c->that(
            hits == 5,
            "assigning over a list destroys its old elements once",
        )

        c->that(
            arena_list_test_owns(&a),
            "an assigned list points at its own arena",
        )

        arena_list_test_fill(&a, &hits, 20, 5)
        c->that(
            a.size() == 10 && arena_list_test_sum(&a) == 170,
            "an assigned list keeps the moved elements and grows",
        )
    }

    c->that(hits == 15, "each element is destroyed once after an assignment")
}

/// A hand-off through a pointer does not end the source, so its destructor
/// still runs at the end of the scope: it must destroy nothing the target
/// now holds.
fn arena_list_test_handoff(c: *ArenaListChecks) {
    var hits: i32 = 0
    {
        var src = ArenaList<ArenaListCounted>(4)
        arena_list_test_fill(&src, &hits, 0, 10)
        var *p  = &src
        var dst = std::move(*p)
        c->that(
            arena_list_test_owns(&dst) && dst._owned_arena.head != &null,
            "the target of a hand-off owns the source's blocks",
        )

        arena_list_test_fill(&dst, &hits, 10, 10)
        c->that(
            dst.size() == 20 && arena_list_test_sum(&dst) == 190,
            "the target of a hand-off grows",
        )
    }

    c->that(
        hits == 20,
        "after a hand-off each element is destroyed once, by the target",
    )
}

fn arena_list_test_borrowed(c: *ArenaListChecks) {
    var arena     = ArenaAllocator(64 * 1024)
    var *a        = &arena
    var hits: i32 = 0
    {
        var v: [ArenaList<ArenaListCounted>] = []
        var l                                = ArenaList<ArenaListCounted>(a, 4)
        arena_list_test_fill(&l, &hits, 0, 10)
        v.push(l)
        var *m = &v[0]
        c->that(
            m->_arena == unsafe (a as unsafe *ArenaAllocator),
            "a moved borrowing list keeps the borrowed arena",
        )

        arena_list_test_fill(m, &hits, 10, 10)
        c->that(arena_list_test_sum(m) == 190, "a moved borrowing list grows")
    }

    c->that(hits == 20, "each element of a borrowing list is destroyed once")
    c->that(
        arena.head != &null,
        "a borrowing list leaves the borrowed arena alive",
    )
}

pub fn Test() -> i32 {
    var checks = ArenaListChecks()
    arena_list_test_returned(&checks)
    arena_list_test_container(&checks)
    arena_list_test_assign(&checks)
    arena_list_test_handoff(&checks)
    arena_list_test_borrowed(&checks)
    return checks.failed
}
