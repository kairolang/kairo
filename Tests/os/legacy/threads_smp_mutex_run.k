// sys::sync's wait and wake across cores, on x86 with no OS: a mutex and a
// condition variable built on them, under 4 producers, 4 consumers and 4
// adders on four cores. Every item passes once and every add counts.
// (inputs/threads_smp_program.k)

// CHECK: smp mutex: taken 20000, sum 3049990000, counter 120000

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_smp_program.k %S/inputs/threads_smp.c -DMUTEX --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --smp 4 --until "smp: done" | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --smp 2 --until "smp: done" | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_smp_program.k %S/inputs/threads_smp.c -DMUTEX --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --smp 4 --until "smp: done" | %FileCheck %s
