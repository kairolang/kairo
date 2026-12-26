// Four threads that call an atomic's methods on one place lose no update:
// `fetch_add` with and without an order, a loop around
// `compare_exchange_weak`, and `fetch_max`.

ffi "c++" import "thread"

import cxx::std::thread as Thread
import std::io::println

fn run(body: fn(i64)) {
    var a = Thread(body, 0)
    var b = Thread(body, 1)
    var c = Thread(body, 2)
    var d = Thread(body, 3)
    a.join()
    b.join()
    c.join()
    d.join()
}

fn main() -> i32 {
    var n:   atomic i64 = 0
    var r:   atomic i64 = 0
    var top: atomic i64 = 0
    run(
        fn (k: i64) |*n, *r, *top| {
            for i in 0..250_000 {
                n->fetch_add(1)
                r->fetch_add(1, MemoryOrder::Relaxed)
                top->fetch_max(i as i64 * 4 + k)

                var old = n->load(MemoryOrder::Relaxed)
                while !n->compare_exchange_weak(
                    &old,
                    old + 1,
                    MemoryOrder::AcqRel,
                ) { }
            }
        },
    )

    println(f"{n.load()} {r.load()} {top.load()}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux || host-darwin
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 2000000 1000000 999999
