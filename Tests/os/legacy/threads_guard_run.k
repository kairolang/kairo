// sys::osthread on x86_64 with no firmware (a flat image started by
// inputs/long_stage.c), where the os layer takes the page tables for its
// own: a thread that runs past its 64 KiB stack faults on the guard page
// under it at the first write, and the program stops with one report
// before the thread's next line, on the boot core and on a second core.
// i686 runs with paging off and keeps the canary alone
// (threads_canary_run.k). (inputs/guard_program.k)

// CHECK-NOT: guard: missed
// CHECK: kairo: stack overflow on thread 2

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.stage %t.one %t.ap
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/guard_program.k %S/inputs/threads_smp.c %S/../uefi/inputs/canary_smp.c --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.one
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.one --x86_64 --until "thread 2" | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/inputs/guard_program.k %S/inputs/threads_smp.c %S/../uefi/inputs/canary_smp.c -DAP --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.ap
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.ap --x86_64 --smp 2 --until "thread 2" | %FileCheck %s
