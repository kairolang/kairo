// A crash on a thread of a loongarch64 UEFI image while a second thread would
// crash too: the first masks interrupts (CRMD.IE) and takes the crash, so the
// tick cannot switch to the second in the middle of the message; exactly one
// report reaches the console, then the image exits to the firmware.
// (../legacy/inputs/threads_program.k)

// CHECK: crash 1: 10 11 12
// CHECK-NOT: crash 2

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-loongarch64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DCRASH2 --target=loongarch64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.efi --until "Aborted" --timeout 60 | %FileCheck %s %}
