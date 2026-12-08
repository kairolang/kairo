// StaticHeap at its edges. The static buffer here is smaller than a pool
// (16 bytes, or none at all), so the heap starts empty and its first
// request goes to the grow hook. The hook's region is too small for that
// request: the heap keeps the region and the request fails. A zero-byte
// request gets a real block of two words, at any alignment, freed with
// size 0. A region of exactly eight words is one block of two words. The
// largest block size is null on a small heap without a trap, and the
// hook is asked for it without the size wrapping; an aligned request past
// the largest block is null before the hook is asked.

import std::io

eval W:        usize = sizeof usize
eval GRAN:     usize = 2 * W
eval HDR:      usize = 2 * W
eval POOL_MIN: usize = 8 * W

@align(16) static small: [u8; 128]
@align(16) static exact: [u8; 64]
@align(16) static wide:  [u8; 4096]
static            calls: usize      = 0
static            asked: usize      = 0

// Hands out `small` once, then reports that no memory is left.
fn grow(min_bytes: usize) -> (unsafe *u8, usize) {
    calls += 1
    asked = min_bytes
    if calls > 1 {
        return (&null, 0)
    }

    return (unsafe &small[0], 128)
}

fn addr(p: unsafe *u8) -> usize = p as usize

fn inside(p: unsafe *u8, n: usize, lo: unsafe *u8, len: usize) -> bool {
    return addr(p) >= addr(lo) && addr(p) + n <= addr(lo) + len
}

// What the hook is asked for a request of `size` bytes at an alignment of
// at most two words: the block, three headers, one granule at each end.
fn min_bytes(size: usize) -> usize {
    return ((size + GRAN - 1) & ~(GRAN - 1)) + 3 * HDR + 2 * GRAN
}

fn main() -> i32 {
    var        bad = 0
    var unsafe *sm = unsafe &small[0]
    var unsafe *ex = unsafe &exact[0]

    if StaticHeap::alloc(1, 8) != &null || StaticHeap::live_blocks() != 0 || !StaticHeap::check() {
        io::println("a static buffer smaller than a pool served a request")
        bad += 1
    }

    // 200 bytes do not fit in 128 at either word size.
    StaticHeap::set_grow(grow)
    if StaticHeap::alloc(200, 8) != &null || calls != 1 || asked != min_bytes(200) {
        io::println(
            f"too small a region: hook called {calls} times, asked for {asked}",
        )

        bad += 1
    }

    var unsafe *s = StaticHeap::alloc(16, 8)
    if s == &null || !inside(s, 16, sm, 128) || calls != 1 {
        io::println("the hook's short region was not kept")
        bad += 1
    }

    // Two zero-byte blocks: distinct, aligned, two words each, no overlap.
    var unsafe *z0 = StaticHeap::alloc(0, 8)
    var unsafe *z1 = StaticHeap::alloc(0, 8)
    if z0 == &null || z1 == &null || z0 == z1 || addr(z0) % GRAN != 0 || addr(z1) % GRAN != 0 {
        io::println("alloc(0) did not give two real blocks")
        bad += 1
    } else {
        unsafe {
            for var i: usize = 0; i < GRAN; i++ {
                z0[i] = 0xAB
                z1[i] = 0xCD
            }

            for var i: usize = 0; i < GRAN; i++ {
                if z0[i] != 0xAB {
                    io::println("two zero-byte blocks overlap")
                    bad += 1
                    break
                }
            }
        }

        if StaticHeap::live_blocks() != 3 {
            io::println(f"{StaticHeap::live_blocks()} live blocks, 3 expected")
            bad += 1
        }

        StaticHeap::free(z0, 0, 8)
        StaticHeap::free(z1, 0, 8)
    }

    // Exactly eight words: the rounded-down copy is refused, the aligned one
    // is one block of two words, handed out first (a new block heads its
    // list) and alone.
    if StaticHeap::add_region(ex + 1, POOL_MIN) || !StaticHeap::add_region(ex, POOL_MIN) {
        io::println("add_region of eight words: wrong answer")
        bad += 1
    }

    var unsafe *e0 = StaticHeap::alloc(GRAN, 8)
    var unsafe *e1 = StaticHeap::alloc(1, 8)
    if addr(e0) != addr(ex) + 2 * HDR || (e1 != &null && inside(e1, 1, ex, 64)) {
        io::println("an eight-word region is not one two-word block")
        bad += 1
    }

    StaticHeap::free(e0, GRAN, 8)
    if e1 != &null {
        StaticHeap::free(e1, 1, 8)
    }

    // The largest block: null, and the hook asked for it plus the overhead.
    var bmax: usize = (1usize << (23 + 2 * W)) - GRAN
    var n           = calls
    if StaticHeap::alloc(bmax, 8) != &null || calls != n + 1 || asked != min_bytes(bmax) {
        io::println(
            f"alloc(largest): hook called {calls - n} times, asked for {asked}",
        )

        bad += 1
    }

    // Aligned to 4096: the largest that passes the size check reaches the
    // hook, one granule more is null without asking it. So is anything over
    // the largest block.
    n = calls
    var edge = bmax - 4096 - GRAN
    if StaticHeap::alloc(edge, 4096) != &null || calls != n + 1 || asked != min_bytes(bmax) {
        io::println(
            f"alloc(largest aligned): hook called {calls - n} times, asked for {asked}",
        )

        bad += 1
    }

    n = calls
    if StaticHeap::alloc(edge + 1, 4096) != &null
        || StaticHeap::alloc(bmax + 1, 8) != &null
        || StaticHeap::alloc(bmax, 4096) != &null
        || calls != n {
        io::println(f"an oversized request reached the hook: {calls - n} calls")
        bad += 1
    }

    // Zero bytes at every alignment up to 1024.
    if !StaticHeap::add_region(unsafe &wide[0], 4096) {
        io::println("add_region refused a good region")
        bad += 1
    }

    for var a: usize = 1; a <= 1024; a = a * 2 {
        var unsafe *z = StaticHeap::alloc(0, a)
        if z == &null || addr(z) % a != 0 || addr(z) % GRAN != 0 {
            io::println(f"alloc(0, {a}): bad block")
            bad += 1
        } else {
            StaticHeap::free(z, 0, a)
        }
    }

    StaticHeap::free(s, 16, 8)
    if StaticHeap::live_blocks() != 0 || !StaticHeap::check() {
        io::println("blocks left after freeing everything")
        bad += 1
    }

    io::println(if bad == 0 => "ok" else => "FAILED")
    return bad
}

// --- lit wiring ---
// RUN: rm -rf %t.d && rm -f %t.exe %t.o2.exe %t.none.exe
// RUN: %kairo %s -DKAIRO_STATIC_HEAP=16 -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -DKAIRO_STATIC_HEAP=16 -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s
// No static buffer at all.
// RUN: %kairo %s -DKAIRO_STATIC_HEAP=0 -o %t.none.exe --cache-dir %t.d
// RUN: %t.none.exe | %FileCheck %s
// CHECK: ok
// CHECK-NOT: FAILED
