// hello_program.k as a aarch64 UEFI application: built and linked wherever the
// target's root can be made, and booted where QEMU and aarch64 UEFI firmware
// are installed. The text is read from the serial console; the run ends when
// the program's ResetSystem powers the machine off.

// CHECK: hello from kairo: 100 items, last 297
// CHECK-NEXT: static data is ready
// CHECK-NEXT: image handle kept

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-aarch64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %S/hello_program.k --target=aarch64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-aarch64 %{ %uefi_run aarch64 %t.efi | %FileCheck %s %}
