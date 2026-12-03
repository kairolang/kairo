// The deferred builtin macros that have no expansion yet, and a misuse of
// one that does: `include!` and `embed!` are reported as not yet supported
// (SC116E) at the macro, never as a stray token the parser cannot read;
// `unreachable_unchecked!` takes no message (R009E). `todo!()` and
// `unreachable!()` in the same file give no error of their own.

fn later() -> i32 {
    todo!()
}

fn never() -> i32 {
    unreachable!("never")
}

fn dead() -> i32 {
    unreachable_unchecked!("no message here")
}

fn main() -> i32 {
    var b = embed!("no_such_file.bin")
    return 0
}

include!("no_such_file.k")

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// RUN: not %kairo %s --type-check-only
// CHECK-DAG: builtin_crash_macro_errors.k:16:5: error [R009E]: builtin 'unreachable_unchecked!' takes no arguments
// CHECK-DAG: builtin_crash_macro_errors.k:20:13: error [SC116E]: 'embed!' is not yet supported
// CHECK-DAG: builtin_crash_macro_errors.k:24:1: error [SC116E]: 'include!' is not yet supported
