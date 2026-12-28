// A program with a `@handler(signal)`, a Kairo shared library given by path and
// then an archive whose member was linked with -r and holds the runtime: the
// inputs keep the order they are written in. With the lazy objects ahead of the
// library the runtime's functions would be defined twice.

ffi "c" import "stdlib.h"

ffi "c" {
    fn b_func(a: i32) -> i32
    fn shared_at(i: usize) -> i32
}

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    unsafe {
        _Exit(8)
    }
}

fn main() -> i32 {
    var n = unsafe (b_func(1)) + unsafe (shared_at(0))
    if n == 777 {
        crash!("main")
    }

    return n
}

// CHECK: status 3

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, llvm-ar, llvm-nm, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'ffi "c" {\n    pub fn b_func(a: i32) -> i32 {\n        if a == 12345 { crash!("b") }\n        return a + 1\n    }\n}\n' > %t.d/b.k
// RUN: %kairo %S/inputs/dash_l_shared.k --shared -o %t.d/libshared.so --cache-dir %t.d/c
// RUN: cd %t.d && %kcc -c %s -o main.o && %kcc -c b.k -o b.o
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kcc -nostdlib -no-pie -Wl,-r b.o -o b.r.o && %llvm-ar rcs libb.a b.r.o
// RUN: %nm %t.d/b.r.o | %FileCheck %s --check-prefix=HELD
// HELD: T kairo_rt_crash
// RUN: env KAIRO_NO_CACHE=0 %kcc %t.d/main.o %t.d/libshared.so %t.d/libb.a -Wl,-rpath,%t.d -o %t.d/app
// RUN: { %t.d/app; echo "status $?"; } 2>&1 | %FileCheck %s
