// sys::osthread over the cores UEFI's MP Services lends, x86_64: 32 threads
// spread over eight cores, and over four with QEMU running each core on a
// host thread of its own (multi-threaded TCG), where the cores really run
// at once. A mutex and a condition variable pass every item once under
// the same. (../legacy/inputs/threads_smp_program.k)

// C8: smp spread: cores 8, work 3200000
// C4: smp spread: cores 4, work 3200000
// MUTEX: smp mutex: taken 20000, sum 3049990000, counter 120000

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, uefi-run-x86_64, shell
// RUN: rm -rf %t.sys %t.s.efi %t.m.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_program.k %S/../legacy/inputs/threads_smp.c -DSPREAD --target=x86_64-unknown-uefi -o %t.s.efi
// RUN: %uefi_run x86_64 %t.s.efi '--qemu=-smp 8' --until "smp: done" --timeout 120 | %FileCheck %s --check-prefix=C8
// RUN: %uefi_run x86_64 %t.s.efi '--qemu=-smp 4 -accel tcg,thread=multi' --until "smp: done" --timeout 120 | %FileCheck %s --check-prefix=C4
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_program.k %S/../legacy/inputs/threads_smp.c -DMUTEX --target=x86_64-unknown-uefi -o %t.m.efi
// RUN: %uefi_run x86_64 %t.m.efi '--qemu=-smp 4 -accel tcg,thread=multi' --until "smp: done" --timeout 120 | %FileCheck %s --check-prefix=MUTEX
