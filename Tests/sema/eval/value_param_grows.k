eval fn same(x: i32) -> i32 { var m: i32? = x  return m ?? 0 }

class <eval N: i32> Twice {
    fn Twice(self) { }
    fn next(const self) -> Twice<same(N) + same(N)> { return Twice<same(N) + same(N)>() }
}

class <eval N: u32> Wraps {
    fn Wraps(self) { }
    fn next(const self) -> Wraps<N + N> { return Wraps<N + N>() }
}

fn main() -> i32 {
    var a = Twice<1>()
    var b = Wraps<1>()
    return 0
}

// Each instance names one whose argument is twice as long, as a call that
// reads a nullable is not computed before the backend. That is an error, not a
// compile that never ends. A sum that is computed wraps, so the second chain
// ends at `Wraps<0>`.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: :14:{{[0-9]+}}: error [SC160E]: a generic value argument grows past 65536 operations: 'Twice<1>' -> 'Twice<(same(1) + same(1))>' -> 'Twice<(same((same(1) + same(1))) + same((same(1) + same(1))))>' -> ...
