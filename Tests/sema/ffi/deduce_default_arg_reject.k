// A defaulted argument of an imported class template is not deduced from:
// `Box<T>` is `Box<T, Tag<T>>`, so a `Box<i32, Tag<f64>>` deduces T := i32,
// and the parameter, `Box<i32, Tag<i32>>`, does not take it.

ffi "c++" import "deduce_default_arg.h"

fn <T> unbox(const b: Box<T>) -> T {
    return b.v
}

fn main() -> i32 {
    var odd: Box<i32, Tag<f64>>
    return unbox(odd)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: deduce_default_arg_reject.k:13:18: error [SC028E]: cannot convert 'Box<i32, Tag<f64>>' to 'Box<i32, Tag<i32>>'
