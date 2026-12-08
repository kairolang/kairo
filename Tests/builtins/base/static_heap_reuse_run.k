// StaticHeap gives freed space back in any order. The heap is filled with
// equal blocks and every other one is freed, the newest staying allocated:
// an allocator that only rolls back its newest block gets nothing from
// that, and this one hands each hole out again. Three freed neighbours
// become one block, a block grows in place into a free neighbour and moves
// when the neighbour is used, alloc_zeroed clears a reused block, and a
// full heap returns null and works again after a free.
//
// With -DDOUBLE_FREE the program frees one block twice, which traps.

import std::io

fn addr(p: unsafe *u8) -> usize = p as usize

fn main() -> i32 {
    var bad                = 0
    var ptr: [usize; 1024]
    var n:   usize         = 0

    eval if defined!(DOUBLE_FREE) {
        var unsafe *d = StaticHeap::alloc(64, 8)
        StaticHeap::free(d, 64, 8)
        StaticHeap::free(d, 64, 8)
        io::println("not reached")
    }

    // Fill. Blocks cut from one free block come out in address order.
    unsafe {
        while n < 1024 {
            var unsafe *p = StaticHeap::alloc(64, 8)
            if p == &null {
                break
            }

            if n > 0 && addr(p) <= ptr[n - 1] {
                io::println("blocks of a fresh heap are not in address order")
                bad += 1
            }

            ptr[n] = addr(p)
            n += 1
        }
    }

    if n < 700 || n == 1024 {
        io::println(f"filled with {n} blocks")
        bad += 1
    }

    if StaticHeap::alloc(64, 8) != &null {
        io::println("a full heap handed out a block")
        bad += 1
    }

    // Free every other block; the newest one stays.
    var last         = n - 1
    var holes: usize = 0
    unsafe {
        for var i: usize = 0; i < last; i += 2 {
            StaticHeap::free(ptr[i] as unsafe *u8, 64, 8)
            holes += 1
        }
    }

    // No hole joined another, so nothing larger fits; every hole is reused.
    if StaticHeap::alloc(128, 8) != &null {
        io::println("a block larger than every hole was handed out")
        bad += 1
    }

    var reused: usize = 0
    unsafe {
        for var i: usize = 0; i < last; i += 2 {
            var unsafe *p = StaticHeap::alloc(64, 8)
            if p == &null {
                break
            }

            // Each comes back at an address that was freed above.
            var found = false
            for var j: usize = 0; j < last; j += 2 {
                if ptr[j] == addr(p) {
                    found = true
                    break
                }
            }

            if !found {
                io::println("a block came from somewhere other than a hole")
                bad += 1
            }

            reused += 1
        }
    }

    if reused != holes || StaticHeap::alloc(64, 8) != &null {
        io::println(f"{reused} of {holes} holes reused")
        bad += 1
    }

    // Three neighbours freed out of order are one block: their payloads and
    // the two headers between them.
    var joined = 192 + 4 * sizeof usize
    unsafe {
        StaticHeap::free(ptr[10] as unsafe *u8, 64, 8)
        StaticHeap::free(ptr[12] as unsafe *u8, 64, 8)
        if StaticHeap::alloc(joined, 8) != &null {
            io::println("two holes apart were handed out as one block")
            bad += 1
        }

        StaticHeap::free(ptr[11] as unsafe *u8, 64, 8)
        var unsafe *j = StaticHeap::alloc(joined, 8)
        if addr(j) != ptr[10] {
            io::println("three freed neighbours did not join")
            bad += 1
        }

        // Back to three blocks for what follows.
        StaticHeap::free(j, joined, 8)
        ptr[10] = addr(StaticHeap::alloc(64, 8))
        ptr[11] = addr(StaticHeap::alloc(64, 8))
        ptr[12] = addr(StaticHeap::alloc(64, 8))
    }

    // Resize and realloc. Block 21 is free: 20 grows into it in place.
    unsafe {
        var unsafe *x = ptr[20] as unsafe *u8
        for var i: usize = 0; i < 64; i++ {
            x[i] = (i * 3) as u8
        }

        if StaticHeap::resize(x, 64, 100, 8) {
            io::println("a block grew into a used neighbour")
            bad += 1
        }

        StaticHeap::free(ptr[21] as unsafe *u8, 64, 8)
        if StaticHeap::realloc(x, 64, 100, 8) != x {
            io::println("realloc moved a block whose neighbour is free")
            bad += 1
        }

        if !StaticHeap::resize(x, 100, 40, 8) || !StaticHeap::resize(x, 40, 120, 8) {
            io::println("shrink, then growth into the freed tail, refused")
            bad += 1
        }

        // Blocks 20 and 21 are one used block; 22 is used, so a larger size
        // has to move. Room for the move: blocks 30 to 33.
        StaticHeap::free(ptr[30] as unsafe *u8, 64, 8)
        StaticHeap::free(ptr[31] as unsafe *u8, 64, 8)
        StaticHeap::free(ptr[32] as unsafe *u8, 64, 8)
        StaticHeap::free(ptr[33] as unsafe *u8, 64, 8)
        var unsafe *y = StaticHeap::realloc(x, 120, 250, 8)
        if y == &null || y == x {
            io::println("realloc past a used neighbour did not move")
            bad += 1
        } else {
            for var i: usize = 0; i < 40; i++ {
                if y[i] != (i * 3) as u8 {
                    io::println("realloc lost bytes")
                    bad += 1
                    break
                }
            }

            StaticHeap::free(y, 250, 8)
        }

        // The old block was freed by the move, and its bytes are still
        // there: alloc_zeroed over it clears them.
        var unsafe *z = StaticHeap::alloc_zeroed(64, 8)
        if addr(z) != addr(x) {
            io::println("the block realloc left was not reused")
            bad += 1
        }

        for var i: usize = 0; i < 64; i++ {
            if z[i] != 0 {
                io::println("alloc_zeroed left a byte")
                bad += 1
                break
            }
        }
    }

    // Oversized and overflowing requests are null, not a wrapped size.
    var huge: usize = 0
    huge = ~huge
    if StaticHeap::alloc(1000000, 8) != &null
        || StaticHeap::alloc(huge, 8) != &null
        || StaticHeap::alloc(huge - 7, 4096) != &null
        || StaticHeap::alloc(64, (huge >> 1) + 1) != &null {
        io::println("a request larger than the heap succeeded")
        bad += 1
    }

    if !StaticHeap::check() {
        io::println("the heap is inconsistent")
        bad += 1
    }

    io::println(if bad == 0 => "ok" else => "FAILED")
    return bad
}

// --- lit wiring ---
// RUN: rm -rf %t.d && rm -f %t.exe %t.o2.exe %t.df.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: ok
// CHECK-NOT: FAILED
// RUN: %kairo %s -DDOUBLE_FREE -o %t.df.exe --cache-dir %t.d2
// RUN: not --crash %t.df.exe | %FileCheck %s --check-prefix=TWICE --allow-empty
// TWICE-NOT: not reached
