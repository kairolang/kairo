// sys::fs on the legacy tier type-checks on every x86 target with no OS:
// 16-bit code (int 13h), protected mode and long mode (ATA PIO). Long mode
// has no loader here yet, so it is checked and not run.

// CHECK-NOT: error

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-none-elf %S/inputs/fs_ops.k 2>&1 | FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-elf %S/inputs/fs_ops.k 2>&1 | FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-code16 %S/inputs/fs_ops.k 2>&1 | FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-code16 %S/inputs/int13_disk.k 2>&1 | FileCheck --allow-empty %s
