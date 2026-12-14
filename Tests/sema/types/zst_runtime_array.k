// A runtime array is never zero-sized: its type carries no length, so the
// zero-sized classifier must not read the absent extent as 0. Passing one
// for a `void` parameter or casting it `as void` is refused exactly as for
// a fixed array of the same element.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=error

fn take(v: void) -> i32 {
    return 1
}

fn f(n: usize) -> i32 {
    var a: [i32; n]
    var b: [i32; 3]
    // CHECK: zst_runtime_array.k:[[@LINE+1]]:13: error [SC063E]: no matching overload for call to 'take'
    var x = take(a)
    // CHECK: zst_runtime_array.k:[[@LINE+1]]:13: error [SC063E]: no matching overload for call to 'take'
    var y = take(b)
    return x + y
}

fn g(n: usize) {
    var a: [i32; n]
    // CHECK: zst_runtime_array.k:[[@LINE+1]]:13: error [SC027E]: no conversion from '[i32; runtime]' to 'void'
    var x = a as void
}

fn main() -> i32 {
    g(3)
    return f(3)
}
