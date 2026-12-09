// --kernel-mode takes SSE away, not x87: on i686 float and double are x87
// there, so a thread switch keeps the x87 state. Two threads count on the
// x87 register stack across preemption and each gets its own count.
// (inputs/threads_program.k, inputs/threads_more.c)

// XFAIL: *
// Waits on the builtin library compiling under --kernel-mode on i686: the
// backend has no __bf16 there without SSE.

// CHECK: threads x87: 30000000 30000000

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k %S/inputs/threads_more.c -DX87 --kernel-mode --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "done" | %FileCheck %s
