// A nullable `fn` type is printed in parentheses: `fn (i32) -> i32?` is the
// function that returns an `i32?`.

fn takes(f: (fn(i32) -> i32)?, g: fn(i32) -> i32?) { }

fn raw(f: (unsafe fn(i32))?) { }

fn main() -> i32 {
    takes(1, null)
    takes(null, 2)
    raw(3)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: to parameter 'f' of type '(fn (i32) -> i32)?'
// CHECK: to parameter 'g' of type 'fn (i32) -> i32?'
// CHECK: to parameter 'f' of type '(unsafe fn (i32))?'
