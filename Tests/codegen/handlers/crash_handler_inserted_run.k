// The crashes the compiler inserts itself reach the program's
// `@handler(crash)` too: a failed `assert`, a fixed array read past its
// extent, an integer division by zero. Each hands the handler the message
// the runtime would have printed, and 134.

ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    unsafe {
        printf("handler: %.*s (%d)\n", len as i32, msg as unsafe *const u8, code)
        fflush(&null)
        _Exit(7)
    }
}

@no_inline
fn at(x: usize) -> usize {
    return x
}

@no_inline
fn zero() -> i32 {
    return 0
}

fn get(const a: [i32; 3], i: usize) -> i32 {
    return a[i]
}

fn main() -> i32 {
    var r = 0
    eval if defined!(ASSERT) {
        assert zero() == 1
    } else if defined!(INDEX) {
        var a: [i32; 3] = [1, 2, 3]
        r = get(a, at(3))
    } else {
        r = 10 / zero()
    }

    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.a.exe %t.i.exe %t.z.exe
// RUN: %kairo %s -DASSERT -o %t.a.exe --cache-dir %t.d
// RUN: { %t.a.exe 2>&1; echo "status $?"; } | %FileCheck %s --check-prefix=ASSERT
// ASSERT: handler: kairo: assertion failed at {{.*}}crash_handler_inserted_run.k:36:9: assert zero() == 1 (134)
// ASSERT: status 7
// RUN: %kairo %s -DINDEX -o %t.i.exe --cache-dir %t.d
// RUN: { %t.i.exe 2>&1; echo "status $?"; } | %FileCheck %s --check-prefix=INDEX
// INDEX: handler: index 3 is out of bounds for length 3 (134)
// INDEX: status 7
// RUN: %kairo %s -o %t.z.exe --cache-dir %t.d
// RUN: { %t.z.exe 2>&1; echo "status $?"; } | %FileCheck %s --check-prefix=ZERO
// ZERO: handler: kairo: division by zero (134)
// ZERO: status 7
