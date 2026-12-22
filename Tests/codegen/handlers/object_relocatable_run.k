// A relocatable link's output holds the runtime, and linked again it brings no
// second copy: neither with a `@handler(signal)`, whose fault handlers the
// first link installs, nor in a program without one.

ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"
ffi "c" import "unistd.h"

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
// REQUIRES: kcc, default-sysroot, system-linux, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -c --emit-scope=inputs -o %t.d/sig.o --cache-dir %t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kcc -nostdlib -no-pie -Wl,-r %t.d/sig.o -o %t.d/sig.r.o
// RUN: %nm %t.d/sig.r.o | %FileCheck %s --check-prefix=HELD
// HELD-DAG: T kairo_rt_crash
// HELD-DAG: T kairo_rt_signal
// RUN: env KAIRO_NO_CACHE=0 %kcc %t.d/sig.r.o -o %t.d/sig.exe
// RUN: { %t.d/sig.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// CHECK: signal handler: 11
// CHECK-NEXT: status 8
// RUN: printf 'fn main() -> i32 {\n    crash!("boom")\n}\n' > %t.d/plain.k
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/plain.k -c --emit-scope=inputs -o %t.d/plain.o --cache-dir %t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kcc -nostdlib -no-pie -Wl,-r %t.d/plain.o -o %t.d/plain.r.o
// RUN: %nm %t.d/plain.r.o | %FileCheck %s --check-prefix=HELD
// RUN: env KAIRO_NO_CACHE=0 %kcc %t.d/plain.r.o -o %t.d/plain.exe
// RUN: { %t.d/plain.exe; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=PLAIN
// PLAIN: boom
// PLAIN: status 134
