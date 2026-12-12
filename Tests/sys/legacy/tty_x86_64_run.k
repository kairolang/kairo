// sys::tty in 64-bit code on a legacy BIOS: the program of tty_run.k built
// as an x86_64 Multiboot kernel, which QEMU's loader starts through its
// 32-bit entry that enters long mode; the checks are tty_run.k's.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.elf
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/tty_run.k --target=x86_64-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --x86_64 --until "legacy done" | %FileCheck %S/tty_run.k
