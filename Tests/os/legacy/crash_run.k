// A crash in a BIOS program (an index past the end of a vector) writes its
// message to the serial port, and the machine halts (inputs/bios_program.k,
// OOB).

// CHECK: index 250 is out of bounds for length 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.elf
// RUN: %kairo %S/inputs/bios_program.k -DOOB --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t.elf --until "length 1" | %FileCheck %s
