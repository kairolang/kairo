// A thread with a 64 KiB stack prints from about 6 KiB above its limit on
// x86_64, aarch64 and riscv64 UEFI: the runtime's firmware calls from a
// thread other than main run on the firmware gate's 128 KiB stack, one at a
// time, and aarch64 gets x18 back after each. (../legacy/inputs/
// threads_program.k)

// CHECK: threads fwstack: printed from deep in a 64 KiB stack
// CHECK-NEXT: threads fwstack: joined

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, shell
// RUN: rm -rf %t.sys %t.efi %t.aa64.efi %t.rv64.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DFWSTACK --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "done" | %FileCheck %s %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DFWSTACK --target=aarch64-unknown-uefi -o %t.aa64.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64.efi --until "done" | %FileCheck %s %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DFWSTACK --target=riscv64-unknown-uefi -o %t.rv64.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64.efi --until "done" | %FileCheck %s %}
