// An `eval(maybe) fn` also runs at run time, so an argument it passes to an
// `eval fn` must be known at compile time: a parameter or a `var` is an error
// at the argument, reported where the function is declared whether or not it
// is called. A literal, an `eval` constant, a generic value parameter, an
// `eval(maybe)` callee and an `eval fn` passing its own parameter stay
// accepted.

eval fn twice(x: i32) -> i32 { return x * 2 }

eval(maybe) fn loose(x: i32) -> i32 { return x }

eval fn own(x: i32) -> i32 { return twice(x) }

eval K = 4

eval(maybe) fn fine(x: i32) -> i32 {
    return twice(3) + twice(K) + loose(x) + own(K) + twice(loose(K))
}

eval(maybe) fn <eval N: i32> value_param() -> i32 { return twice(N) }

eval(maybe) fn from_param(x: i32) -> i32 { return twice(x) }
// CHECK-DAG: eval_maybe_run_time_argument.k:[[#@LINE-1]]:57: error [SC192E]: an argument of eval function 'twice' must be evaluable at compile time; this is a run-time value
// CHECK-DAG: eval_maybe_run_time_argument.k:[[#@LINE-2]]:1: note [SC189N]: 'from_param' is declared 'eval(maybe)'

eval(maybe) fn from_local(x: i32) -> i32 {
    var k = x + 1
    return twice(k)
}
// CHECK-DAG: eval_maybe_run_time_argument.k:[[#@LINE-2]]:18: error [SC192E]: an argument of eval function 'twice' must be evaluable at compile time; this is a run-time value

eval(maybe) fn through_maybe(x: i32) -> i32 { return twice(loose(x)) }
// CHECK-DAG: eval_maybe_run_time_argument.k:[[#@LINE-1]]:66: error [SC192E]: an argument of eval function 'twice' must be evaluable at compile time; this is a run-time value

fn main() -> i32 { return fine(K) + own(K) }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
