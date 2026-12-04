// In an eval context `a.size()` on a fixed array whose length is an eval
// call is the slice view's run-time call: Sema does not know the length as
// a number, so the eval context's rules apply to the call and to `a`.

eval fn three() -> usize {
    return 3
}

fn main() -> i32 {
    var  a: [i32; three()] = [1, 2, 3]
    eval N                 = a.size()
    return N as i32
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: eval_call_extent_size_eval_reject.k:11:30: error [SC189E]: an eval context can call only 'eval' functions; 'size' is a function that is not 'eval'
// CHECK: eval_call_extent_size_eval_reject.k:11:30: error [SC189E]: an eval context reads only compile-time values; 'a' is a run-time local
