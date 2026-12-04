// A fixed array whose length is an eval call has its slice view's `size()`,
// but Sema does not know that length as a number: the call is no
// compile-time constant, so it cannot be an array length or an eval
// binding's value. It is the view's run-time call, never a fold to 0.

eval fn three() -> usize {
    return 3
}

fn main() -> i32 {
    var a: [i32; three()] = [1, 2, 3]
    var b: [u8; a.size()]
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: eval_call_extent_size_reject.k:12:17: error [SC192E]: an array length must be computed at compile time
