// `a.size()` of a fixed array whose length is an eval call Sema does not compute
// is the slice view's run-time call: the length is no number there, so an eval
// context's rules apply to the call and to `a`.

eval fn three() -> usize {
    var m: usize? = 3  return m ?? 0 // a nullable: the call stays a call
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
