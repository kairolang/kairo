// aarch64 and riscv64 UEFI images after ExitBootServices, whose console goes
// with boot services: a crash! writes its report to the UART the ACPI SPCR
// table names (aarch64) or the SBI firmware's console (riscv64) and halts,
// where it used to trap into the firmware's exception dump; a CPU fault
// reaches the program's @handler(signal) through the runtime's own trap
// vectors. (inputs/heap_program.k EBS, inputs/fault_ebs_program.k)

// CHECK: after exit_boot_services: 16 MiB true, consistent true
// CHECK-NOT: Exception
// FAULT: mine: kairo: segmentation fault (SIGSEGV)

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-aarch64-uefi || sysroot-riscv64-uefi
// RUN: rm -f %t.aa64.efi %t.rv64.efi %t.aa64f.efi %t.rv64f.efi
// RUN: %if sysroot-aarch64-uefi %{ %kairo %S/inputs/heap_program.k -DEBS --target=aarch64-unknown-uefi -o %t.aa64.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64.efi --until "consistent" --timeout 60 | %FileCheck %s %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo %S/inputs/heap_program.k -DEBS --target=riscv64-unknown-uefi -o %t.rv64.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64.efi --until "consistent" --timeout 60 | %FileCheck %s %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo %S/inputs/fault_ebs_program.k --target=aarch64-unknown-uefi -o %t.aa64f.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64f.efi --until "SIGSEGV" --timeout 60 | %FileCheck %s --check-prefix=FAULT %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo %S/inputs/fault_ebs_program.k --target=riscv64-unknown-uefi -o %t.rv64f.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64f.efi --until "SIGSEGV" --timeout 60 | %FileCheck %s --check-prefix=FAULT %}
