// `m as void` on a zero-sized value: the operand is evaluated once, with its
// side effects, and the result is the unit. The value is typed `void` (a
// `void` slot takes it, which a `Marker` would not), and nothing is dropped
// beyond the temporaries the operand makes.

import std::io::*

struct Marker { }

struct <T> Box {
    var inner: T
}

var made: i32 = 0
var gone: i32 = 0

class Tracked {
    fn Tracked(self) { made += 1 }
    @copy fn Tracked(self, const o: Self) { made += 1 }
    fn op finally(self) { gone += 1 }
}

var calls: i32 = 0

fn make() -> Marker {
    calls += 1
    return Marker {}
}

fn swallow(a: void) -> i32 {
    return 1
}

fn main() -> i32 {
    var m = Marker {}
    m as void
    var v = m as void
    var w: void = v
    println(f"{swallow(v)} {swallow(w)}")

    make() as void
    var u = make() as void
    println(f"calls {calls}")

    var b = Box<Marker> { inner: Marker {} }
    b as void
    var e: [i32; 0]
    e as void
    var z: [Marker; 3]
    z as void
    var q: Marker? = Marker {}
    q as void

    {
        var t = Tracked()
        t as void
        t as void
        Tracked() as void
    }
    println(f"made {made} gone {gone}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 1 1
// CHECK-NEXT: calls 2
// CHECK-NEXT: made 2 gone 2
