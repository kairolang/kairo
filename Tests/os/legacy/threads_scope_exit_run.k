// sys::osthread on x86 with no OS: a thread's exit frees the storage its
// allocator scopes made the scope stack allocate, after the destructors of
// its thread_local variables, so what is held does not grow with the thread
// count. i686 (Multiboot), x86_64 (a flat image started by
// inputs/long_stage.c) and 16-bit BIOS code. (inputs/scope_threads_program.k)

// CHECK: scope threads: 510 ran, 1020 blocks made, bounded true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.x64 %t.s1 %t.s2
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -I %S/../../alloc/inputs %S/inputs/scope_threads_program.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "done" | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys -I %S/../../alloc/inputs %S/inputs/scope_threads_program.k --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --until "done" | %FileCheck %s
// RUN: %kairo %S/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %S/inputs/scope_threads_program.k --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.s2@1 --until "threads: done" | %FileCheck %s
