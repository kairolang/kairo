// A --freestanding BIOS program that defines no @handler(crash) still has
// one: the os layer's, which writes the message to the serial port and
// halts. The compiler says that default runs (SC392W) instead of asking for
// a handler. Here the second stage fails an assert.

fn check(n: i32) -> i32 {
    assert n > 0
    return n
}

fn main() -> i32 {
    return check(-1)
}

// WARN: freestanding_crash_run.k:11:4: warning [SC392W]: the program defines no '@handler(crash)': when it crashes, the target's default handler runs
// WARN-NOT: error
// CHECK: kairo: assertion failed at {{.*}}freestanding_crash_run.k:7:5: assert n > 0

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.s1 %t.s2
// RUN: %kairo %S/inputs/stage1.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=flat -o %t.s2 2>&1 | %FileCheck %s --check-prefix=WARN
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 --until "assert n > 0" | %FileCheck %s
