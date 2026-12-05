// A C macro that is no integer constant, read as an array length: the
// macro's error, with its note, and no second error saying the length is
// not a constant.

ffi "c" import "errors.h"

fn main() -> i32 {
    var arr: [i32; FLT!] = [1]
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: errors_array_len.k:8:20: error [R001E]: 'FLT' is a C macro that cannot be used as an integer constant: '1.5' is a floating constant
// CHECK-NEXT: errors.h:4:9: note [R001N]: 'FLT' is defined here
