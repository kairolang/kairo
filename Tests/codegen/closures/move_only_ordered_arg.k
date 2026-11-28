// A closure holding a MOVE capture, passed as an argument that an effectful
// argument after it forces into an ordering local (a call that can panic,
// a call with a side effect): the local is moved into the parameter, not
// copied, so the call does not trap (copying such a `fn` value traps,
// move_only_copy.k), and the capture is destroyed once.

import std::io::println

var live: i32 = 0
var ticks: i32 = 0

class Handle {
    pub var id: i32 = 0
    fn Handle(self, id: i32) { self.id = id; live += 1 }
    @move fn Handle(self, other: Self) { self.id = other.id; other.id = 0 }
    fn op finally(self) { if self.id != 0 { live -= 1 } }
}

fn boom(b: bool) panic -> i32 {
    if b { panic("boom") }
    return 1
}

fn tick() -> i32 {
    ticks += 1
    return 10
}

fn call2(f: fn() -> i32, x: i32) -> i32 { return f() + x }

fn beside_panic() panic -> i32 {
    var h = Handle(5)
    return call2(fn () -> i32 { return h.id }, boom(false))
}

fn beside_effect() -> i32 {
    var h = Handle(6)
    return call2(fn () -> i32 { return h.id }, tick())
}

fn main() -> i32 {
    try {
        println(f"panic: {beside_panic()} live={live}")
    } catch {
        println("caught")
    }
    println(f"effect: {beside_effect()} live={live} ticks={ticks}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: panic: 6 live=0
// CHECK-NEXT: effect: 16 live=0 ticks=1
