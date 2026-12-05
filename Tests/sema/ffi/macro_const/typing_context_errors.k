// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// A C macro whose value does not fit the type its context asks for is an
// error, as an unsuffixed literal is: 4005 does not fit in a u8 parameter
// or a u8 variable. typing_context.k: the same value into u16 is accepted.
ffi "c++" import "typing_dev.h"

fn take8(v: u8) -> u8 {
    return v
}

fn main() -> i32 {
    var x = take8(DEV_PORT!)
    var y: u8 = DEV_PORT!
    return 0
}

// CHECK: typing_context_errors.k:12:13: error [SC063E]: no matching overload for call to 'take8'
// CHECK: typing_context_errors.k:13:17: error [SC075E]: literal '{{.*}}' does not fit in 'u8'
