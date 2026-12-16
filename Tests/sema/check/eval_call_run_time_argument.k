// A call of an `eval fn` from run-time code is replaced by its result at
// compile time, so an argument that reads a parameter or a `var` is an
// error at the argument. A `const` local, an element or field of an `eval`
// value and a generic value parameter are compile-time and stay accepted.

eval fn sq(x: i32) -> i32 { return x * x }

eval A = [1, 2, 3]

fn <eval N: i32> twice() -> i32 { return sq(N) + sq(N) }

fn f(p: i32) -> i32 {
    var a: i32 = 2
    const c: i32 = 3
    var r = sq(a)
    r += sq(p + 1)
    r += sq(sq(a))
    r += sq(c)
    r += sq(A[1])
    return r + twice<2>()
}

fn main() -> i32 {
    return f(1)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: eval_call_run_time_argument.k:15:16: error [SC192E]: an argument of eval function 'sq' must be evaluable at compile time; this is a run-time value
// CHECK: eval_call_run_time_argument.k:13:9: note [SC192N]: 'a' is declared here, not as 'eval'
// CHECK: eval_call_run_time_argument.k:16:13: error [SC192E]: an argument of eval function 'sq' must be evaluable at compile time; this is a run-time value
// CHECK: eval_call_run_time_argument.k:17:16: error [SC192E]: an argument of eval function 'sq' must be evaluable at compile time; this is a run-time value
// CHECK-NOT: error
