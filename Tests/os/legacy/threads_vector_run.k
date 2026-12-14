// Vector state across preemption on x86 with no OS: two threads run long
// f64 loops while the timer switches between them, and get the results the
// main thread got alone. Run with FXSAVE (the start code's state) and with
// XSAVE turned on first on a processor that has it (inputs/threads_xsave.c):
// the interrupt stub saves on the interrupted stack, whose XSAVE header it
// must zero before XRSTOR reads it. (inputs/threads_program.k)

// FX: threads vector: xsave 0, same results true
// XS: threads vector: xsave 1, same results true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.fx %t.xs %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DVECTOR --target=i686-unknown-none-elf --image=multiboot2 -o %t.fx
// RUN: python3 %S/inputs/qemu_kernel.py %t.fx --until "done" | %FileCheck %s --check-prefix=FX
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k %S/inputs/threads_xsave.c -DVECTOR -DXSAVE --target=i686-unknown-none-elf --image=multiboot2 -o %t.xs
// RUN: python3 %S/inputs/qemu_kernel.py %t.xs --cpu max --until "done" | %FileCheck %s --check-prefix=XS
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k %S/inputs/threads_xsave.c -DVECTOR -DXSAVE --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --cpu max --until "done" | %FileCheck %s --check-prefix=XS
