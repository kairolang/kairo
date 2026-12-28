// Eight threads update the same places at once, and every total is exact, run
// after run: with the operators, with the methods, with a loop of the program's
// own around compare_exchange_weak, and with one thread's updates undone by
// another.

ffi "c++" import "thread"

import cxx::std::thread as Thread
import std::io::println

const TURNS: i64 = 50_000

struct Totals {
    var ops:      atomic i64 = 0
    var methods:  atomic i64 = 0
    var relaxed:  atomic i64 = 0
    var own:      atomic i64 = 0
    var balanced: atomic i32 = 0
    var small:    atomic u8  = 0
    var real:     atomic f64 = 0.0
    var bits:     atomic u64 = 0
}

fn work(t: *Totals, k: i64) {
    for i in 0..TURNS {
        t->ops += k
        t->ops -= k - 1
        t->methods.fetch_add(3)
        t->methods.fetch_sub(2)
        t->relaxed.fetch_add(1, .Relaxed)
        var old = t->own.load(.Relaxed)
        while !t->own.compare_exchange_weak(
            &old,
            old + 1,
            success: .AcqRel,
            failure: .Relaxed,
        ) { }

        if k % 2 == 0 {
            ++t->balanced
        } else {
            t->balanced--
        }

        t->small += 1
        t->real += 1.0
        t->bits.fetch_xor((1 as u64) << (k as u64))
    }
}

fn main() -> i32 {
    var t                 = Totals()
    var threads: [Thread]
    for k in 0..8 {
        threads.push(Thread(fn () |*t, k| { work(t, k as i64) }))
    }

    for var i: usize = 0; i < threads.size(); ++i {
        threads[i].join()
    }

    println(f"{t.ops} {t.methods} {t.relaxed} {t.own}")
    println(f"{t.balanced} {t.small} {t.real} {t.bits}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux || host-darwin
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 400000 400000 400000 400000
// CHECK-NEXT: 0 128 400000 0
