// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
//
// A scoped C++ enum does not promote: `&` on it stays rejected.

ffi "c++" import "unscoped_enum_bitwise.h"

fn main() -> i32 {
    var s = mk()
    var r = s & s
    return 0
}

// CHECK: error [SC066E]: no operator '&' for operands 'Scoped' and 'Scoped'
