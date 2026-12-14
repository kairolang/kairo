// An eval context cannot read the size of a runtime array: it is a
// run-time value. A repeat literal as a lane vector has no lowering yet.
fn f(n: usize) -> usize {
    var a: [u8; n]
    eval K = sizeof a
    eval L = alignof a
    return K + L
}

fn lanes() {
    var w = [1.0f32; 4] as __builtin_f32x4
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: repeat_sizeof_errors.k:5:14: error [SC194E]: the size of a runtime-sized array is known only at run time; an eval context cannot read it
// CHECK: repeat_sizeof_errors.k:11:13: error [SC116E]: the repeat literal '[x; n]' as a lane vector is not yet supported
