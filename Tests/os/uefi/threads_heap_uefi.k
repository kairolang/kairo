// sys::osthread on x86_64, aarch64 and riscv64 UEFI images, where threads share
// the boot core and switch when they wait, sleep, yield or end. Three threads
// allocate and free strings from mimalloc at once, and a fourth frees the
// blocks the main thread allocated. (../legacy/inputs/threads_program.k)

// CHECK: threads heap: 252500 252500 252500, handed back 0

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, shell
// RUN: rm -rf %t.sys %t.efi %t.aa64.efi %t.rv64.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DHEAP --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "done" | %FileCheck %s %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DHEAP --target=aarch64-unknown-uefi -o %t.aa64.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64.efi --until "done" | %FileCheck %s %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DHEAP --target=riscv64-unknown-uefi -o %t.rv64.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64.efi --until "done" | %FileCheck %s %}
