// A Kairo shared library holds a runtime of its own. Given by path ahead of the
// Kairo library, it does not stand in for the program's: a fault still reaches
// the program's `@handler(signal)`.

ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"
ffi "c" import "unistd.h"

ffi "c" {
    fn lib_add(a: i32, b: i32) -> i32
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
    var zero = unsafe (lib_add(2, -2)) as usize * unsafe (getpid()) as usize
    var unsafe *p = unsafe (zero as unsafe *i32)
    unsafe {
        *p = 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot, system-linux, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'ffi "c" {\n    pub fn lib_add(a: i32, b: i32) -> i32 {\n        if a == 12345 { crash!("lib") }\n        return a + b\n    }\n}\n' > %t.d/lib.k
// RUN: %kairo %t.d/lib.k --shared -o %t.d/libk.so
// RUN: %nm -D %t.d/libk.so | %FileCheck %s --check-prefix=HOLDS
// HOLDS: T kairo_rt_signal
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -c --emit-scope=inputs -o %t.d/main.o --cache-dir %t.d/c
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/lib-cache %kairo %t.d/main.o %t.d/libk.so --kairo-lib -o %t.d/a.exe
// RUN: { %t.d/a.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// CHECK: signal handler: 11
// CHECK-NEXT: status 8
