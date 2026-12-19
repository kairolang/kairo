// sys::cpu type-checks on UEFI, where x86 asks CPUID and aarch64 reads the ID registers.
// Warnings are not checked: a UEFI program with no @handler(crash) gets one.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi, sysroot-aarch64-uefi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-uefi %S/cpu_lib/use_cpu.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-unknown-uefi %S/cpu_lib/use_cpu.k 2>&1 | %FileCheck --allow-empty %s
// CHECK-NOT: error
