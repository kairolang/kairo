// sys::osthread on x86_64, aarch64 and riscv64 UEFI images, where threads share
// the boot core and switch when they wait, sleep, yield or end. A `thread`
// global per thread: three threads start from its initial value and add to it,
// the main thread's stays its own. (../legacy/inputs/threads_program.k)

// CHECK: threads tls: 1701 1702 1703, main 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, shell
// RUN: rm -rf %t.sys %t.efi %t.aa64.efi %t.rv64.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DTLS --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "done" | %FileCheck %s %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DTLS --target=aarch64-unknown-uefi -o %t.aa64.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64.efi --until "done" | %FileCheck %s %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DTLS --target=riscv64-unknown-uefi -o %t.rv64.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64.efi --until "done" | %FileCheck %s %}
