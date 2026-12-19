// --freestanding drops the crt objects and the default libraries from the
// link line and names the ELF entry point instead, so a kernel or bare-metal
// image is not dragged through libc startup: the os layer's start code,
// which calls main.

fn main() -> i32 { return 0 }

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl
// RUN: %kairo %s --target=x86_64-linux-musl --print-ld-args --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs | %FileCheck %s
// CHECK-NOT: crt1.o
// CHECK-NOT: -lc
// CHECK:     -e os_free_start
