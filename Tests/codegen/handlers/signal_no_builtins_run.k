// Under --no-builtins on a hosted target the runtime's objects join a link
// only when something names them. A `@handler(signal)` brings in the one that
// installs the fault handlers, in a build of one step too.

ffi "c" import "stdlib.h"
ffi "c" import "unistd.h"

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    unsafe {
        _Exit(8)
    }
}

fn main() -> i32 {
    var unsafe *p = unsafe ((unsafe (getpid()) as usize * 0) as unsafe *i32)
    unsafe {
        *p = 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// UNSUPPORTED: host-windows
// RUN: rm -f %t.exe
// RUN: %kairo %s --no-builtins --no-syslib --no-stdlib -o %t.exe
// RUN: { %t.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// CHECK: status 8
