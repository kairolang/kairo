// A BIOS program with the prelude, built without --freestanding: a vector
// far larger than the heap's static buffer, an f-string and a static
// string (inputs/bios_program.k). QEMU's Multiboot loader enters the
// --image=multiboot2 kernel in protected mode under SeaBIOS with the memory
// map it collected from the BIOS; the start code gives the heap the map's
// usable memory above the image and runs the static constructors. The text
// goes out through crash!, which the runtime writes to the serial port. The
// same program also links for 64-bit code (prelude16_run.k boots 16-bit
// code).

// CHECK: hello from kairo: 100000 items, last 299997; static data is ready

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.elf %t.x64
// RUN: %kairo %S/inputs/bios_program.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: %kairo %S/inputs/bios_program.k --target=x86_64-unknown-none-elf --image=flat -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.elf --until "data is ready" | %FileCheck %s
