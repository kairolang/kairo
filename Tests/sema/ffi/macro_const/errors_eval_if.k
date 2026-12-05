// A C macro that is no integer constant, read by a file-scope `eval if`
// condition: the macro's error, with its note, and no second error saying
// the condition cannot be evaluated.

ffi "c" import "errors.h"

eval if FN! > 0 {
    fn branch() -> i32 { return 1 }
} else {
    fn branch() -> i32 { return 0 }
}

fn main() -> i32 { return branch() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: errors_eval_if.k:7:9: error [R001E]: 'FN' is a C macro that cannot be used as an integer constant: it is a function-like macro
// CHECK-NEXT: errors.h:2:9: note [R001N]: 'FN' is defined here
