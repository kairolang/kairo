// sys::osthread on x86 with no OS, i686 (Multiboot) and x86_64 (a flat image
// started by inputs/long_stage.c), on the os layer's scheduler. A `thread`
// global per thread: three threads start from its initial value and add to it,
// the main thread's stays its own. (inputs/threads_program.k)

// CHECK: threads tls: 1701 1702 1703, main 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DTLS --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "done" | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DTLS --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --until "done" | %FileCheck %s
