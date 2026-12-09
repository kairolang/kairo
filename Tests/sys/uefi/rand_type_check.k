// sys::rand builds on UEFI at the target's default CPU, whatever the CPU has:
// the firmware's RNG protocol is the source on every architecture, and the
// processor's (RDRAND and RDSEED, RNDR) is chosen by what sys::cpu reads at
// run time, not by the build's baseline. riscv64 has the protocol alone.

fn main() -> i32 {
    return 0
}

// CHECK-NOT: error

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi, sysroot-aarch64-uefi, sysroot-riscv64-uefi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-uefi %S/../lib/use_base.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-unknown-uefi %S/../lib/use_base.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target riscv64-unknown-uefi %S/../lib/use_base.k 2>&1 | %FileCheck --allow-empty %s
