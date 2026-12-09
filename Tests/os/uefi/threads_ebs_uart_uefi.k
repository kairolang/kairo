// sys::osthread on aarch64 and riscv64 UEFI images whose first thread is
// created after ExitBootServices: the counter's rate was measured with the
// firmware's Stall as boot services ended (RISC-V's processor never says
// it; aarch64 reads CNTFRQ), so a thread sleeps 20 ms and is joined. The
// firmware's console is gone by then: the line goes to the virt UART.
// (../legacy/inputs/threads_program.k, ../legacy/inputs/threads_uart.c)

// CHECK: threads ebs: slept 20 ms true, flag 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-aarch64-uefi || sysroot-riscv64-uefi
// RUN: rm -rf %t.sys %t.aa64.efi %t.rv64.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %if sysroot-aarch64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k %S/../legacy/inputs/threads_uart.c -DEBS -DUART --target=aarch64-unknown-uefi -o %t.aa64.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64.efi --until "flag" | %FileCheck %s %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k %S/../legacy/inputs/threads_uart.c -DEBS -DUART --target=riscv64-unknown-uefi -o %t.rv64.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64.efi --until "flag" | %FileCheck %s %}
