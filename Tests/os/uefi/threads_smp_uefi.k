// sys::osthread over the cores UEFI's MP Services lends, on x86_64 before
// ExitBootServices: 32 threads run on all four cores; a mutex and a
// condition variable on sys::sync pass every item once across them; and
// threads on every core print through the console, a firmware call the
// firmware gate makes on the boot core.
// (../legacy/inputs/threads_smp_program.k)

// SPREAD: smp spread: cores 4, work 3200000
// MUTEX: smp mutex: taken 20000, sum 3049990000, counter 120000
// FWCALL-DAG: smp fwcall: thread 0 line 3
// FWCALL-DAG: smp fwcall: thread 7 line 3
// FWCALL: smp fwcall: cores {{[234]}}, work 640000

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, uefi-run-x86_64, shell
// RUN: rm -rf %t.sys %t.s.efi %t.m.efi %t.f.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_program.k %S/../legacy/inputs/threads_smp.c -DSPREAD --target=x86_64-unknown-uefi -o %t.s.efi
// RUN: %uefi_run x86_64 %t.s.efi '--qemu=-smp 4' --until "smp: done" --timeout 90 | %FileCheck %s --check-prefix=SPREAD
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_program.k %S/../legacy/inputs/threads_smp.c -DMUTEX --target=x86_64-unknown-uefi -o %t.m.efi
// RUN: %uefi_run x86_64 %t.m.efi '--qemu=-smp 4' --until "smp: done" --timeout 90 | %FileCheck %s --check-prefix=MUTEX
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_program.k %S/../legacy/inputs/threads_smp.c -DFWCALL --target=x86_64-unknown-uefi -o %t.f.efi
// RUN: %uefi_run x86_64 %t.f.efi '--qemu=-smp 4' --until "smp: done" --timeout 90 | %FileCheck %s --check-prefix=FWCALL
