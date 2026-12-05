// `x as W` through a converting constructor that takes a move-only `M` by
// value moves `x`, as the call `W(x)` does (moves.mdx: a transfer by value
// is passing to a by-value parameter): reading `x` afterwards is SC052E,
// from a plain local and from a `M?` proven non-null. A copyable source is
// copied and stays live.

class M {
    pub var v: i32 = 0
    fn M(self, v: i32) { self.v = v }
    @move fn M(self, other: Self) { self.v = other.v }
}

class C {
    pub var v: i32 = 0
}

class W {
    pub var v: i32 = 0
    fn W(self, m: M) { self.v = m.v }
    fn W(self, c: C) { self.v = c.v }
}

fn main() -> i32 {
    var a  = M(1)
    var wa = a as W
    var ra = a.v
    var b: M? = M(2)
    var wb = b as W
    var rb = b?.v
    var c  = C{}
    var wc = c as W
    var rc = c.v
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: use_after_ctor_cast.k:26:14: error [SC052E]: 'a' is used after being moved
// CHECK-NEXT: use_after_ctor_cast.k:25:14: note [I900N]: 'a' was moved here, into a by-value parameter
// CHECK: use_after_ctor_cast.k:29:14: error [SC052E]: 'b' is used after being moved
// CHECK-NEXT: use_after_ctor_cast.k:28:14: note [I900N]: 'b' was moved here, into a by-value parameter
// CHECK-NOT: error
