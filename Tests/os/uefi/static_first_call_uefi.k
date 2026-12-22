// ../legacy/static_first_call_run.k's program over the four cores UEFI's MP
// Services lends.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, uefi-run-x86_64, shell
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/static_first_call_program.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %uefi_run x86_64 %t.efi '--qemu=-smp 4' --until "first call: done" --timeout 90 | %FileCheck %S/../legacy/static_first_call_run.k
