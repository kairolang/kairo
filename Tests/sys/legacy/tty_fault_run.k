// A fault inside the console's write (inputs/tty_fault.k), in long mode: the
// signal handler reports through sys::tty although the faulting thread holds
// the console's lock, because the owner of a crash takes no lock.

// CHECK:      fault test:
// CHECK:      fault via sys: reported

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/../../os/legacy/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/tty_fault.k --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --until "reported" --timeout 30 | FileCheck %s
