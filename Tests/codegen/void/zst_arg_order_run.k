// A zero-sized argument for a `void` parameter, and an `as void` operand, is
// evaluated exactly once, in its place among the other arguments, and a
// value with a destructor is destroyed exactly once.

import std::io::*

struct Marker { }

var made: i32 = 0
var gone: i32 = 0

class Tracked {
    fn Tracked(self) { made += 1 }
    @copy fn Tracked(self, const o: Self) { made += 1 }
    fn op finally(self) { gone += 1 }
}

fn make(tag: i32) -> Marker {
    print(f"m{tag} ")
    return Marker {}
}

fn num(tag: i32) -> i32 {
    print(f"n{tag} ")
    return tag
}

fn log(x: i32, a: void, y: i32) -> i32 {
    return x + y
}

fn main() -> i32 {
    var s = log(num(1), make(2), num(3))
    println(f"= {s}")
    var m = Marker {}
    s = log(num(4), m, num(5))
    println(f"= {s}")
    make(6) as void
    var u = make(7) as void
    println("")

    {
        var t = Tracked()
        s = log(num(8), t, num(9))
        s = log(num(10), Tracked(), num(11))
        t as void
        Tracked() as void
        println("")
    }
    println(f"made {made} gone {gone}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty --implicit-check-not=warning
// RUN: %t.exe | %FileCheck %s
// QUIET-NOT: error
// CHECK: n1 m2 n3 = 4
// CHECK-NEXT: n4 n5 = 9
// CHECK-NEXT: m6 m7
// CHECK-NEXT: n8 n9 n10 n11
// CHECK-NEXT: made 3 gone 3
