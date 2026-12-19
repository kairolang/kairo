// A UEFI image's own @handler(crash) and @handler(signal) replace the
// runtime's: a crash! reaches the first with exit code 134, and the CPU's
// faults reach the second with the fault's message and signal, on the
// stack the IST gives the vector (../legacy/inputs/handlers_program.k).

// CRASH: crash handler: {{.*}}boom{{.*}} code 134
// DE: signal handler: kairo: divide error (#DE) signal 8
// UD: signal handler: kairo: invalid opcode (#UD) signal 4

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -f %t.c.efi %t.de.efi %t.ud.efi
// RUN: %kairo %S/../legacy/inputs/handlers_program.k --target=x86_64-unknown-uefi -o %t.c.efi
// RUN: %kairo %S/../legacy/inputs/handlers_program.k %S/../legacy/inputs/fault.c -DDE --target=x86_64-unknown-uefi -o %t.de.efi
// RUN: %kairo %S/../legacy/inputs/handlers_program.k -DUD --target=x86_64-unknown-uefi -o %t.ud.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.c.efi --until "code 134" | %FileCheck %s --check-prefix=CRASH %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.de.efi --until "signal 8" | %FileCheck %s --check-prefix=DE %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.ud.efi --until "signal 4" | %FileCheck %s --check-prefix=UD %}
