// A constant or literal `match` pattern on a record calls its `op ==`, which
// PanicLowering does not lower: where that operator may panic the pattern is
// SC116E, as `===` through one is. A pattern over an `op ==` that does not
// panic is fine.

struct Bad {}

class V {
    pub var n: i32
    pub eval fn V(self, n: i32) { self.n = n }
    fn op == (const self, o: Self) panic(Bad) -> bool {
        if self.n < 0 { panic Bad {} }
        return self.n == o.n
    }
}

class Q {
    pub var n: i32
    pub eval fn Q(self, n: i32) { self.n = n }
    fn op == (const self, o: Self) -> bool { return self.n == o.n }
}

const ONE: V = V(1)
const TWO: Q = Q(2)

fn constant(a: V) -> i32 {
    var r = try (match a { case ONE => 1  case _ => 0 }) catch e: Bad => 2
    return r
}

fn quiet(q: Q) -> i32 {
    return match q { case TWO => 1  case _ => 0 }
}

fn main() -> i32 { return constant(V(1)) + quiet(Q(2)) }

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: match_panicking_eq.k:[[#]]:[[#]]: error [SC116E]: a match pattern through a panicking 'op ==' is not yet supported
