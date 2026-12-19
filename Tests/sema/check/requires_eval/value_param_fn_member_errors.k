// A `requires` over a value parameter on a generic function, written or
// deduced from an array length, and on a member of a generic class is decided
// at the call: SC300E at a function instance that fails it, SC153E at a member
// call, never the backend's refusal. A member the instance drops is still
// absent for that call only: the class and its other members are fine.

fn <eval N: i32> big() -> i32 requires N > 2 {
    return N
}

fn <eval N: usize> wide(const a: [i32; N]) -> i32 requires N > 2 {
    return N as i32
}

class <eval N: i32> Box {
    pub fn Box(self) { }
    pub fn n(const self) -> i32 {
        return N
    }

    pub fn big(const self) -> i32 requires N > 2 {
        return N
    }
}

fn fails() -> i32 {
    var a:   [i32; 2] = [1, 2]
    var open          = Box<1>()
    var x             = big<1>()
    var y             = wide(a)
    var z             = open.big()
    return x + y + z + open.n()
}

fn holds() -> i32 {
    var b:   [i32; 4] = [1, 2, 3, 4]
    var shut          = Box<3>()
    return big<3>() + wide(b) + shut.big()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: :29:{{[0-9]+}}: error [SC300E]: 'big<1>' cannot be used: its 'requires' clause does not hold
// CHECK-NEXT: :7:{{[0-9]+}}: note [SC300N]: this is false for N = 1
// CHECK: :30:{{[0-9]+}}: error [SC300E]: 'wide{{.*}}' cannot be used: its 'requires' clause does not hold
// CHECK-NEXT: :11:{{[0-9]+}}: note [SC300N]: this is false for N = 2
// CHECK: :31:{{[0-9]+}}: error [SC153E]: 'big' cannot be called on 'Box<1>': its 'requires' clause does not hold
// CHECK-NEXT: :21:{{[0-9]+}}: note [SC153N]: this is false for 'Box<1>'
