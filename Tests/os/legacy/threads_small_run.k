// The global heap on machines too small for a mimalloc arena: an x86_64
// image told nothing about memory (StaticHeap's 64 KiB buffer alone) and an
// i686 one with 4 MiB. StaticHeap serves what mimalloc cannot, so strings
// still allocate; with 64 KiB a thread's 128 KiB does not fit and create
// raises OutOfMemory, with 4 MiB it runs. (inputs/threads_program.k)

// TINY: threads small: 200 words, 2890 bytes
// TINY-NEXT: threads: create failed: out of memory
// FOUR: threads small: 200 words, 2890 bytes
// FOUR-NEXT: threads small: a thread ran, counter 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DSMALL --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd "%t.x64 nomap" --x86_64 --until "done" | %FileCheck %s --check-prefix=TINY
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DSMALL --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --memory 4 --until "done" | %FileCheck %s --check-prefix=FOUR
