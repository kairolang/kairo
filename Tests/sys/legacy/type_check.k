// The pipe stand-in type-checks on the x86 targets with no OS, which are
// the legacy tier; tty type-checks there in 32-bit x86 code, and on
// x86_64, where the BIOS cannot be called, it fails the build with the
// reason.

// CHECK-NOT: error
// LONG: error [{{[A-Z0-9]+}}]: "tty on legacy needs 32-bit x86 code: the BIOS is called in real mode"

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-none-elf %S/inputs/use_pipe.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-elf %S/inputs/use_pipe.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-code16 %S/inputs/use_pipe.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-code16 %S/inputs/use_tty.k 2>&1 | %FileCheck --allow-empty %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-none-elf %S/inputs/use_tty.k 2>&1 || true; } | %FileCheck %s --check-prefix=LONG
