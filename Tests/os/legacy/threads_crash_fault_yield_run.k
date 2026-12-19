// Two threads divide by zero on one core in a program whose @handler(crash)
// yields while it writes its report from the core's fault stack. The crash
// stops every thread but its owner, those on the owner's core included, so
// the handler's yields come back to it: no second fault takes the fault
// stack from its top over the handler's frames, and the handler finishes,
// called once.
// (inputs/crash_handler_threads.k)

// CHECK: crash handler entered
// CHECK-NOT: crash handler entered
// CHECK: crash handler calls 1 end

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/crash_handler_threads.k %S/inputs/fault.c -DYIELD -DFAULT --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "end" --timeout 30 | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/crash_handler_threads.k %S/inputs/fault.c -DYIELD -DFAULT --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --until "end" --timeout 30 | %FileCheck %s
