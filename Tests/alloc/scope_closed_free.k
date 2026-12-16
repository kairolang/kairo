import builtin::base::alloc::*
import std::io::println

// Two allocators over disjoint halves of one static pool. Slots hands out
// 64-byte slots and its free does real work: the slot goes on a free list
// and the next allocation takes it back. Bump's free is a no-op that only
// counts. Both count every call that reaches them.
static pool: [u8; 65536]

eval HALF: usize = 32768
eval SLOT: usize = 64

static slot_next: usize = 0
static slot_list: usize = 0 // offset + 1 of the first free slot, 0: none
static bump_cur:  usize = 0

static s_allocs:   i32 = 0
static s_frees:    i32 = 0
static s_reallocs: i32 = 0
static b_allocs:   i32 = 0
static b_frees:    i32 = 0
static b_reallocs: i32 = 0

fn base(k: usize) -> unsafe *u8 {
    unsafe {
        return (&pool[0] as unsafe *u8) + k * HALF
    }
}

fn in_half(k: usize, p: unsafe *const u8) -> bool {
    var a  = p as usize
    var lo = base(k) as usize
    return a >= lo && a < lo + HALF
}

fn check(c: bool, what: string) {
    if !c {
        println(f"FAIL: {what}")
        __builtin_abort()
    }
}

class Slots {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        check(size <= SLOT && align <= SLOT, "Slots serves one slot at most")
        s_allocs += 1
        if slot_list != 0 {
            var at = slot_list - 1
            unsafe {
                slot_list = *((base(0) + at) as unsafe *usize)
            }

            return base(0) + at
        }

        var at = slot_next
        check(at + SLOT <= HALF, "Slots is full")
        slot_next = at + SLOT
        return base(0) + at
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        check(in_half(0, ptr), "Slots freed a block it does not own")
        s_frees += 1
        unsafe {
            *(ptr as unsafe *usize) = slot_list
        }

        slot_list = ((ptr as usize) - (base(0) as usize)) + 1
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return n <= SLOT
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        check(in_half(0, ptr), "Slots moved a block it does not own")
        s_reallocs += 1
        if n <= SLOT {
            return ptr
        }

        return &null
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Slots::alloc(size, align)
    }

    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(m: usize) { }
    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        return (base(0), base(0) + HALF)
    }
}

class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = align_up(bump_cur, align)
        check(at + size <= HALF, "Bump is full")
        bump_cur = at + size
        b_allocs += 1
        return base(1) + at
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        check(in_half(1, ptr), "Bump freed a block it does not own")
        b_frees += 1
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return n <= o
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        check(in_half(1, ptr), "Bump moved a block it does not own")
        b_reallocs += 1
        return realloc_by_copy<Bump>(ptr, o, n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Bump::alloc(size, align)
    }

    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(m: usize) { }
    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        return (base(1), base(1) + HALF)
    }
}

// A block made inside a scope and handed out of it as an address: the
// pointer outlives the scope on purpose.
@set_scoped_allocator(Slots)
fn slots_block(n: usize) -> usize {
    return addr(@alloc(size: n, align: 8))
}

@set_scoped_allocator(Bump)
fn bump_block(n: usize) -> usize {
    return addr(@alloc(size: n, align: 8))
}

fn addr(p: unsafe *u8) -> usize {
    return p as usize
}

fn ptr(a: usize) -> unsafe *u8 {
    unsafe {
        return a as unsafe *u8
    }
}

fn from_slots(n: usize) -> unsafe *u8 {
    return ptr(slots_block(n))
}

fn from_bump(n: usize) -> unsafe *u8 {
    return ptr(bump_block(n))
}

// No attribute: called from a scope, it allocates from the caller's.
fn helper(n: usize) -> unsafe *u8 {
    return @alloc(size: n, align: 8)
}

// f opens Slots and calls helper and from_bump: helper's block is Slots',
// from_bump's is Bump's and its scope closes inside f. Both blocks are
// freed after both scopes closed; the Bump block is also checked while
// Slots is still open.
static nested_bump: usize = 0
@set_scoped_allocator(Slots)
fn f() -> usize {
    var unsafe *mine   = helper(16)
    var unsafe *theirs = from_bump(32)
    check(in_half(0, mine), "helper allocates from its caller's scope")
    check(in_half(1, theirs), "from_bump allocates from its own scope")
    var before = b_frees
    @free(size: 32, align: 8) theirs
    check(
        b_frees == before + 1,
        "a block of a closed inner scope reaches it while an outer scope is open",
    )

    var unsafe *again = from_bump(24)
    nested_bump = again as usize
    return mine as usize
}

fn main() -> i32 {
    // Made in a scope, freed after it: Slots' free runs and its work shows,
    // the next Slots allocation takes the slot back.
    var unsafe *p = from_slots(24)
    check(in_half(0, p) && s_allocs == 1, "the block came from Slots")
    @free(size: 24, align: 8) p
    check(
        s_frees == 1,
        "a block freed after its scope closed reaches its allocator's free",
    )

    var unsafe *q = from_slots(40)
    check(q == p, "Slots' free did its work: the slot was reused")
    @free(size: 40, align: 8) q
    check(s_frees == 2, "the second block reached Slots too")

    // A no-op free is still called.
    var unsafe *r = from_bump(48)
    check(in_half(1, r) && b_allocs == 1, "the block came from Bump")
    @free(size: 48, align: 8) r
    check(
        b_frees == 1,
        "a no-op free is called for a block freed after its scope closed",
    )

    // Nested: f calls helper (f's allocator) and from_bump (its own).
    var sf = s_frees
    var bf = b_frees
    @free(size: 16, align: 8) (ptr(f()))
    check(
        s_frees == sf + 1,
        "the block helper made under f's scope goes back to Slots",
    )

    @free(size: 24, align: 8) (ptr(nested_bump))
    check(
        b_frees == bf + 2,
        "a block of a scope nested in a closed one goes back to it",
    )

    // Resized after its scope closed: the allocator that made it resizes
    // and frees it.
    var unsafe *g = from_bump(16)
    unsafe {
        *(g as unsafe *u64) = 0x1122334455667788u64
    }

    var        ba = b_allocs
    var unsafe *h = @resize(size: 16, new_size: 256, align: 8) g
    check(
        h != &null && in_half(1, h),
        "a resize after the scope closed stays with Bump",
    )

    check(b_reallocs == 1 && b_allocs == ba + 1, "Bump's realloc ran")
    unsafe {
        check(
            *(h as unsafe *u64) == 0x1122334455667788u64,
            "the bytes moved with the block",
        )
    }

    var bf2 = b_frees
    @free(size: 256, align: 8) h
    check(b_frees == bf2 + 1, "the resized block is freed to Bump")
    var unsafe *k  = from_slots(8)
    var        sr  = s_reallocs
    var unsafe *k2 = @resize(size: 8, new_size: 64, align: 8) k
    check(k2 == k && s_reallocs == sr, "Slots resized the block in place")
    var sf2 = s_frees
    @free(size: 64, align: 8) k2
    check(s_frees == sf2 + 1, "the resized Slots block is freed to Slots")

    // Opened again: the new scope takes over the block left by the last
    // one, and frees it to the same allocator.
    var unsafe *o  = from_slots(8)
    var        sf3 = s_frees
    from_slots_and_free(o)
    check(
        s_frees == sf3 + 1,
        "a scope over the same allocator frees an earlier scope's block",
    )

    lanes()
    plain_free(@alloc(size: 24, align: 8))

    // Every scoped block is back: global blocks never reach either allocator.
    var sa  = s_allocs
    var sfr = s_frees
    var bb  = b_allocs
    var bfr = b_frees
    for var i = 0; i < 1000; i += 1 {
        var unsafe *x = @alloc(size: ((i % 50) * 16 + 8) as usize, align: 8)
        check(
            !in_half(0, x) && !in_half(1, x),
            "with no scope open blocks are global",
        )

        @free(size: ((i % 50) * 16 + 8) as usize, align: 8) x
    }

    check(
        s_allocs == sa && s_frees == sfr && b_allocs == bb && b_frees == bfr,
        "global blocks reach neither allocator",
    )

    println("ok")
    return 0
}

@set_scoped_allocator(Slots)
fn from_slots_and_free(o: unsafe *u8) {
    @free(size: 8, align: 8) o
}

// One allocator over eight lanes: range() follows `lane`, so each scope is a
// different range with the same functions. Eight blocks left out of eight
// closed scopes, freed in another order, each reach the lane that made it.
static lane:       usize      = 0
static lane_cur:   [usize; 8]
static lane_frees: [i32; 8]
static lane_buf:   [u8; 8192]

fn lane_base(k: usize) -> unsafe *u8 {
    unsafe {
        return (&lane_buf[0] as unsafe *u8) + k * 1024
    }
}

class Lanes {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = align_up(lane_cur[lane], align)
        lane_cur[lane] = at + size
        return lane_base(lane) + at
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        var k = ((ptr as usize) - (lane_base(0) as usize)) / 1024
        check(k < 8, "Lanes freed a block it does not own")
        lane_frees[k] += 1
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return n <= o
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return realloc_by_copy<Lanes>(ptr, o, n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Lanes::alloc(size, align)
    }

    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(m: usize) { }
    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        return (lane_base(lane), lane_base(lane) + 1024)
    }
}

@set_scoped_allocator(Lanes)
fn lane_block() -> usize {
    return addr(@alloc(size: 16, align: 8))
}

fn lanes() {
    var blocks: [usize; 8]
    for var k: usize = 0; k < 8; k += 1 {
        lane      = k
        blocks[k] = lane_block()
    }

    // Lane 3 opened again while its block is out: the new scope takes it over.
    lane = 3
    from_lane_and_free(blocks[3])
    check(
        lane_frees[3] == 1,
        "a scope reopened over a lane frees that lane's earlier block",
    )

    for var k: usize = 0; k < 8; k += 1 {
        var j = (k * 5 + 1) % 8
        if j != 3 {
            @free(size: 16, align: 8) (ptr(blocks[j]))
        }
    }

    for var k: usize = 0; k < 8; k += 1 {
        check(lane_frees[k] == 1, f"lane {k}'s block went back to lane {k}")
    }
}

@set_scoped_allocator(Lanes)
fn from_lane_and_free(b: usize) {
    @free(size: 16, align: 8) (ptr(b))
}

// With no scope open, free_raw is one test of the scope stack and the
// global heap's free.
@no_inline
fn plain_free(p: unsafe *u8) {
    @free(size: 24, align: 8) p
}

// --- lit wiring -----------------------------------------------------------
// A block made in an allocator scope and still out when the scope closes
// stays that allocator's: freed or resized after the scope closed, it goes
// to the allocator's own free, resize and realloc, whether the free does
// real work (Slots takes the slot back) or nothing (Bump only counts). A
// callee with no attribute allocates from its caller's scope; a block of an
// inner scope that closed reaches it while the outer one is still open; a
// scope opened again over the same allocator frees an earlier scope's block;
// eight closed scopes of one allocator over eight ranges are routed apart.
// With no scope open, free_raw stays one test of the scope stack in front of
// the global heap's free.
// REQUIRES: clang
// RUN: rm -rf %t.d %t.o2 %t.ir %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.o2
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.ir
// RUN: %FileCheck %s --check-prefix=FAST < %t.ir/scope_closed_free.ll
// CHECK: ok
// FAST-LABEL: define {{.*}}10plain_freeEPh(
// FAST:       @llvm.threadlocal.address.p0(ptr {{.*}}@_ZN7builtin9alloc_raw9scope_topE)
// FAST-NOT:   call
// FAST:       icmp eq ptr
// FAST-NOT:   call
// FAST:       call void @mi_free_small_nonnull(ptr
// FAST-NOT:   call
// FAST:       call void @_ZN7builtin9alloc_raw11free_scopedEPhmm(
// FAST-NOT:   call
// FAST:       ret void
