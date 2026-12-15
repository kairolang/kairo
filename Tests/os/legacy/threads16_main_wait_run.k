// A 16-bit BIOS program whose main thread lets a timed wait run out, then
// creates and joins a thread, 8 times, on one core and on 4 (x2APIC): every
// create finds a stack under 64 KiB, so main's static record is never
// reaped. (inputs/threads_main_wait.k)

// CHECK: main wait: 8 threads ran, 8 waits timed out
// CHECK-NEXT: main wait: done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.s1 %t.prog
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_main_wait.k --target=i686-unknown-none-code16 -Oz --image=flat -o %t.prog
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.prog@1 --until "main wait: done" | %FileCheck %s
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.prog@1 --smp 4 --cpu max,+x2apic --until "main wait: done" | %FileCheck %s
