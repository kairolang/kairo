// Thread globals in a --freestanding UEFI application: the entry gives the
// main thread its block and points the thread register at it before the
// static constructors run, then puts the firmware's back when efi_main
// returns (uefi_rt.c's os_uefi_free_start). On x86_64 and i686 the entry is
// os_free_start (free_start.c); on
// aarch64, riscv64 and loongarch64 it is uefi_start.c's. On COFF (x86_64,
// i686, aarch64) the block is in the entry's frame; on riscv64 and
// loongarch64 it is the one the driver reserves. (../legacy/inputs/tls_free_program.k)

// CHECK: tls free: 42 84

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -f %t.x64.efi %t.ia32.efi %t.aa64.efi %t.rv64.efi %t.la64.efi
// RUN: %kairo %S/../legacy/inputs/tls_free_program.k --target=x86_64-unknown-uefi --freestanding -o %t.x64.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.x64.efi --until "84" | %FileCheck %s %}
// RUN: %if sysroot-i686-uefi %{ %kairo %S/../legacy/inputs/tls_free_program.k --target=i686-unknown-uefi --freestanding -o %t.ia32.efi %}
// RUN: %if sysroot-i686-uefi && uefi-run-i686 %{ %uefi_run i686 %t.ia32.efi --until "84" | %FileCheck %s %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo %S/../legacy/inputs/tls_free_program.k --target=aarch64-unknown-uefi --freestanding -o %t.aa64.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64.efi --until "84" | %FileCheck %s %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo %S/../legacy/inputs/tls_free_program.k --target=riscv64-unknown-uefi --freestanding -o %t.rv64.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64.efi --until "84" --timeout 60 | %FileCheck %s %}
// RUN: %if sysroot-loongarch64-uefi %{ %kairo %S/../legacy/inputs/tls_free_program.k --target=loongarch64-unknown-uefi --freestanding -o %t.la64.efi %}
// RUN: %if sysroot-loongarch64-uefi && uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.la64.efi --until "84" --timeout 60 | %FileCheck %s %}
