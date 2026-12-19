// A length computed from a generic class's value parameter has a value at
// every instance, or the instance is the error: a divisor that is zero there
// is SC192E at the length, naming the instance and the use that made it.

eval fn d(n: usize) -> usize {
    return 8 / n
}

class <eval N: usize> D {
    pub var a: [i32; d(N)]
    pub fn D(self) { }
}

fn main() -> i32 {
    var x = D<0>()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: :10:{{[0-9]+}}: error [SC192E]: in 'D<0>': an array length must be computed at compile time{{.*}}divides by zero
// CHECK: note{{.*}}'D<0>' is instantiated here
