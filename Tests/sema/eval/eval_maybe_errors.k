// An `eval(maybe) fn` has its body checked against the eval restrictions
// where it is declared: the first construct that is not allowed is reported,
// with a note at the `eval(maybe)`; the rest of the body is not. Calling it
// from run-time code with run-time arguments is not an error.

fn plain(x: i32) -> i32 {
    return x
}

eval(maybe) fn calls_plain(x: i32) -> i32 {
    var a = plain(x)
    var b = plain(a)
    return b
}
// ERR-DAG: eval_maybe_errors.k:[[#@LINE-5]]:1: note [SC189N]: 'calls_plain' is declared 'eval(maybe)': an eval context may call it, so its body follows the eval rules
// ERR-DAG: eval_maybe_errors.k:[[#@LINE-5]]:13: error [SC189E]: an eval context can call only 'eval' functions; 'plain' is a function that is not 'eval'
// ERR-DAG: eval_maybe_errors.k:[[#@LINE-11]]:1: note [SC189N]: 'plain' is declared here

eval(maybe) fn takes_pointer(p: *i32) -> i32 {
    return 1
}
// ERR-DAG: eval_maybe_errors.k:[[#@LINE-3]]:1: note [SC189N]: 'takes_pointer' is declared 'eval(maybe)': an eval context may call it, so its body follows the eval rules
// ERR-DAG: eval_maybe_errors.k:[[#@LINE-4]]:30: error [SC188E]: an 'eval' function cannot take a pointer; 'p' is '*i32': there is no addressable memory at compile time

eval(maybe) fn fine(x: i32) -> i32 {
    var t = x * 2
    for var k = 0; k < 3; ++k {
        t += k
    }

    return t
}

eval TWICE = fine(2)

fn run_time(n: i32) -> i32 {
    return fine(n) + fine(n + 1)
}

fn main() -> i32 {
    return run_time(TWICE)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=ERR --implicit-check-not="error [" --implicit-check-not="warning ["
