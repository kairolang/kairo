// A non-const extension operator takes its receiver as `X&`, so a
// temporary receiver is materialized and passed as that object. When the
// operands are sequenced (Kairo evaluates the left one first), the
// temporary is bound to a block local, and that local is passed as the
// object itself: moved, it would bind no `X&`.
//
// Covered: a struct literal and a call result on both sides of `+`; the
// `.op+(..)` spelling; a chain of three; a temporary beside a variable on
// either side; a const-self operator on temporaries; unary minus on a
// temporary; receiver-first order when both operands have an effect.

import std::io::println

struct Point { var x: i32; var y: i32 }

extend Point {
    fn op +(self, other: Point) -> Point {
        return Point { x: self.x + other.x, y: self.y + other.y }
    }

    fn op -(self) -> Point {
        return Point { x: -self.x, y: -self.y }
    }

    fn op *(const self, k: i32) -> Point {
        return Point { x: self.x * k, y: self.y * k }
    }
}

var trace: i32 = 0

fn mk(x: i32, y: i32) -> Point {
    return Point { x: x, y: y }
}

fn traced(d: i32) -> Point {
    trace = trace * 10 + d
    return Point { x: d, y: d }
}

fn main() -> i32 {
    var a = Point { x: 1, y: 2 } + Point { x: 3, y: 4 }
    println(f"{a.x} {a.y}")

    var b = mk(1, 1) + mk(2, 3)
    println(f"{b.x} {b.y}")

    var c = mk(1, 0).op+(mk(0, 1))
    println(f"{c.x} {c.y}")

    var d = mk(1, 1) + mk(2, 2) + mk(3, 3)
    println(f"{d.x} {d.y}")

    var p = Point { x: 10, y: 20 }
    var e = p + mk(1, 2)
    var f = mk(1, 2) + p
    println(f"{e.x} {e.y} {f.x} {f.y}")

    var g = mk(2, 3) * 4
    println(f"{g.x} {g.y}")

    var h = -mk(5, 6)
    println(f"{h.x} {h.y}")

    var t = traced(1) + traced(2)
    println(f"{t.x} {trace}")
    return 0
}

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 4 6
// OUT-NEXT: 3 4
// OUT-NEXT: 1 1
// OUT-NEXT: 6 6
// OUT-NEXT: 11 22 11 22
// OUT-NEXT: 8 12
// OUT-NEXT: -5 -6
// OUT-NEXT: 3 12
