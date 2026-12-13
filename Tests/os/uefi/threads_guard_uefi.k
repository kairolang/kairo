// sys::osthread on an x86_64 UEFI image after ExitBootServices, when the
// page tables are the program's: a thread that runs past its 64 KiB stack
// faults on the guard page under it at the first write, and the program
// stops with one report before the thread's next line, on the boot core
// and on a core started after the exit, and for a thread created before
// the exit, whose guard page is unmapped when sys takes the tables. Before
// the exit the tables are the firmware's and the canary alone catches it
// (threads_canary_smp_uefi.k).
// (../legacy/inputs/guard_program.k)

// CHECK: guard: ebs 0
// CHECK-NOT: guard: missed
// CHECK: kairo: stack overflow on thread 3

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, uefi-run-x86_64, shell
// RUN: rm -rf %t.sys %t.one.efi %t.ap.efi %t.pre.efi %t.preap.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/guard_program.k %S/../legacy/inputs/threads_smp.c %S/inputs/canary_smp.c -DEBS --target=x86_64-unknown-uefi -o %t.one.efi
// RUN: %uefi_run x86_64 %t.one.efi '--qemu=-smp 1' --until "thread 3" --timeout 90 | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/guard_program.k %S/../legacy/inputs/threads_smp.c %S/inputs/canary_smp.c -DEBS -DAP --target=x86_64-unknown-uefi -o %t.ap.efi
// RUN: %uefi_run x86_64 %t.ap.efi '--qemu=-smp 4' --until "thread 3" --timeout 90 | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/guard_program.k %S/../legacy/inputs/threads_smp.c %S/inputs/canary_smp.c -DEBS -DPRE --target=x86_64-unknown-uefi -o %t.pre.efi
// RUN: %uefi_run x86_64 %t.pre.efi '--qemu=-smp 1' --until "thread 3" --timeout 90 | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/guard_program.k %S/../legacy/inputs/threads_smp.c %S/inputs/canary_smp.c -DEBS -DPRE -DAP --target=x86_64-unknown-uefi -o %t.preap.efi
// RUN: %uefi_run x86_64 %t.preap.efi '--qemu=-smp 4' --until "thread 3" --timeout 90 | %FileCheck %s
