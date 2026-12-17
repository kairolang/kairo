// A repeat count reaches the same size check whether it is written, a named
// eval constant or the outer count of nested repeats, and a count under the
// limit is not an error however large: 2^40 bytes fits the largest object.
// Bodies live in their own file, see array_too_large_repeat.k.

eval HUGE: usize = 2305843009213693952

fn named() -> i32 {
// CHECK: :[[@LINE+1]]:19: error [SC498E]: an array of 2305843009213693952 elements, each at least 1 byte, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
    var r = [0u8; HUGE]
    return 0
}

fn nested() -> i32 {
// CHECK: :[[@LINE+1]]:33: error [SC498E]: an array of 4294967296 elements, each at least 4294967296 bytes, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
    var r = [[0u8; 4294967296]; 4294967296]
    return 0
}

fn under() -> i32 {
    var r = [0u8; 1099511627776]
    return 0
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
