// hello_program.k as a loongarch64 UEFI application. The image is built for
// la64v1.0, whose vector instructions the firmware leaves disabled
// (EUEN.SXE clear); the start code turns the unit on before any of the
// image's code runs, so the program reaches its output.

// CHECK: hello from kairo: 100 items, last 297
// CHECK-NEXT: static data is ready
// CHECK-NEXT: image handle kept

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-loongarch64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %S/hello_program.k --target=loongarch64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.efi | %FileCheck %s %}
