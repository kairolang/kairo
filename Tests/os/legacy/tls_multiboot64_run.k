// The main thread's thread-local block on the 64-bit Multiboot2 image with the
// os layer's start code holds the .tdata template, then zeros
// (inputs/tls_program.k). The image's script names a PT_TLS segment, and an
// output section it does not name takes the program header of the one before
// it: .fini_array, and the GOT an object brings (inputs/got_entry.c), must not
// be laid out beside the thread-local sections.

// CHECK: tls main: counter 42, zeroed 84, label per-thread ok

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.elf %t.got.elf
// RUN: %kairo %S/inputs/tls_program.k --target=x86_64-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t.elf --x86_64 --until "thread ok" | %FileCheck %s
// RUN: %kairo %S/inputs/tls_program.k %S/inputs/got_entry.c --target=x86_64-unknown-none-elf --image=multiboot2 -o %t.got.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t.got.elf --x86_64 --until "thread ok" | %FileCheck %s
