fn t(const a: [i32; outer(3)]) -> i32 {
    return a[2]
}

fn u(const a: [i32; spin(2)]) -> i32 {
    return a[1]
}

eval fn spin(x: usize) -> usize {
    var n: usize = 0
    while n < 900 {
        n += 1
    }

    return x
}

eval fn outer(x: usize) -> usize {
    var n: usize = 0
    while n < 900 {
        n += 1
    }

    var a: [usize; spin(2)] = [x, 1]
    return a[0]
}

fn main() -> i32 {
    var x: [i32; 3] = [1, 2, 3]
    var y: [i32; 2] = [1, 2]
    return t(x) + u(y)
}

// Each value has the whole step budget, whatever asks for it: `spin(2)` in
// the running body of `outer` is the `spin(2)` of `main`.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-const-eval-steps=10000 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: {{error|warning}}
