// Threads in a 16-bit BIOS program on four cores: the start of the other
// cores leaves the CMOS index port alone, so the boot core reads the register
// it selected. (inputs/threads16_cmos_program.k)

// CHECK: cmos: 4 cores, century 32, after the start 32
// CHECK-NEXT: cmos: done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.s1 %t.img %t.disk
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads16_cmos_program.k --target=i686-unknown-none-code16 -Oz --image=flat -o %t.img
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.img@1 --smp 4 --cpu max,+x2apic --until "cmos: done" | %FileCheck %s
