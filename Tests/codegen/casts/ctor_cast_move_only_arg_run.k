// `x as W` through W's converting constructor `fn W(self, m: M)` is the
// construction `W(x)` (casting.mdx, Conversion Through a Constructor): a
// move-only `M` moves into the by-value parameter (moves.mdx), from a
// plain local, from a `M?` proven non-null, and from a `M?` into a `W?`.
// A copyable source is copied and stays usable. `maybe` moves its `M` into
// the `M?` it returns; "built" marks where the cast's own moves begin. The
// lifted cast reads its operand once, so it may move it through a temporary.

import std::io

class M {
    pub var v: i32 = 0
    fn M(self, v: i32) { self.v = v }
    @move fn M(self, other: Self) {
        self.v  = other.v
        other.v = -1
        io::println(f"move {self.v}")
    }
}

class C {
    pub var v: i32 = 0
    fn C(self, v: i32) { self.v = v }
}

class W {
    pub var v: i32 = 0
    fn W(self, m: M) { self.v = m.v }
    fn W(self, c: C) { self.v = c.v * 10 }
}

fn maybe(v: i32) -> M? {
    return M(v)
}

fn main() -> i32 {
    var a = M(1)
    var wa = a as W
    io::println(f"cast {wa.v}")

    var b = M(2)
    var wb = W(b)
    io::println(f"call {wb.v}")

    var c: M? = maybe(3)
    io::println("built 3")
    if !c? {
        return 1
    }

    var wc = c as W
    io::println(f"narrowed {wc.v}")

    var d: M? = maybe(4)
    io::println("built 4")
    var wd = d as W?
    io::println(f"lifted {unwrap!(wd).v}")

    var k = C(5)
    var wk = k as W
    io::println(f"copy {wk.v} {k.v}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: move 1
// CHECK-NEXT: cast 1
// CHECK-NEXT: move 2
// CHECK-NEXT: call 2
// CHECK-NEXT: move 3
// CHECK-NEXT: built 3
// CHECK-NEXT: move 3
// CHECK-NEXT: narrowed 3
// CHECK-NEXT: move 4
// CHECK-NEXT: built 4
// CHECK:      lifted 4
// CHECK-NEXT: copy 50 5
