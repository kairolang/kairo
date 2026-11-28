// A write through `*x` over a mutable C++ range of const elements is a Kairo
// error at the write: the binder points to const.

ffi "c++" import "cxx_const_element_range.h"

fn main() -> i32 {
    var r = ce::ConstInts{}
    for *x in r {
        *x = 0
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: cxx_const_element_range_err.k:9:9: error [SC071E]: cannot assign to '*x': 'x' points to const
// CHECK: cxx_const_element_range_err.k:8:10: note [I900N]: 'x' declared as a pointer to const here
// CHECK-NOT: CL001E
