// A closure written `-> !` has the type `fn () -> !`: calling it gives a
// value of type `!`, which joins any type, so `if c => k else => die()` is an
// i32 (never_arm.k does the same with a function). With the `!` dropped the
// closure was `fn ()` returning void and the arms did not join.

fn pick(c: bool, k: i32) -> i32 {
    var die = fn () -> ! { while true { } }
    var v   = if c => k else => die()
    return v
}

fn main() -> i32 {
    return pick(true, 9)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 9
