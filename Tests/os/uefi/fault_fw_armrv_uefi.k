// Before ExitBootServices on aarch64 and riscv64, the image's fault vectors
// take only faults whose pc is in the image. A fault in the firmware's own
// code goes on to the firmware's handler, which dumps it; the runtime
// reports nothing (FW). A fault in the image with a stack pointer no page
// maps still reaches the runtime's report, on its own stack, and the image
// returns EFI_ABORTED (BADSP). (inputs/fw_fault_program.k, inputs/fw_fault.c)

// FW-AA64: Synchronous Exception at
// FW-RV64: EXCEPT_RISCV_STORE_ACCESS_PAGE_FAULT
// FW-NOT: kairo:
// BADSP: kairo: segmentation fault (SIGSEGV)
// BADSP: {{failed to start .*: Aborted}}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-aarch64-uefi || sysroot-riscv64-uefi
// RUN: rm -f %t.aa64.efi %t.aa64b.efi %t.rv64.efi %t.rv64b.efi
// RUN: %if sysroot-aarch64-uefi %{ %kairo %S/inputs/fw_fault_program.k %S/inputs/fw_fault.c --target=aarch64-unknown-uefi -o %t.aa64.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64.efi --until "Synchronous Exception" --timeout 60 | %FileCheck %s --check-prefixes=FW,FW-AA64 %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo %S/inputs/fw_fault_program.k %S/inputs/fw_fault.c -DBADSP --target=aarch64-unknown-uefi -o %t.aa64b.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64b.efi --until "Aborted" --timeout 60 | %FileCheck %s --check-prefix=BADSP %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo %S/inputs/fw_fault_program.k %S/inputs/fw_fault.c --target=riscv64-unknown-uefi -o %t.rv64.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64.efi --until "EXCEPT_RISCV" --timeout 60 | %FileCheck %s --check-prefixes=FW,FW-RV64 %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo %S/inputs/fw_fault_program.k %S/inputs/fw_fault.c -DBADSP --target=riscv64-unknown-uefi -o %t.rv64b.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64b.efi --until "Aborted" --timeout 60 | %FileCheck %s --check-prefix=BADSP %}
