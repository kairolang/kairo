// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
//
// A non-bool result of an imported C++ comparison is not a bool: it does not
// convert to one implicitly.

ffi "c++" import "cxx_compare_result_type.h"

fn main() -> i32 {
    var p = PEq { v: 1 }
    var q = PEq { v: 1 }
    // CHECK: error [SC028E]: cannot convert 'Proxy' to 'bool'
    var bad: bool = p == q
    return 0
}
