// What each method of an atomic gives and leaves, by `.` on a place and by
// `->` on a pointer to one; with orders by position, by name and through a
// `const`; and a member of T that an atomic has no method of, called on the
// value read.

import std::io::println

enum Mode {
    Idle,
    Busy,
}

struct Shared {
    var hits: atomic u8   = 250
    var on:   atomic bool = false
    var mode: atomic Mode = Mode::Idle
}

const QUIET: MemoryOrder = .Relaxed

fn main() -> i32 {
    var n: atomic i64 = 10
    var *p            = &n
    println(
        f"{n.load()} {p->load(MemoryOrder::Acquire)} {n.load(order: QUIET)}",
    )

    n.store(5, LATER)
    p->store(6, MemoryOrder::Release)
    println(f"{n} {n.swap(7)} {n}")

    println(f"{n.fetch_add(3)} {n.fetch_sub(1, QUIET)} {n}")
    println(f"{n.fetch_and(12)} {n.fetch_or(3)} {n.fetch_xor(1)} {n}")
    println(f"{n.fetch_max(20)} {n.fetch_max(1)} {n.fetch_min(4)} {n}")

    var want: i64 = 9
    println(
        f"{n.compare_exchange(&want, 1)} {want} {n.compare_exchange(&want, 1)} {want} {n}",
    )

    println(
        f"{n.compare_exchange(expected: &want, desired: 2, failure: MemoryOrder::Relaxed)} {want} {n}",
    )

    var s = Shared()
    println(f"{s.hits.fetch_add(10)} {s.hits} {s.on.fetch_or(true)} {s.on}")
    println(
        f"{s.mode.swap(Mode::Busy) == Mode::Idle} {s.mode.load() == Mode::Busy}",
    )

    var f: atomic f64 = 1.5
    println(f"{f.fetch_add(2.0)} {f.fetch_max(9.0)} {f}")

    var a: [i64; 4]           = [1, 2, 3, 4]
    var q: atomic unsafe *i64 = unsafe (&a[0] as unsafe *i64)
    q.fetch_add(3)
    q.fetch_sub(1)
    println(f"{unsafe *q.load()}")
    return 0
}

// Declared after its use, so nothing has typed it there.
const LATER: MemoryOrder = .Release

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 10 10 10
// CHECK-NEXT: 6 6 7
// CHECK-NEXT: 7 10 9
// CHECK-NEXT: 9 8 11 10
// CHECK-NEXT: 10 20 20 4
// CHECK-NEXT: false 4 true 4 1
// CHECK-NEXT: false 1 1
// CHECK-NEXT: 250 4 false true
// CHECK-NEXT: true true
// CHECK-NEXT: 1.5 3.5 9
// CHECK-NEXT: 3
