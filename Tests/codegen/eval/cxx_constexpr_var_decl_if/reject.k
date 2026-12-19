// A C++ variable that is not `constexpr` stays a run-time value to a
// declaration-scope `eval if`, `const int` and `inline` included.
ffi "c++" import "consts.h"

eval if K_CONST > 3 {
    fn a() -> i32 {
        return 1
    }
} else {
    fn a() -> i32 {
        return 0
    }
}

eval if K_MUT > 3 {
    fn b() -> i32 {
        return 1
    }
} else {
    fn b() -> i32 {
        return 0
    }
}

fn main() { }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: reject.k:5:9: error [SC230E]: the condition of an 'eval if' outside a function body must fold before names are resolved; 'K_CONST' is not an 'eval' constant
// CHECK-DAG: reject.k:15:9: error [SC230E]: the condition of an 'eval if' outside a function body must fold before names are resolved; 'K_MUT' is not an 'eval' constant
