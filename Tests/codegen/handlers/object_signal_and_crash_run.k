// A program with its own `@handler(crash)` and `@handler(signal)`, compiled
// and linked in two steps: the link takes the runtime that installs the fault
// handlers, though no crash of the program is left for it to end.

ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"
ffi "c" import "unistd.h"

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    unsafe {
        _Exit(7)
    }
}

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    unsafe {
        printf("signal handler: %d\n", signal)
        fflush(&null)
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
// RUN: rm -rf %t.d %t.o %t.exe
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -D__KAIRO_CRASH_HANDLER_SET__ -D__KAIRO_SIGNAL_HANDLER_SET__ -c --emit-scope=inputs -o %t.o --cache-dir %t.d
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/lib-cache %kairo %t.o -D__KAIRO_CRASH_HANDLER_SET__ -D__KAIRO_SIGNAL_HANDLER_SET__ --kairo-lib -o %t.exe
// RUN: { %t.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// CHECK: signal handler: 11
// CHECK-NEXT: status 8
