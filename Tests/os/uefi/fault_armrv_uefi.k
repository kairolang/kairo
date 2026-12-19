// CPU faults in an aarch64 or riscv64 UEFI image while boot services are
// up: the start code's vectors take them in front of the firmware's. With
// no @handler(signal) the default writes the fault's message to the console
// and the image exits (inputs/heap_program.k UD, __builtin_trap); a
// program's @handler(signal) gets a load from an unmapped address
// (inputs/fault_ebs_program.k BOOT).

// UD: kairo: illegal instruction (SIGILL)
// UD-NOT: Exception
// MINE: mine: kairo: segmentation fault (SIGSEGV)

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-aarch64-uefi || sysroot-riscv64-uefi
// RUN: rm -f %t.aa64u.efi %t.rv64u.efi %t.aa64m.efi %t.rv64m.efi
// RUN: %if sysroot-aarch64-uefi %{ %kairo %S/inputs/heap_program.k -DUD --target=aarch64-unknown-uefi -o %t.aa64u.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64u.efi --until "Aborted" --timeout 60 | %FileCheck %s --check-prefix=UD %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo %S/inputs/heap_program.k -DUD --target=riscv64-unknown-uefi -o %t.rv64u.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64u.efi --until "Aborted" --timeout 60 | %FileCheck %s --check-prefix=UD %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo %S/inputs/fault_ebs_program.k -DBOOT --target=aarch64-unknown-uefi -o %t.aa64m.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64m.efi --until "SIGSEGV" --timeout 60 | %FileCheck %s --check-prefix=MINE %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo %S/inputs/fault_ebs_program.k -DBOOT --target=riscv64-unknown-uefi -o %t.rv64m.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64m.efi --until "SIGSEGV" --timeout 60 | %FileCheck %s --check-prefix=MINE %}
