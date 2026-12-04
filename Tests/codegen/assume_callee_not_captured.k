// `@assume(c)` reaches the builtin `__builtin_assume` even where a user
// function or a local of that name is in scope: the user's function is never
// called, and at -O0 a false condition still traps at the statement.

import std::io::println

// takes the same argument, returns normally, prints: taking the call would
// show on stdout and drop the assumption
fn __builtin_assume(b: bool) {
    println(f"user assume {b}")
}

fn div_fn(n: i32, d: i32) -> i32 {
    @assume(d > 0)
    return n / d
}

fn div_local(n: i32, d: i32) -> i32 {
    var __builtin_assume = 3
    println(f"local {__builtin_assume}")
    @assume(d > 0)
    return n / d
}

fn main(argc: i32) -> i32 {
    // argc is 1 with no arguments and 2 with one: the divisor is 1 or 0.
    eval if defined!(LOCAL) {
        return div_local(10, 2 - argc) - 10
    } else {
        return div_fn(10, 2 - argc) - 10
    }
}

// a user function spelled like the builtin, called by name, is not the
// builtin: no SC362W at its call
eval if defined!(UNREACH) {
    fn __builtin_unreachable(code: i32) -> i32 {
        return code
    }

    fn user_unreachable() -> i32 {
        return __builtin_unreachable(4)
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only -O1 2>&1 || true; } | %FileCheck %s --check-prefix=O1 --implicit-check-not='error ['
// O1: assume_callee_not_captured.k:14:5: warning [SC362W]: '@assume' is unchecked at this optimization level: a false condition is undefined behavior; wrap it in 'unsafe' to acknowledge
// O1: assume_callee_not_captured.k:21:5: warning [SC362W]: '@assume' is unchecked at this optimization level: a false condition is undefined behavior; wrap it in 'unsafe' to acknowledge
//
// RUN: { %kairo %s --type-check-only -O1 -DUNREACH 2>&1 || true; } | %FileCheck %s --check-prefix=UNR --implicit-check-not='error ['
// UNR-NOT: '__builtin_unreachable' is unchecked
//
// REQUIRES: clang
// RUN: rm -rf %t.d %t.fn.exe %t.loc.exe
// RUN: %kairo %s -O0 -o %t.fn.exe --cache-dir %t.d
// RUN: %t.fn.exe > %t.fn.out
// RUN: %FileCheck %s --check-prefix=FN --allow-empty < %t.fn.out
// FN-NOT: user assume
// RUN: not --crash %t.fn.exe one
//
// RUN: %kairo %s -DLOCAL -O0 -o %t.loc.exe --cache-dir %t.d
// RUN: %t.loc.exe > %t.loc.out
// RUN: %FileCheck %s --check-prefix=LOC < %t.loc.out
// LOC: local 3
// LOC-NOT: user assume
// RUN: not --crash %t.loc.exe one
