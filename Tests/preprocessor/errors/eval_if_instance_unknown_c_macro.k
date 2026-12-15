// A bare `NAME!` in a file that imports a C header, which no header
// defines, is an unknown macro: in an `eval if` a generic function decides
// per instance it is reported for the instance that takes the branch, and in
// a kept branch of one decided for the whole function, where it is read.

ffi "c" import "unknown_bare_macro.h"

fn <T> each(x: T) -> i32 {
    eval if sizeof T > 4 {
        return MISSING_EACH!
    }

    return 0
}

fn <T> whole(x: T) -> i32 {
    eval if sizeof i32 == 4 {
        return MISSING_KEPT!
    } else {
        return MISSING_DROPPED!
    }
}

fn main() -> i32 {
    return each(1 as i32) + whole(1 as i32)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: eval_if_instance_unknown_c_macro.k:18:16: error [R013E]: unknown macro 'MISSING_KEPT!'
