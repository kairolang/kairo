// Thread globals in a --freestanding program with no OS on x86: the entry,
// os_free_start (free_start.c), gives the main thread its block where the
// driver reserved it and points the thread register at it before the
// static constructors run: a GDT descriptor GS selects on i686, the FS base
// on x86_64, a 16-byte stub GS names in 16-bit code. (inputs/tls_free_program.k)

// CHECK: tls free: 42 84

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.i686 %t.stage %t.x64 %t.s1 %t.c16
// RUN: %kairo %S/inputs/tls_free_program.k --target=i686-unknown-none-elf --freestanding --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "84" | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --freestanding --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo %S/inputs/tls_free_program.k --target=x86_64-unknown-none-elf --freestanding --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --until "84" | %FileCheck %s
// RUN: %kairo %S/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo %S/inputs/tls_free_program.k --target=i686-unknown-none-code16 --freestanding -Oz --image=flat -o %t.c16
// RUN: %qemu_boot %t.disk %t.s1 %t.c16@1 --until "84" | %FileCheck %s
