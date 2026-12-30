// sys::osthread under UEFI: a thread's exit frees the storage its allocator
// scopes made the scope stack allocate, after the destructors of its
// thread_local variables. (../legacy/inputs/scope_threads_program.k)

// CHECK: scope threads: 510 ran, 1020 blocks made, bounded true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, shell
// RUN: rm -rf %t.sys %t.efi %t.aa64.efi %t.rv64.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -I %S/../../alloc/inputs %S/../legacy/inputs/scope_threads_program.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "done" | %FileCheck %s %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo --sys-dir %t.sys -I %S/../../alloc/inputs %S/../legacy/inputs/scope_threads_program.k --target=aarch64-unknown-uefi -o %t.aa64.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64.efi --until "done" | %FileCheck %s %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo --sys-dir %t.sys -I %S/../../alloc/inputs %S/../legacy/inputs/scope_threads_program.k --target=riscv64-unknown-uefi -o %t.rv64.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64.efi --until "done" | %FileCheck %s %}
