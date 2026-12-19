// The program of handler_required.k with its `@handler(crash)` defined: the
// target with no operating system has what it needs, and nothing is reported.

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

fn check(n: i32) -> i32 {
    assert n > 0
    return n
}

fn main() -> i32 {
    return check(1)
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only --freestanding 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: error
// CHECK-NOT: SC39
