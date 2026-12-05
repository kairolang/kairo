// A cast to the operand's own type converts nothing, so it moves a move-only
// operand as the cast-free transfer does (moves.mdx): reading the source
// afterwards is SC052E for a vector, a string and a class with only a move
// constructor, after an initialization and after a by-value argument. A
// copyable operand is copied and stays live.

class M {
    pub var v: i32 = 0
    fn M(self, v: i32) { self.v = v }
    @move fn M(self, other: Self) { self.v = other.v }
}

class C {
    pub var v: i32 = 0
}

fn take(m: M) -> i32 { return m.v }

fn main() -> i32 {
    var v: [i32] = [1, 2, 3]
    var w = v as [i32]
    var rv = v.size()
    var s: string = "hi"
    var t = s as string
    var rs = s.size()
    var m = M(1)
    var n = (m as M)
    var rm = m.v
    var p = M(2)
    var tp = take(p as M)
    var rp = p.v
    var c = C{}
    var d = c as C
    var rc = c.v
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -w 2>&1 || true; } | %FileCheck %s
// CHECK: identity_cast_moves.k:22:14: error [SC052E]: 'v' is used after being moved
// CHECK-NEXT: identity_cast_moves.k:21:13: note [I900N]: 'v' was moved here, into 'w'
// CHECK: identity_cast_moves.k:25:14: error [SC052E]: 's' is used after being moved
// CHECK-NEXT: identity_cast_moves.k:24:13: note [I900N]: 's' was moved here, into 't'
// CHECK: identity_cast_moves.k:28:14: error [SC052E]: 'm' is used after being moved
// CHECK-NEXT: identity_cast_moves.k:27:14: note [I900N]: 'm' was moved here, into 'n'
// CHECK: identity_cast_moves.k:31:14: error [SC052E]: 'p' is used after being moved
// CHECK-NEXT: identity_cast_moves.k:30:19: note [I900N]: 'p' was moved here, into a by-value parameter
// CHECK-NOT: error
