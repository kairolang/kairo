// The os layer's C library on a BIOS program: strtol, getenv and the
// memory functions, whose copies run as string instructions
// (inputs/libc_checks.c, run by inputs/libc_program.k).

// CHECK: libc checks: 0 failed, done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.elf
// RUN: %kairo %S/inputs/libc_program.k %S/inputs/libc_checks.c --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t.elf --until "done" | %FileCheck %s
