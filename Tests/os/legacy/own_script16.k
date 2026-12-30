// A 16-bit program with threads links with a linker script of its own: the
// code that starts the other cores brings its descriptors with it, and takes
// none from the script of --image=flat. (inputs/threads_program.k,
// inputs/elf16_own.ld)

// ELF32: 7f 45 4c 46 01

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.sys %t.elf
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DJOIN --target=i686-unknown-none-code16 -Oz --linker-script=%S/inputs/elf16_own.ld -o %t.elf
// RUN: od -An -tx1 -N5 %t.elf | %FileCheck %s --check-prefix=ELF32
