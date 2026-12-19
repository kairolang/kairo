// A thread overruns its stack in a program with a @handler(crash), on x86
// with no OS: the handler runs with the overflow's message and the exit
// status 128 + SIGSEGV, as for any crash and a CPU fault. The canary under
// the stack is found damaged at the thread's next switch, where the stack
// is what broke, so the handler runs on the runtime's crash stack
// (i686 and x86_64); on x86_64 the writes reach the guard page under the
// canary instead, and the handler runs on the core's fault stack. One run
// on two cores gives the same single report. (inputs/overflow_handler_program.k)

// CHECK-NOT: overflow: not reached
// CHECK-NOT: overflow: guard missed
// CHECK: overflow handler: kairo: stack overflow on thread 2 code 139

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.canary %t.guard
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/overflow_handler_program.k %S/../uefi/inputs/canary_smp.c --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "code 139" | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/overflow_handler_program.k %S/../uefi/inputs/canary_smp.c --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.canary
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.canary --x86_64 --until "code 139" | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.canary --x86_64 --smp 2 --until "code 139" | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/inputs/overflow_handler_program.k %S/../uefi/inputs/canary_smp.c -DGUARD --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.guard
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.guard --x86_64 --until "code 139" | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.guard --x86_64 --smp 2 --until "code 139" | %FileCheck %s
