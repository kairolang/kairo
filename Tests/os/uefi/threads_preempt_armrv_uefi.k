// Preemption of an aarch64 or riscv64 UEFI image's boot core while boot
// services are up. A thread spins on an atomic with no call in its loop
// until a thread created after it sets the flag: only a timer interrupt
// lets the setter run. The interrupt is the firmware's own timer, which
// reaches the scheduler through the vectors the start code puts in front of
// the firmware's. (../legacy/inputs/threads_program.k)

// CHECK: threads preempt: the spinner ended, counter 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// REQUIRES: sysroot-aarch64-uefi || sysroot-riscv64-uefi
// RUN: rm -rf %t.sys %t.aa64.efi %t.rv64.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %if sysroot-aarch64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DPREEMPT --target=aarch64-unknown-uefi -o %t.aa64.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64.efi --until "done" --timeout 60 | %FileCheck %s %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DPREEMPT --target=riscv64-unknown-uefi -o %t.rv64.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64.efi --until "done" --timeout 60 | %FileCheck %s %}
