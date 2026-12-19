// An index past the end of an array inside an `eval fn` gives the function no
// value, as a division by zero does: where its call is an array length or a
// generic argument that is SC192E at the call, never the backend's refusal.

eval fn at(i: usize) -> usize {
    var xs: [usize; 2] = [3, 4]
    return xs[i]
}

class <eval N: usize> Buf {
    pub var v: i32
}

fn param(const a: [i32; at(5)]) -> i32 {
    return 0
}

fn local() -> i32 {
    var b: Buf<at(6)>
    return 0
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: :14:{{[0-9]+}}: error [SC192E]: an array length must be computed at compile time{{.*}}at(5){{.*}}element 5{{.*}}is not there
// CHECK: :19:{{[0-9]+}}: error [SC192E]: {{.*}}at(6){{.*}}element 6{{.*}}is not there
