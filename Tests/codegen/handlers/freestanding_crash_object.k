// A freestanding object whose program defines a `@handler(crash)`: the handler
// is the C symbol kairo_crash_handler, and the crashes the compiler inserts
// itself (a failed `assert`, a division by zero) call it. No runtime crash
// entry is left for a link to find.

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

ffi "c" fn checked_div(n: i32, d: i32) -> i32 {
    assert n > 0
    return n / d
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm
// RUN: rm -f %t.o
// RUN: %kairo %s --freestanding -c -o %t.o
// RUN: %nm %t.o | %FileCheck %s
// CHECK-DAG: T kairo_crash_handler
// CHECK-DAG: T checked_div
// CHECK-NOT: U kairo_rt_
