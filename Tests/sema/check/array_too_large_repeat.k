// A repeat literal `[x; n]` has the type `[T; n]`, so a count that makes it
// larger than the largest object of the target is the same error, at the
// count. Typing a body runs only when type resolution found no error, so this
// is its own file: array_too_large.k holds the declared types.

fn lit() -> i32 {
// CHECK: :[[@LINE+1]]:19: error [SC498E]: an array of 2305843009213693952 elements, each at least 1 byte, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
    var r = [0u8; 2305843009213693952]
    return 0
}

fn wide() -> i32 {
// CHECK: :[[@LINE+1]]:19: error [SC498E]: an array of 576460752303423488 elements, each at least 4 bytes, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
    const w = [7; 576460752303423488]
    return 0
}

// the largest count that fits, and a zero-sized element at any count
fn fits() -> i32 {
    var a = [0u8; 2305843009213693951]
    var b = [(); 4611686018427387904]
    return 0
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
