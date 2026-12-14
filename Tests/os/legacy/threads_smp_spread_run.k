// sys::osthread on every core of an x86 machine with no OS: the scheduler
// finds the cores in the ACPI MADT (or the MP table) and starts them by
// INIT-SIPI. 32 threads note the core of each round of their work; the
// machine's every core runs some. One core (-smp 1, and with ACPI off,
// where SeaBIOS's MP table lists the boot core alone), two, four; MADT
// entries that are not enabled are not started (-smp 2,maxcpus=4); x86_64
// through a flat image started by inputs/long_stage.c.
// (inputs/threads_smp_program.k)

// C1: smp spread: cores 1, work 3200000
// C2: smp spread: cores 2, work 3200000
// C4: smp spread: cores 4, work 3200000

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_smp_program.k %S/inputs/threads_smp.c -DSPREAD --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --smp 1 --until "smp: done" | %FileCheck %s --check-prefix=C1
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --smp 2 --until "smp: done" | %FileCheck %s --check-prefix=C2
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --smp 4 --until "smp: done" | %FileCheck %s --check-prefix=C4
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --smp 4 --machine acpi=off --until "smp: done" | %FileCheck %s --check-prefix=C1
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --smp 2,maxcpus=4 --until "smp: done" | %FileCheck %s --check-prefix=C2
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --smp 4 --cpu max --until "smp: done" | %FileCheck %s --check-prefix=C4
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_smp_program.k %S/inputs/threads_smp.c -DSPREAD --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --smp 4 --until "smp: done" | %FileCheck %s --check-prefix=C4
