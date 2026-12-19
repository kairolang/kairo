// A crash on a core other than the boot core, on x86 with no OS: the
// program's @handler(crash) runs once, and the threads spinning on the other
// cores stand still while it runs, since the crash stopped those cores.
// (inputs/threads_smp_crash.k)

// CHECK: smp crash: handler entered
// CHECK-NEXT: smp crash: on a secondary core
// CHECK-NEXT: smp crash: others stopped
// CHECK-NEXT: smp crash: one report end

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_smp_crash.k %S/inputs/threads_smp.c --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --smp 4 --until "end" | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_smp_crash.k %S/inputs/threads_smp.c --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --smp 2 --until "end" | %FileCheck %s
