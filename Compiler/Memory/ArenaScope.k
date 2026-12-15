/// --- The Kairo Project -------------------------- Memory/ArenaScope.k --- ///
///
///   ArenaScope: an ArenaAllocator as the allocator of a __builtin_set_scoped_allocator guard, so
///   a `[T]`, a string or a hash container built inside the scope takes its
///   storage from the arena.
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
ffi "c++" import "Native/Types.hh" // ice_fail

import Memory::ArenaAllocator::ArenaAllocator
import builtin::alloc_raw::__builtin_set_scoped_allocator
import builtin::base::alloc::{
    Global,
    ScopedFullAllocator,
}
import std::io

/// The builtin allocation family (`alloc_raw`, the containers) sends an
/// allocation to the innermost open allocator scope and finds a block's
/// allocator, to grow or free it, among the scopes open on the calling
/// thread, by address range. Three rules follow, and this file is built
/// around them.
///
/// A block stays routed after its scope closes:
///   A frame that closes with blocks still out is retired: it stays on the
///   thread's stack, so growing or dropping a container whose block lies in
///   the region reaches the region with no scope open, on the thread that
///   made the block. It goes through the functions of its slot
///   (ArenaRegionAlloc<N>), so a retired frame serves whatever region its
///   slot holds then: once the first region's scopes are all closed, another
///   region may take its slot, and a block of the first is then freed as a
///   no-op there, or grown by moving it into the new region. A retired range
///   ends when a scope of another allocator opens over it, or the global
///   allocator hands out or takes back a block over it. Blocks freed on
///   another thread go by that thread's stack, so a container that keeps a
///   region block stays on the thread that holds the region.
///   An empty container owns no block: created inside a scope and first
///   filled after it closed, its block comes from the allocator in effect at
///   that fill, not from the region.
///
/// A scope's range is fixed when it opens:
///   An ArenaAllocator's blocks are scattered and more are added as it
///   grows, so the arena as a whole has no range. An ArenaRegion is one
///   span of fixed capacity carved out of the arena: its range is exact,
///   belongs to nothing else, and does not change. A request the span cannot
///   hold is served by the global allocator and counted (spilled()): that
///   block lies outside the range, so every later growth and free of it
///   reaches the global allocator from any thread, with or without a scope.
///   It is freed when its container is dropped and leaks when it never is.
///
/// A scope's alloc gets no pointer:
///   A container that grows under a nested scope asks the frame owning its
///   block for the new one, with a size and an alignment only. One allocator
///   type serving two regions could not tell them apart there, so each open
///   region has an allocator type of its own: ArenaRegionAlloc<N>, N the
///   region's slot on this thread. A thread holds at most ARENA_SCOPE_SLOTS
///   different regions open at once; one region may be opened any number of
///   times, nested in itself or in others.
///
/// Inside the span:
///   alloc    bumps. Arena memory is not zero; alloc_zeroed clears it.
///   free     takes back the newest block (the one that ends at the bump
///            pointer), so frees in reverse order of allocation return their
///            bytes; any other free is a no-op and the bytes stay used until
///            the arena is reset or destroyed.
///   resize   grows or shrinks the newest block in place; shrinks any other
///            block by leaving it as it is.
///   realloc  resize, else a new block, a copy, and the old block abandoned.
///   A container that is the newest block of its region grows without
///   moving; one that is not abandons a block on every growth.
///
/// Everything allocated through the builtin family on the thread while an
/// ArenaScope is open comes from the region: temporaries, the elements'
/// own blocks (the strings of a `[string]`), an object made with `@create`,
/// the first block of a container that lives elsewhere. Whatever is still
/// owned outside the arena when the scope closes keeps its region block, and
/// growing it later abandons that block in the region: a string stored in a
/// longer-lived table, a diagnostic's text, a cache filled on first use. It
/// dangles once the arena is reset or destroyed. So a scope belongs around
/// the statements that fill arena-owned containers, not around a phase, and
/// code that must allocate for a longer-lived owner inside one names its
/// allocator (`@create(in: Global)`, as ArenaAllocator does for its block
/// records).
///
/// Thread safety:
///   A region has no lock: one thread opens and uses it at a time. Carving
///   goes through ArenaAllocator::alloc, so it takes a shared() arena's
///   mutex; threads sharing an arena carve a region each. A scope routes
///   blocks only on the thread that opened it.
///
/// Lifetime:
///   The region and its span are arena memory: reset(), reset_fast() and
///   destroy() on the arena end the region: no scope over it may be open
///   then, and no container may still own a block of it, since a retired
///   frame would send that block's growth or drop into freed memory.

/// Regions one thread may hold open at once.
pub eval ARENA_SCOPE_SLOTS: usize = 4

/// Alignment of a region's span: ArenaBlock's, a cache line.
eval ARENA_REGION_ALIGN: usize = 64

/// One fixed span of an ArenaAllocator that scopes allocate from.
pub class ArenaRegion {
    var lo:       unsafe *u8 = &null
    var hi:       unsafe *u8 = &null
    var cur:      unsafe *u8 = &null
    var spilled_: usize      = 0

    /// A region of `bytes` in `arena`, which owns it and its span.
    pub static fn carve(arena: *ArenaAllocator, bytes: usize) -> *ArenaRegion {
        var unsafe *r   = arena->create<ArenaRegion>()
        var unsafe *mem = unsafe (arena->alloc(bytes, ARENA_REGION_ALIGN) as unsafe *u8)

        r->lo  = mem
        r->hi  = mem + bytes
        r->cur = mem
        // create() never returns null: an arena that runs out takes a new block.
        return unsafe (r as *ArenaRegion)
    }

    /// True when `p` lies in the span.
    pub fn holds(const self, p: unsafe *const u8) -> bool {
        return (p as usize) >= (self.lo as usize) && (p as usize) < (self.hi as usize)
    }

    /// Bytes of the span below the bump pointer.
    pub fn used(const self) -> usize {
        return (self.cur as usize) - (self.lo as usize)
    }

    pub fn capacity(const self) -> usize {
        return (self.hi as usize) - (self.lo as usize)
    }

    /// Requests the span could not hold, served by the global allocator.
    pub fn spilled(const self) -> usize {
        return self.spilled_
    }

    fn alloc(self, size: usize, align: usize) -> unsafe *u8 {
        var at = ((self.cur as usize) + align - 1) & ~(align - 1)
        if at + size > (self.hi as usize) {
            ++self.spilled_
            return Global::alloc(size, align)
        }

        var unsafe *p = self.lo + (at - (self.lo as usize))
        self.cur = p + size
        return p
    }

    /// The block that ends at the bump pointer is the newest: every other
    /// block ends before a later one starts.
    fn free(self, ptr: unsafe *u8, size: usize) {
        if ptr + size == self.cur {
            self.cur = ptr
        }
    }

    fn resize(self, ptr: unsafe *u8, old_size: usize, new_size: usize) -> bool {
        if ptr + old_size == self.cur && (ptr as usize) + new_size <= (self.hi as usize) {
            self.cur = ptr + new_size
            return true
        }

        return new_size <= old_size
    }

    fn realloc(self,
               ptr:      unsafe *u8,
               old_size: usize,
               new_size: usize,
               align:    usize) -> unsafe *u8 {
        if self.resize(ptr, old_size, new_size) {
            return ptr
        }

        var unsafe *n = self.alloc(new_size, align)
        if n == &null {
            return &null
        }

        __builtin_copy(
            unsafe (n as unsafe *u8),
            unsafe (ptr as unsafe *const u8),
            old_size,
        )

        // Takes the old block back when the new one spilled and the old one
        // is still the newest.
        self.free(ptr, old_size)
        return n
    }
}

/// The region each slot serves on this thread, and how many scopes over it
/// are open. A slot with no open scope is free; its pointer is stale, which
/// is why the table holds raw pointers.
thread arena_slot_region: [unsafe *ArenaRegion; ARENA_SCOPE_SLOTS]
thread arena_slot_opens:  [usize; ARENA_SCOPE_SLOTS]

/// The scoped allocator of slot `N`: every entry point goes to the region the
/// slot holds. One type per slot gives each open region its own functions in
/// the scope stack, so a block is grown by the region that owns it.
pub class <eval N: usize> ArenaRegionAlloc impl ScopedFullAllocator {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        return arena_slot_region[N]->alloc(size, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        var unsafe *p = arena_slot_region[N]->alloc(size, align)
        if p != &null {
            __builtin_set_mem(unsafe (p as unsafe *u8), 0, size)
        }

        return p
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        arena_slot_region[N]->free(ptr, size)
    }

    pub static fn resize(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> bool {
        return arena_slot_region[N]->resize(ptr, old_size, new_size)
    }

    pub static fn realloc(ptr:      unsafe *u8,
                          old_size: usize,
                          new_size: usize,
                          align:    usize) -> unsafe *u8 {
        return arena_slot_region[N]->realloc(ptr, old_size, new_size, align)
    }

    /// The bump pointer is not a mark to rewind to: blocks made inside the
    /// scope outlive it.
    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(mark: usize) { }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        return (arena_slot_region[N]->lo, arena_slot_region[N]->hi)
    }
}

/// Where the next ArenaPass scope puts its empty range.
thread arena_pass_at: unsafe *u8 = &null

/// The global allocator as a scoped one, owning no address: opened above a
/// region's scope it sends new allocations to the global allocator while the
/// region's frame below keeps growing and freeing the region's blocks.
pub class ArenaPass impl ScopedFullAllocator {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        return Global::alloc(size, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Global::alloc_zeroed(size, align)
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        Global::free(ptr, size, align)
    }

    pub static fn resize(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> bool {
        return Global::resize(ptr, old_size, new_size, align)
    }

    pub static fn realloc(ptr:      unsafe *u8,
                          old_size: usize,
                          new_size: usize,
                          align:    usize) -> unsafe *u8 {
        return Global::realloc(ptr, old_size, new_size, align)
    }

    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(mark: usize) { }

    /// Empty, at the end of the region below: an empty range at address 0
    /// would stretch the scope stack's bounding box over the whole heap and
    /// send every free through its scan.
    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        return (arena_pass_at, arena_pass_at)
    }
}

// Named, because the seed reads `__builtin_set_scoped_allocator<ArenaRegionAlloc<0>>?` as a
// nullable argument.
type ArenaSlotScope0 = __builtin_set_scoped_allocator<ArenaRegionAlloc<0>>
type ArenaSlotScope1 = __builtin_set_scoped_allocator<ArenaRegionAlloc<1>>
type ArenaSlotScope2 = __builtin_set_scoped_allocator<ArenaRegionAlloc<2>>
type ArenaSlotScope3 = __builtin_set_scoped_allocator<ArenaRegionAlloc<3>>
type ArenaPassScope  = __builtin_set_scoped_allocator<ArenaPass>

/// One open scope over a region: the slot it took and that slot's
/// __builtin_set_scoped_allocator guard. A region already open on this thread reuses its slot, so
/// its nested scopes share one range and one set of functions, which is the
/// one overlap the scope stack accepts.
class ArenaRegionFrame {
    var slot: usize            = ARENA_SCOPE_SLOTS
    var s0:   ArenaSlotScope0? = null
    var s1:   ArenaSlotScope1? = null
    var s2:   ArenaSlotScope2? = null
    var s3:   ArenaSlotScope3? = null

    fn open(self, region: *ArenaRegion) {
        var unsafe *raw  = unsafe (region as unsafe *ArenaRegion)
        var        spare = ARENA_SCOPE_SLOTS
        var        k     = ARENA_SCOPE_SLOTS
        for var i: usize = 0; i < ARENA_SCOPE_SLOTS; ++i {
            if arena_slot_opens[i] != 0 {
                if arena_slot_region[i] == raw {
                    k = i
                }
            } else if spare == ARENA_SCOPE_SLOTS {
                spare = i
            }
        }

        if k == ARENA_SCOPE_SLOTS {
            if spare == ARENA_SCOPE_SLOTS {
                kairo::std::ice_fail(
                    "ArenaScope: more than ARENA_SCOPE_SLOTS regions open on one thread",
                )
            }

            k                    = spare
            arena_slot_region[k] = raw
        }

        arena_slot_opens[k] += 1
        self.slot = k

        // The slot holds the region before its scope opens: the scope reads
        // range() as it does.
        if k == 0 {
            self.s0 = ArenaSlotScope0()
        } else if k == 1 {
            self.s1 = ArenaSlotScope1()
        } else if k == 2 {
            self.s2 = ArenaSlotScope2()
        } else {
            self.s3 = ArenaSlotScope3()
        }
    }

    fn close(self) {
        if self.slot == ARENA_SCOPE_SLOTS {
            return
        }

        self.s0 = null
        self.s1 = null
        self.s2 = null
        self.s3 = null

        arena_slot_opens[self.slot] -= 1
        self.slot = ARENA_SCOPE_SLOTS
    }
}

/// Opens `region` for the rest of the enclosing block: every allocation
/// through the builtin family on this thread comes from it until the guard
/// is destroyed. Scopes close in reverse order of opening.
pub class ArenaScope {
    var frame: ArenaRegionFrame

    pub fn ArenaScope(self, region: *ArenaRegion) {
        self.frame.open(region)
    }

    // The guard is the scope's place in the thread's stack: it does not
    // leave the block that opened it.
    @copy
    fn ArenaScope(self, const other: Self) = delete

    @move
    fn ArenaScope(self, other: Self) = delete

    fn op finally (self) {
        self.frame.close()
    }
}

/// Keeps `region` known to this thread for the rest of the enclosing block
/// without allocating from it: new allocations go to the global allocator,
/// and a container whose block lies in the region grows inside it and is
/// freed to it. An ArenaScope nested in the hold fills from the region.
///
/// For an owner whose containers keep growing after they were filled: the
/// hold spans the owner's life on this thread, its drop included.
///
/// While any scope is open, every allocation and free on the thread takes
/// the scoped path (an indirect call, a range test) instead of the inlined
/// global one.
pub class ArenaHold {
    var frame: ArenaRegionFrame
    var pass:  ArenaPassScope?  = null

    pub fn ArenaHold(self, region: *ArenaRegion) {
        self.frame.open(region)
        arena_pass_at = region->hi
        self.pass     = ArenaPassScope()
    }

    @copy
    fn ArenaHold(self, const other: Self) = delete

    @move
    fn ArenaHold(self, other: Self) = delete

    fn op finally (self) {
        self.pass = null
        self.frame.close()
    }
}

// --- Test() ------------------------------------------------------------------
// A vector that still owns a region block is declared after the guard it
// depends on, or gives the block back inside a scope: dropped with no scope
// over the region open, its block would go to the global allocator.

class ArenaScopeChecks {
    var failed: i32 = 0

    fn that(self, ok: bool, what: string) {
        if !ok {
            io::println(f"ArenaScope: {what}")
            self.failed += 1
        }
    }
}

/// Not trivially relocatable: its vector grows by asking the owning frame
/// for a block and moving into it, the path that carries no pointer.
class ArenaScopePinned {
    var v: i32

    fn ArenaScopePinned(self, v: i32) {
        self.v = v
    }

    @move
    pub fn ArenaScopePinned(self, other: Self) {
        self.v = other.v
    }
}

fn arena_test_at(const v: [i32]) -> unsafe *const u8 {
    var *d? = v.data()
    if d? {
        unsafe {
            return d as unsafe *const u8
        }
    }

    return &null
}

fn arena_test_at_pinned(const v: [ArenaScopePinned]) -> unsafe *const u8 {
    var *d? = v.data()
    if d? {
        unsafe {
            return d as unsafe *const u8
        }
    }

    return &null
}

fn arena_test_sum(const v: [i32]) -> i64 {
    var sum: i64 = 0
    for var i: usize = 0; i < v.size(); ++i {
        sum += v[i]
    }

    return sum
}

fn arena_test_fill(v: *[i32], region: *ArenaRegion, n: i32) {
    var s = ArenaScope(region)
    for var i: i32 = 0; i < n; ++i {
        v->push(i)
    }
}

fn arena_test_release(v: *[i32], region: *ArenaRegion) {
    var s = ArenaScope(region)
    v->clear()
    v->shrink_to_fit()
}

/// Built, grown and dropped inside one scope.
fn arena_test_inside(c: *ArenaScopeChecks, region: *ArenaRegion) {
    var before       = region->used()
    var s            = ArenaScope(region)
    var v:     [i32] = []
    v.push(0)

    var unsafe *first = arena_test_at(v)
    c->that(
        region->holds(first),
        "a vector pushed inside the scope is in the region",
    )

    for var i: i32 = 1; i < 1000; ++i {
        v.push(i)
    }

    c->that(arena_test_at(v) == first, "the newest block grows in place")

    var w: [i32] = []
    w.push(7)
    for var i: i32 = 1000; i < 3000; ++i {
        v.push(i)
    }

    var unsafe *moved = arena_test_at(v)
    c->that(
        region->holds(moved) && moved != first,
        "a block that is not the newest moves inside the region",
    )

    c->that(arena_test_sum(v) == 4498500, "the elements survive growth")
    c->that(
        region->holds(arena_test_at(w)),
        "a second vector is in the region too",
    )

    c->that(region->used() > before, "the region's bump pointer moved")
    c->that(region->spilled() == 0, "nothing spilled")
}

/// Filled in one scope, grown in a later one over the same region.
fn arena_test_reopened(c: *ArenaScopeChecks, region: *ArenaRegion) {
    var v: [i32] = []
    arena_test_fill(&v, region, 4)
    c->that(
        region->holds(arena_test_at(v)),
        "the block stays in the region after the scope closes",
    )

    c->that(arena_test_sum(v) == 6, "and reads back with no scope open")

    arena_test_fill(&v, region, 1000)
    c->that(
        region->holds(arena_test_at(v)),
        "grown in a later scope over the same region, it is still in the region",
    )

    c->that(
        v.size() == 1004 && arena_test_sum(v) == 499506,
        "the elements survive it",
    )

    arena_test_release(&v, region)
    c->that(v.capacity() == 0, "the block went back inside a scope")
}

/// Grown outside the scope that filled it, under a hold.
fn arena_test_hold(c: *ArenaScopeChecks, region: *ArenaRegion) {
    var hold       = ArenaHold(region)
    var g:   [i32] = []
    g.push(1)
    c->that(
        !region->holds(arena_test_at(g)),
        "under a hold a new vector is global",
    )

    var v: [i32] = []
    arena_test_fill(&v, region, 4)
    c->that(
        region->holds(arena_test_at(v)),
        "a scope nested in the hold fills from the region",
    )

    for var i: i32 = 0; i < 1000; ++i {
        v.push(i)
        g.push(i)
    }

    c->that(
        region->holds(arena_test_at(v)),
        "grown under the hold after its scope closed, it is still in the region",
    )

    c->that(!region->holds(arena_test_at(g)), "the global vector stays global")
    c->that(
        arena_test_sum(v) == 499506 && arena_test_sum(g) == 499501,
        "both keep their elements",
    )
}

fn arena_test_make_empty(region: *ArenaRegion) -> [i32] {
    var s        = ArenaScope(region)
    var v: [i32] = []
    return v
}

/// Created empty inside a scope, first filled after it: an empty vector
/// owns no block, so the fill takes the allocator in effect then.
fn arena_test_late_fill(c: *ArenaScopeChecks, region: *ArenaRegion) {
    var v = arena_test_make_empty(region)
    v.push(5)
    c->that(
        !region->holds(arena_test_at(v)),
        "a vector made empty in a scope and filled after it is global",
    )
}

fn arena_test_grow_under(c:     *ArenaScopeChecks,
                         v:     *[ArenaScopePinned],
                         owner: *ArenaRegion,
                         inner: *ArenaRegion) {
    var used = inner->used()
    var s    = ArenaScope(inner)
    for var i: i32 = 0; i < 100; ++i {
        v->push(ArenaScopePinned(i))
    }

    c->that(
        owner->holds(arena_test_at_pinned(*v)),
        "grown under another region's scope, a block stays in its own region",
    )

    c->that(inner->used() == used, "the inner region gave it nothing")
}

/// Two regions nested, and one nested in itself across the other.
fn arena_test_nested(c: *ArenaScopeChecks, outer: *ArenaRegion, inner: *ArenaRegion) {
    var s                     = ArenaScope(outer)
    var v: [ArenaScopePinned] = []
    v.push(ArenaScopePinned(-1))
    arena_test_grow_under(c, &v, outer, inner)

    var again = ArenaScope(outer)
    for var i: i32 = 0; i < 100; ++i {
        v.push(ArenaScopePinned(i))
    }

    c->that(
        outer->holds(arena_test_at_pinned(v)),
        "a region opened again inside itself still serves its blocks",
    )

    c->that(
        v.size() == 201 && v[0].v == -1 && v[200].v == 99,
        "the elements survive the moves",
    )
}

/// A request the span cannot hold is the global allocator's.
fn arena_test_spill(c: *ArenaScopeChecks, small: *ArenaRegion) {
    var s        = ArenaScope(small)
    var v: [i32] = []
    for var i: i32 = 0; i < 1000; ++i {
        v.push(i)
    }

    c->that(small->spilled() != 0, "a request past the span is counted")
    c->that(!small->holds(arena_test_at(v)), "and its block is global")
    c->that(arena_test_sum(v) == 499500, "the elements survive the spill")
}

fn arena_test_take_block(other: *ArenaAllocator, region: *ArenaRegion) {
    var s = ArenaScope(region)
    other->alloc(64, 8)
}

/// An arena that takes its first block while a scope is open, and is
/// destroyed after the scope closed: the block's record is not the region's.
fn arena_test_arena_inside(c: *ArenaScopeChecks, region: *ArenaRegion) {
    var other = ArenaAllocator(64 * 1024)
    var used  = region->used()
    arena_test_take_block(&other, region)
    c->that(
        region->used() == used,
        "an arena that takes a block under a scope allocates nothing from the region",
    )
}

pub fn Test() -> i32 {
    var checks  = ArenaScopeChecks()
    var arena   = ArenaAllocator(1024 * 1024)
    var *region = ArenaRegion::carve(&arena, 256 * 1024)
    var *second = ArenaRegion::carve(&arena, 64 * 1024)
    var *small  = ArenaRegion::carve(&arena, 256)

    checks.that(
        region->capacity() == 256 * 1024 && arena.capacity() >= 320 * 1024,
        "a region's span is the arena's memory",
    )

    checks.that(
        !region->holds(unsafe (second->lo as unsafe *const u8)),
        "two regions of one arena do not overlap",
    )

    arena_test_inside(&checks, region)
    arena_test_reopened(&checks, region)
    arena_test_hold(&checks, region)
    arena_test_late_fill(&checks, region)
    arena_test_nested(&checks, region, second)
    arena_test_spill(&checks, small)
    arena_test_arena_inside(&checks, region)
    checks.that(
        region->spilled() == 0 && second->spilled() == 0,
        "only the small region spilled",
    )

    return checks.failed
}
