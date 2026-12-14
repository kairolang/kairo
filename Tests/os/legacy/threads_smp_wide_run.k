// sys::osthread on x86 with no OS over eight cores: 32 threads spread over
// every core the MADT lists, i686 and x86_64 (the flat image behind the
// long-mode stage). (inputs/threads_smp_program.k)

// C8: smp spread: cores 8, work 3200000

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_smp_program.k %S/inputs/threads_smp.c -DSPREAD --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --smp 8 --until "smp: done" | %FileCheck %s --check-prefix=C8
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_smp_program.k %S/inputs/threads_smp.c -DSPREAD --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --smp 8 --until "smp: done" | %FileCheck %s --check-prefix=C8
