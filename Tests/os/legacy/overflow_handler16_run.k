// A thread overruns its stack in a 16-bit BIOS program with a
// @handler(crash): the handler runs with the overflow's message and the exit
// status 128 + SIGSEGV. The stack, 1 KiB, is what broke, so the handler runs
// on the runtime's crash stack, which lies under 64 KiB like the threads'.
// (inputs/overflow_handler_program.k)

// CHECK-NOT: overflow: not reached
// CHECK: overflow handler: kairo: stack overflow on thread 2 code 139

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.s1 %t.over
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %S/inputs/overflow_handler_program.k %S/../uefi/inputs/canary_smp.c -DSMALL --target=i686-unknown-none-code16 -Oz --image=flat -o %t.over
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.over@1 --until "code 139" | %FileCheck %s
