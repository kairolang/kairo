// The CPU's faults in a BIOS program with no @handler(signal): the start
// code points vectors 0 (#DE) and 6 (#UD) at the runtime, which writes the
// fault's message to the serial port and halts (inputs/bios_program.k, DE
// and UD).

// DE: kairo: divide error (#DE)
// UD: kairo: invalid opcode (#UD)

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.de %t.ud
// RUN: %kairo %S/inputs/bios_program.k %S/inputs/fault.c -DDE --target=i686-unknown-none-elf --image=multiboot2 -o %t.de
// RUN: %kairo %S/inputs/bios_program.k -DUD --target=i686-unknown-none-elf --image=multiboot2 -o %t.ud
// RUN: python3 %S/inputs/qemu_kernel.py %t.de --until "(#DE)" | %FileCheck %s --check-prefix=DE
// RUN: python3 %S/inputs/qemu_kernel.py %t.ud --until "(#UD)" | %FileCheck %s --check-prefix=UD
