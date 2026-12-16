// A limit in an `eval if` arm that waits for the late fold (its condition
// reads a type fact) is reported once the fold keeps the arm, and not at all
// when it drops it.

fn main() -> i32 {
    eval if sizeof u32 == 8 {
        var a = i32::EPSILON
    }

    eval if sizeof u32 == 4 {
        var b = byte::MIN
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: eval_if_waiting_primitive_limit.k:11:17: error [R024E]: 'byte' has no 'MIN'
