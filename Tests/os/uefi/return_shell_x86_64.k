// An image that returns from efi_main gives the firmware back its fault
// vectors (0, 6, 13, 14), its IDT and GDT: the shell runs it twice and keeps
// working. A --freestanding probe (inputs/gates_probe.k, no start code)
// prints the firmware's IDT and GDT registers and those four handlers
// before and after each run; they never change.
// (inputs/return_program.k)

// CHECK: FS0:\> probe.efi
// CHECK-NEXT: gates: [[GATES:[0-9a-f ]+]]
// CHECK: FS0:\> ret.efi
// CHECK-NEXT: FS0:\> probe.efi
// CHECK-NEXT: gates: [[GATES]]
// CHECK: FS0:\> ret.efi
// CHECK-NEXT: FS0:\> probe.efi
// CHECK-NEXT: gates: [[GATES]]
// CHECK: shell still here

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -rf %t.esp && mkdir -p %t.esp
// RUN: %kairo %S/inputs/return_program.k --target=x86_64-unknown-uefi -o %t.esp/ret.efi
// RUN: %kairo %S/inputs/gates_probe.k %S/inputs/gates_probe.c --target=x86_64-unknown-uefi --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.esp/probe.efi
// RUN: printf 'fs0:\r\nprobe.efi\r\nret.efi\r\nprobe.efi\r\nret.efi\r\nprobe.efi\r\necho shell still here\r\nreset -s\r\n' > %t.esp/startup.nsh
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.esp/probe.efi --files %t.esp --until "shell still here" --send "ESC to exit" '\x1b[B\x1b[B\r' | %FileCheck %s %}
