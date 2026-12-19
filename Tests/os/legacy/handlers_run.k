// A BIOS program's own @handler(crash) and @handler(signal) replace the
// runtime's: a crash! reaches the first with exit code 134, and the CPU's
// faults reach the second with the fault's message and signal
// (inputs/handlers_program.k).

// CRASH: crash handler: {{.*}}boom{{.*}} code 134
// DE: signal handler: kairo: divide error (#DE) signal 8
// UD: signal handler: kairo: invalid opcode (#UD) signal 4

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.c %t.de %t.ud
// RUN: %kairo %S/inputs/handlers_program.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.c
// RUN: %kairo %S/inputs/handlers_program.k %S/inputs/fault.c -DDE --target=i686-unknown-none-elf --image=multiboot2 -o %t.de
// RUN: %kairo %S/inputs/handlers_program.k -DUD --target=i686-unknown-none-elf --image=multiboot2 -o %t.ud
// RUN: python3 %S/inputs/qemu_kernel.py %t.c --until "code 134" | %FileCheck %s --check-prefix=CRASH
// RUN: python3 %S/inputs/qemu_kernel.py %t.de --until "signal 8" | %FileCheck %s --check-prefix=DE
// RUN: python3 %S/inputs/qemu_kernel.py %t.ud --until "signal 4" | %FileCheck %s --check-prefix=UD
