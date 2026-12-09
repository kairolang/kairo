// sys::rand builds on the BIOS and bare x86 targets at their default CPU:
// RDRAND and RDSEED are found by sys::cpu at run time, not required of the
// build's baseline.

fn main() -> i32 {
    return 0
}

// CHECK-NOT: error

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-none-elf %S/../lib/use_base.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-elf %S/../lib/use_base.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-code16 %S/../lib/use_base.k 2>&1 | %FileCheck --allow-empty %s
