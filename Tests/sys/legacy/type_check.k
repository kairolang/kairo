// The pipe stand-in and tty type-check on the x86 targets with no OS, the
// legacy tier: 16-bit code, which calls the BIOS, and protected and long
// mode, which drive the VGA text buffer, COM1 and the PS/2 keyboard.

// CHECK-NOT: error

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-none-elf %S/inputs/use_pipe.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-elf %S/inputs/use_pipe.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-code16 %S/inputs/use_pipe.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-code16 %S/inputs/use_tty.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-elf %S/inputs/use_tty.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-none-elf %S/inputs/use_tty.k 2>&1 | %FileCheck --allow-empty %s
