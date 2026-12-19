// The CPU's faults in a UEFI image with no @handler(signal): the start code
// points vectors 0 (#DE) and 6 (#UD) at the runtime, which writes the
// fault's message to the console and exits the image
// (inputs/heap_program.k, DE and UD).

// DE: kairo: divide error (#DE)
// DE-NOT: not reached
// UD: kairo: invalid opcode (#UD)

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -f %t.de.efi %t.ud.efi
// RUN: %kairo %S/inputs/heap_program.k %S/../legacy/inputs/fault.c -DDE --target=x86_64-unknown-uefi -o %t.de.efi
// RUN: %kairo %S/inputs/heap_program.k -DUD --target=x86_64-unknown-uefi -o %t.ud.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.de.efi --until "(#DE)" | %FileCheck %s --check-prefix=DE %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.ud.efi --until "(#UD)" | %FileCheck %s --check-prefix=UD %}
