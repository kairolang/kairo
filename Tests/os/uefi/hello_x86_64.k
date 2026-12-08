// hello_program.k as a x86_64 UEFI application: built and linked wherever the
// target's root can be made, and booted where QEMU and x86_64 UEFI firmware
// are installed. The text is read from the serial console; the run ends when
// the program's ResetSystem powers the machine off.

// CHECK: hello from kairo: 100 items, last 297
// CHECK-NEXT: static data is ready
// CHECK-NEXT: image handle kept

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %S/hello_program.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi | %FileCheck %s %}
