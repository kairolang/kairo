// The first call of a function-local static from several threads at once, on
// one core and on four, with no OS: the initialiser runs once and every
// thread sees what it built. An initialiser that reaches its own static
// crashes, as it does on a hosted target (inputs/static_first_call_program.k).

// CHECK: first call: ran 1, wrong 0
// CHECK-NEXT: first call: done

// RECURSE: first call: recursing
// RECURSE: kairo: recursive initialization of a static
// RECURSE-NOT: first call: returned

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.elf %t.rec %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/static_first_call_program.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t.elf --smp 1 --until "first call: done" | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.elf --smp 4 --until "first call: done" | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/static_first_call_program.k --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --smp 4 --until "first call: done" | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/inputs/static_first_call_program.k -DRECURSE --target=i686-unknown-none-elf --image=multiboot2 -o %t.rec
// RUN: python3 %S/inputs/qemu_kernel.py %t.rec --until "recursive initialization of a static" | %FileCheck %s --check-prefix=RECURSE
