// Blocks of C's malloc freed through Kairo's global heap and the other way
// round, where StaticHeap serves the heap (a machine too small for a
// mimalloc arena: i686 with 4 MiB, x86_64 with only StaticHeap's buffer)
// and where mimalloc does: every StaticHeap block carries one header,
// whichever side took it, so either side frees it right.
// (inputs/cross_free.k)

// CHECK: cross free: 0 bytes overwritten

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.i686 %t.stage %t.x64
// RUN: %kairo %S/inputs/cross_free.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --memory 4 --until "overwritten" --timeout 20 | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "overwritten" --timeout 20 | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo %S/inputs/cross_free.k --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd "%t.x64 nomap" --x86_64 --until "overwritten" --timeout 20 | %FileCheck %s
