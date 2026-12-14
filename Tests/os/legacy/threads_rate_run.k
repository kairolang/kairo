// The counter's rate on x86 with no OS, whatever times it: PIT channel 2,
// then the HPET, then the ACPI PM timer, each wait bounded, so a machine
// without one of them neither hangs nor takes a wrong rate. A thread sleeps
// on it. Without any of them the program stops with the reason. With no
// local APIC and no PIT there is no tick, and the idle thread polls the
// deadlines. (inputs/threads_program.k)

// CHECK: threads rate: plausible true, slept, flag 1
// NONE: sys::time: nothing on this machine times the counter

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DRATE --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "done" | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --machine pit=off --until "done" | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --machine pit=off,hpet=off --until "done" | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --cpu qemu32,-apic --machine pit=off --until "done" | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --machine pit=off,hpet=off,acpi=off --until "set_counter_hz first" | %FileCheck %s --check-prefix=NONE
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DRATE --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --machine pit=off --until "done" | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --machine pit=off,hpet=off --until "done" | %FileCheck %s
