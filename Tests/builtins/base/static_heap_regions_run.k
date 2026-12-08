// StaticHeap takes more memory two ways: add_region, called by the program,
// and the grow hook, called by the heap when a request fits nowhere and
// before that request fails. The static buffer is 4 KiB here; a request too
// large for it is null until a region is added, is served from the region
// afterwards, and one too large for both makes the heap ask the hook, once,
// for at least what it needs. Unusable regions are refused, and after every
// block is freed each of the three pools is one free block.

import std::io

@align(16) static first:  [u8; 8192]
@align(16) static second: [u8; 16384]
static            calls:  usize       = 0
static            asked:  usize       = 0

// Hands out `second` once, then reports that no memory is left.
fn grow(min_bytes: usize) -> (unsafe *u8, usize) {
    calls += 1
    asked = min_bytes
    if calls > 1 {
        return (&null, 0)
    }

    return (unsafe &second[0], 16384)
}

fn addr(p: unsafe *u8) -> usize = p as usize

fn inside(p: unsafe *u8, n: usize, lo: unsafe *u8, len: usize) -> bool {
    return addr(p) >= addr(lo) && addr(p) + n <= addr(lo) + len
}

fn main() -> i32 {
    var        bad = 0
    var unsafe *r1 = unsafe &first[0]
    var unsafe *r2 = unsafe &second[0]

    var unsafe *small = StaticHeap::alloc(100, 8)
    if small == &null || StaticHeap::alloc(6000, 8) != &null {
        io::println("the 4 KiB buffer: small request failed or large one fit")
        bad += 1
    }

    // Refused: null, too small to hold a block (seven words, one short), and
    // memory the heap has.
    if StaticHeap::add_region(&null, 4096)
        || StaticHeap::add_region(r1, 7 * sizeof usize)
        || StaticHeap::add_region(small, 256) {
        io::println("an unusable region was accepted")
        bad += 1
    }

    // An unaligned start is rounded up; the region then serves the request.
    if !StaticHeap::add_region(r1 + 1, 8191) {
        io::println("add_region refused a good region")
        bad += 1
    }

    if StaticHeap::add_region(r1 + 4096, 512) {
        io::println("a region overlapping an added one was accepted")
        bad += 1
    }

    var unsafe *a = StaticHeap::alloc(6000, 8)
    if a == &null || !inside(a, 6000, r1 + 1, 8191) {
        io::println("a request was not served from the added region")
        bad += 1
    }

    // Nothing holds 12000 bytes: the hook is asked, and its region serves
    // the request at the alignment asked for.
    if StaticHeap::alloc(12000, 64) != &null {
        io::println("12000 bytes fit before the hook was set")
        bad += 1
    }

    StaticHeap::set_grow(grow)
    var unsafe *b = StaticHeap::alloc(12000, 64)
    if b == &null || !inside(b, 12000, r2, 16384) || addr(b) % 64 != 0 {
        io::println("a request was not served from the hook's region")
        bad += 1
    }

    if calls != 1 || asked < 12000 + 64 || asked > 16384 {
        io::println(f"hook called {calls} times, asked for {asked}")
        bad += 1
    }

    // A request that fits needs no call; one that fits nowhere asks again,
    // and fails when the hook has nothing.
    var unsafe *c = StaticHeap::alloc(2000, 8)
    if c == &null || calls != 1 {
        io::println("the hook was called for a request that fits")
        bad += 1
    }

    if StaticHeap::alloc(15000, 8) != &null || calls != 2 || asked < 15000 {
        io::println(f"after the hook ran dry: {calls} calls, asked for {asked}")
        bad += 1
    }

    if !StaticHeap::check() || StaticHeap::live_blocks() != 4 {
        io::println(f"{StaticHeap::live_blocks()} live blocks, 4 expected")
        bad += 1
    }

    StaticHeap::free(b, 12000, 64)
    StaticHeap::free(small, 100, 8)
    StaticHeap::free(c, 2000, 8)
    StaticHeap::free(a, 6000, 8)
    if !StaticHeap::check() || StaticHeap::live_blocks() != 0 {
        io::println("blocks left after freeing everything")
        bad += 1
    }

    // Each pool is one free block: all of it but six words of headers (and
    // the 16 bytes rounded off `first`) fits in one allocation.
    var        heads = 6 * sizeof usize
    var unsafe *w0   = StaticHeap::alloc(4096 - heads, 8)
    var unsafe *w1   = StaticHeap::alloc(8176 - heads, 8)
    var unsafe *w2   = StaticHeap::alloc(16384 - heads, 8)
    if w0 == &null
        || w1 == &null
        || w2 == &null
        || !inside(w1, 8176 - heads, r1, 8192)
        || !inside(w2, 16384 - heads, r2, 16384) {
        io::println("a pool is not one free block")
        bad += 1
    }

    if StaticHeap::alloc(16, 8) != &null || calls != 3 {
        io::println("three full pools handed out a block")
        bad += 1
    }

    io::println(if bad == 0 => "ok" else => "FAILED")
    return bad
}

// --- lit wiring ---
// RUN: rm -rf %t.d && rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -DKAIRO_STATIC_HEAP=4096 -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -DKAIRO_STATIC_HEAP=4096 -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: ok
// CHECK-NOT: FAILED
