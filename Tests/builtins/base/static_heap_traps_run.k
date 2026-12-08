// StaticHeap traps on the misuse its checks can see, and only on that.
//
// With no argument the program makes the legal calls nearest to each
// misuse: a free with the smallest size its block is still right for, a
// block that kept spare bytes freed with the size it was asked for, a block
// grown in place freed with its new size, and the free inside a realloc
// that moves. It prints ok.
//
// With k arguments it sets up case k, prints "armed" to stderr and makes
// one bad call, which traps:
//   1  alloc, align 0                  7  write to a freed block's list
//   2  alloc, align 24                    links, seen when it is unlinked
//   3  free, size one below the        8  free of zeroed memory outside
//      smallest the block is right for    the heap
//   4  free, size one too large        9  free of a pointer into a block
//   5  resize, wrong old size         10  free of an unaligned pointer
//   6  realloc, wrong old size        11  free, size over any block
//                                     12  free of a block that already
//                                         joined the block before it
//                                     13  free of a free block whose
//                                         neighbours are both used

import std::io

eval GRAN: usize = 2 * sizeof usize

// Zero words outside the heap: a list neighbour, or a header, that does
// not point back.
@align(16) static outside: [usize; 16]

fn addr(p: unsafe *u8) -> usize = p as usize

fn armed() {
    io::eprintln("armed")
}

fn main(argc: i32) -> i32 {
    // a, b, c, d and e follow each other; e keeps d's neighbour used.
    var unsafe *a   = StaticHeap::alloc(64, 8)
    var unsafe *b   = StaticHeap::alloc(64, 8)
    var unsafe *c   = StaticHeap::alloc(64, 8)
    var unsafe *d   = StaticHeap::alloc(64, 8)
    var unsafe *e   = StaticHeap::alloc(64, 8)
    var        low  = 64 - 2 * GRAN + 1                  // smallest size a 64-byte block serves
    var        k    = argc - 1
    var unsafe *out = unsafe (&outside[0] as unsafe *u8)

    if k == 0 {
        var bad = 0
        StaticHeap::free(a, low, 8)

        // One granule short of the block: it keeps the spare bytes.
        var unsafe *s = StaticHeap::alloc(low, 8)
        if s != a {
            io::println("the freed block was not handed out again")
            bad += 1
        }

        StaticHeap::free(s, low, 8)

        // b grows over c, then is freed with its new size.
        StaticHeap::free(c, 64, 8)
        if !StaticHeap::resize(b, 64, 128, 8) {
            io::println("growth into a free neighbour refused")
            bad += 1
        }

        StaticHeap::free(b, 128, 8)

        // e is used, so d moves; realloc frees d with its old size.
        var unsafe *m = StaticHeap::realloc(d, 64, 256, 8)
        if m == &null || m == d {
            io::println("realloc past a used neighbour did not move")
            bad += 1
        }

        StaticHeap::free(m, 256, 8)
        StaticHeap::free(e, 64, 8)
        if StaticHeap::live_blocks() != 0 || !StaticHeap::check() {
            io::println("the heap is inconsistent")
            bad += 1
        }

        io::println(if bad == 0 => "ok" else => "FAILED")
        return bad
    }

    unsafe {
        if k == 7 {
            // a's first payload word is its next link once it is free
            StaticHeap::free(a, 64, 8)
            (a as unsafe *usize)[0] = addr(out)
        } else if k == 9 {
            for var i: usize = 0; i < 64; i++ {
                c[i] = 0
            }
        } else if k == 12 {
            StaticHeap::free(a, 64, 8)
            StaticHeap::free(b, 64, 8)
        } else if k == 13 {
            StaticHeap::free(c, 64, 8)
        }

        var huge: usize = 0
        huge = ~huge
        armed()
        if k == 1 {
            var unsafe *p = StaticHeap::alloc(8, 0)
        } else if k == 2 {
            var unsafe *p = StaticHeap::alloc(8, 24)
        } else if k == 3 {
            StaticHeap::free(a, low - 1, 8)
        } else if k == 4 {
            StaticHeap::free(a, 65, 8)
        } else if k == 5 {
            var ok = StaticHeap::resize(a, 65, 32, 8)
        } else if k == 6 {
            var unsafe *p = StaticHeap::realloc(a, low - 1, 128, 8)
        } else if k == 7 {
            var unsafe *p = StaticHeap::alloc(64, 8)
        } else if k == 8 {
            StaticHeap::free(out + 2 * GRAN, 64, 8)
        } else if k == 9 {
            StaticHeap::free(c + 2 * GRAN, 16, 8)
        } else if k == 10 {
            StaticHeap::free(a + 1, 63, 8)
        } else if k == 11 {
            StaticHeap::free(a, huge, 8)
        } else if k == 12 {
            StaticHeap::free(b, 64, 8)
        } else if k == 13 {
            StaticHeap::free(c, 64, 8)
        }
    }

    io::eprintln("not reached")
    return 1
}

// --- lit wiring ---
// RUN: rm -rf %t.d && rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: not --crash %t.exe 1 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.exe 1 2 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.exe 1 2 3 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.exe 1 2 3 4 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.exe 1 2 3 4 5 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.exe 1 2 3 4 5 6 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.exe 1 2 3 4 5 6 7 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.exe 1 2 3 4 5 6 7 8 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.exe 1 2 3 4 5 6 7 8 9 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.exe 1 2 3 4 5 6 7 8 9 10 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.exe 1 2 3 4 5 6 7 8 9 10 11 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.exe 1 2 3 4 5 6 7 8 9 10 11 12 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.exe 1 2 3 4 5 6 7 8 9 10 11 12 13 2>&1 | %FileCheck %s --check-prefix=TRAP
// The checks hold at -O2 too.
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s
// RUN: not --crash %t.o2.exe 1 2 3 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.o2.exe 1 2 3 4 5 6 7 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.o2.exe 1 2 3 4 5 6 7 8 9 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.o2.exe 1 2 3 4 5 6 7 8 9 10 11 12 2>&1 | %FileCheck %s --check-prefix=TRAP
// RUN: not --crash %t.o2.exe 1 2 3 4 5 6 7 8 9 10 11 12 13 2>&1 | %FileCheck %s --check-prefix=TRAP
// CHECK: ok
// CHECK-NOT: FAILED
// TRAP: armed
// TRAP-NOT: not reached
