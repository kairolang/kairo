// sys::osthread on x86 with no OS, i686 (Multiboot) and x86_64 (a flat image
// started by inputs/long_stage.c), on one core and on 4: the main thread
// lets a timed wait run out, then creates and joins a thread, 8 times;
// every create succeeds, so main's static record is never reaped.
// (inputs/threads_main_wait.k)

// CHECK: main wait: 8 threads ran, 8 waits timed out
// CHECK-NEXT: main wait: done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_main_wait.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "main wait: done" | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --smp 4 --until "main wait: done" | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_main_wait.k --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --until "main wait: done" | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --smp 4 --until "main wait: done" | %FileCheck %s