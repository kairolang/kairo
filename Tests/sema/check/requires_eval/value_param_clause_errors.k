// A generic class's `requires` over its value parameters and `eval`
// constants is decided at each instance: an instance that fails it is
// SC300E at the use, with a note on the false part saying for which
// arguments, and never the backend's refusal.

class <eval N: i32> Gate requires (N > 2) {
    pub fn Gate(self) { }
    pub fn n(const self) -> i32 {
        return N
    }
}

class <T, eval N: usize> Sized requires N > 2 && sizeof T == 4 {
    pub fn Sized(self) { }
}

eval LIMIT: i32 = 5

class <eval N: i32> Below requires N < LIMIT {
    pub fn Below(self) { }
}

fn fails() -> i32 {
    var a = Gate<1>()
    var b = Sized<i32, 1>()
    var c = Sized<i64, 3>()
    var d = Below<5>()
    return a.n()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: :24:{{[0-9]+}}: error [SC300E]: 'Gate<1>' cannot be used: its 'requires' clause does not hold
// CHECK-NEXT: :6:{{[0-9]+}}: note [SC300N]: this is false for N = 1
// CHECK: :25:{{[0-9]+}}: error [SC300E]: 'Sized<i32, 1>' cannot be used: its 'requires' clause does not hold
// CHECK-NEXT: :13:{{[0-9]+}}: note [SC300N]: this is false for T = i32, N = 1
// CHECK: :26:{{[0-9]+}}: error [SC300E]: 'Sized<i64, 3>' cannot be used: its 'requires' clause does not hold
// CHECK-NEXT: :13:{{[0-9]+}}: note [SC300N]: this is false for T = i64, N = 3
// CHECK: :27:{{[0-9]+}}: error [SC300E]: 'Below<5>' cannot be used: its 'requires' clause does not hold
// CHECK-NEXT: :19:{{[0-9]+}}: note [SC300N]: this is false for N = 5
