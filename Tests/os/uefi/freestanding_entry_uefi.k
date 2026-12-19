// A --freestanding UEFI image on aarch64, riscv64 and loongarch64 still
// enters through the os layer's start code, which keeps the image handle
// and the system table, turns the vector units on and installs the fault
// vectors, then calls efi_main. Its runtime is built against the firmware's
// headers as a hosted UEFI image's is: the default crash handler writes to
// the firmware's console (ConOut) and the image returns EFI_ABORTED to the
// firmware, and a CPU fault reaches the program's @handler(signal).
// (inputs/freestanding_program.k)

// CRASH: index 5 is out of bounds for length 2
// CRASH: {{failed to start .*: Aborted}}
// FAULT: mine: kairo: segmentation fault (SIGSEGV)

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-aarch64-uefi || sysroot-riscv64-uefi || sysroot-loongarch64-uefi
// RUN: rm -f %t.*.efi
// RUN: %if sysroot-aarch64-uefi %{ %kairo %S/inputs/freestanding_program.k --freestanding --target=aarch64-unknown-uefi -o %t.aa64c.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64c.efi --until "Aborted" --timeout 60 | %FileCheck %s --check-prefix=CRASH %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo %S/inputs/freestanding_program.k -DFAULT --freestanding --target=aarch64-unknown-uefi -o %t.aa64f.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64f.efi --until "SIGSEGV" --timeout 60 | %FileCheck %s --check-prefix=FAULT %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo %S/inputs/freestanding_program.k -DFAULT --freestanding --target=riscv64-unknown-uefi -o %t.rv64f.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64f.efi --until "SIGSEGV" --timeout 60 | %FileCheck %s --check-prefix=FAULT %}
// RUN: %if sysroot-loongarch64-uefi %{ %kairo %S/inputs/freestanding_program.k --freestanding --target=loongarch64-unknown-uefi -o %t.la64c.efi %}
// RUN: %if sysroot-loongarch64-uefi && uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.la64c.efi --until "Aborted" --timeout 60 | %FileCheck %s --check-prefix=CRASH %}
