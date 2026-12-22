// A C++ function pointer parameter that leaves a generic argument unbound
// picks no instance, so the generic function's name is no value there.

ffi "c++" import "generic_fn_to_c_pointer.h"

fn <T, U> sealed(x: i32) -> i32 {
    return x
}

fn <T, U = i32> half(x: T) -> T {
    return x
}

fn <eval N: i32 = 3> plus(x: i32) -> i32 {
    return x + N
}

fn main() -> i32 {
    guard(sealed, 0)
    guard(half, 0)
    guard(plus, 0)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: generic_fn_to_c_pointer_errors.k:19:11: error [SC094E]: 'sealed' is a generic function
// CHECK: generic_fn_to_c_pointer_errors.k:20:11: error [SC094E]: 'half' is a generic function
// CHECK: generic_fn_to_c_pointer_errors.k:21:11: error [SC094E]: 'plus' is a generic function
// CHECK-NOT: error [
