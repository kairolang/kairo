// sys::osthread on x86 with no OS, i686 (Multiboot) and x86_64 (a flat image
// started by inputs/long_stage.c), on the os layer's scheduler. Two threads
// alternate 1000 times through one word with sys::sync's wait and wake; a timed
// wait and a sleep return no earlier than asked. (inputs/threads_program.k)

// CHECK: threads wake: 2000 turns, timed wait false after 5 ms true, sleep 10 ms true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DWAKE --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "done" | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DWAKE --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --until "done" | %FileCheck %s
