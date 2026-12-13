// A CPU exception in a loongarch64 UEFI image before ExitBootServices, on
// the boot core while the firmware still has its interrupts: the image's
// exception entry takes it (its pc is the image's), so the report is the
// runtime's and goes through the program's handlers, then the image exits
// to the firmware with EFI_ABORTED. An exception at a pc outside the image
// still goes to the firmware's own entry.
// (inputs/threads_la_ebs.k, inputs/threads_la_trap.c)

// CHECK: kairo: CPU exception 12 at 0x
// CHECK: Aborted

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-loongarch64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_la_ebs.k %S/inputs/threads_la_trap.c -DFWFAULT --target=loongarch64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.efi --until "Aborted" --timeout 60 | %FileCheck %s %}
