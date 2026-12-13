// A unit that declares a generator gets the `__kairo_each` helper.

// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s
// CHECK: struct __kairo_each
// CHECK: upto

fn upto(n: i64) -> yield i64 {
    for var i: i64 = 0; i < n; i += 1 {
        yield i
    }
}

fn main() -> i32 {
    return 0
}
