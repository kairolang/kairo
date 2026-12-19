// std::io works on UEFI: the print family writes to the firmware console through sys, the
// std root's println does too, and a program that names only the root's c_char builds. The
// program is booted where QEMU and x86_64 UEFI firmware are installed; stdout and stderr are
// the one console, so the lines come out in call order, and flush has no C stdio to drain.
// (inputs/std_io_program.k, inputs/std_println_program.k)

// CHECK: abc
// CHECK-NEXT: e1 e2
// CHECK-EMPTY:
// CHECK-NEXT: n=3
// CHECK-NEXT: err n=3
// CHECK-NEXT: xxxxxxxxxxxxxxxx
// CHECK-NEXT: end

// ROOT: hello from std
// ROOT-NEXT: done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -f %t.efi %t.root.efi
// RUN: %kairo %S/inputs/std_io_program.k --target=x86_64-unknown-uefi -A SC392 -o %t.efi 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty
// RUN: %kairo %S/inputs/std_println_program.k --target=x86_64-unknown-uefi -A SC392 -o %t.root.efi 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty
// BUILD-NOT: {{error|warning}}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "end" | %FileCheck %s %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.root.efi --until "done" | %FileCheck %s --check-prefix=ROOT %}
