class <eval N: usize> B {
    fn B(self) { }
}

eval fn div(x: usize) -> usize {
    return 8 / x
}

eval fn at(i: usize) -> usize {
    var xs: [usize; 2] = [1, 2]
    return xs[i]
}

eval fn checked(x: usize) -> usize {
    assert(x > 0)
    return x
}

fn lengths() {
    var a: [i32; 1 / 0]
    var b: [i32; 7 % 0]
    var c: [i32; div(0)]
    var d: [i32; at(5)]
    var e: [i32; checked(0)]
}

fn arguments() {
    var a = B<1 / 0>()
    var b = B<div(0)>()
}

fn fine() {
    var a: [i32; div(4)]     = [1, 2]
    var b: [i32; at(1)]      = [1, 2]
    var c: [i32; checked(2)] = [1, 2]
}

fn main() -> i32 {
    return 0
}

// A value nothing can compute is an error where it is written, never a type
// of its own.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: :20:{{[0-9]+}}: error [SC192E]: an array length must be computed at compile time{{.*}}divides by zero
// CHECK: :21:{{[0-9]+}}: error [SC192E]: an array length must be computed at compile time{{.*}}divides by zero
// CHECK: :22:{{[0-9]+}}: error [SC192E]: an array length must be computed at compile time{{.*}}divides by zero
// CHECK: :23:{{[0-9]+}}: error [SC192E]: an array length must be computed at compile time
// CHECK: :24:{{[0-9]+}}: error [SC192E]: an array length must be computed at compile time{{.*}}this assertion fails
// CHECK: :28:{{[0-9]+}}: error [SC192E]: {{.*}}divides by zero
// CHECK: :29:{{[0-9]+}}: error [SC192E]: {{.*}}divides by zero
// CHECK-NOT: error
