// A whole program on `@set_global_allocator(StaticHeap)` with the default
// 64 KiB buffer. A string and a vector grow side by side and are dropped,
// 2000 times: each regrow of one frees a block that is older than the
// other's, far more bytes in total than the buffer holds. The heap reuses
// every one, so the program finishes with nothing left allocated.
//
// With -DEXHAUST one string grows past the buffer: the heap asks the grow
// hook, the hook has nothing, the allocation fails, and the out-of-memory
// handler ends the program.

import std::io

@set_global_allocator(StaticHeap)

static asked: usize = 0

fn no_more(min_bytes: usize) -> (unsafe *u8, usize) {
    asked += 1
    return (&null, 0)
}

fn churn() -> usize {
    var total: usize = 0
    for var round = 0; round < 2000; round++ {
        var s        = string()
        var v: [i64] = [1, 2, 3]
        for var i = 0; i < 300; i++ {
            (i).append_to(&s)
            v.push(i as i64)
        }

        total += s.size() + v.size()
    }

    return total
}

fn main() -> i32 {
    var total = churn()
    var live  = StaticHeap::live_blocks()
    var sound = StaticHeap::check()
    io::println(f"{total} {live} {sound}")
    eval if defined!(EXHAUST) {
        StaticHeap::set_grow(no_more)
        var s = string()
        for var i = 0; i < 20000; i++ {
            (1000000 + i).append_to(&s)
            if asked != 0 {
                // the hook ran and the allocation still came back: wrong
                io::println("not reached")
            }
        }

        io::println("not reached")
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.d2 && rm -f %t.exe %t.o2.exe %t.full.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s
// 300 numbers are 790 digits, and the vector holds 303: 1093 a round.
// CHECK: 2186000 0 true
// RUN: %kairo %s -DEXHAUST -o %t.full.exe --cache-dir %t.d2
// RUN: not %t.full.exe 2>&1 | %FileCheck %s --check-prefix=FULL
// FULL: 2186000 0 true
// FULL: out of memory
// FULL-NOT: not reached
