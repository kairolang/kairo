// A 16-bit BIOS program whose heap reaches past 64 KiB: inputs/bios_program.k
// pushes 100000 items, 400 KB, where the first 64 KiB hold the image and
// its stack. The image's code segment enters unreal mode before the start
// code runs, and the start code turns A20 on and gives the heap the BIOS's
// memory map above the image. QEMU runs on KVM where the host has it: only
// KVM enforces real mode's 64 KiB segment limits, which unreal mode lifts.

// CHECK: hello from kairo: 100000 items, last 299997; static data is ready

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.s1 %t.s2
// RUN: %kairo %S/inputs/stage1_long.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo %S/inputs/bios_program.k --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.s2@1 --until "data is ready" | %FileCheck %s
