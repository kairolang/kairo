// ExitBootServices with threads running on the cores MP Services lent, on
// x86_64: the scheduler asks every lent core back first (its thread goes
// to the ready queue), and once the firmware is gone starts the cores
// again itself by INIT-SIPI. No thread is lost or run twice: the work is
// all there, and every core runs threads before and after.
// (../legacy/inputs/threads_smp_program.k)

// C2: smp ebs: status 0, work 6400000, cores before 2, after 2
// C4: smp ebs: status 0, work 6400000, cores before 4, after 4

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, uefi-run-x86_64, shell
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_program.k %S/../legacy/inputs/threads_smp.c -DEBS --target=x86_64-unknown-uefi -o %t.efi
// RUN: %uefi_run x86_64 %t.efi '--qemu=-smp 2' --until "smp: done" --timeout 90 | %FileCheck %s --check-prefix=C2
// RUN: %uefi_run x86_64 %t.efi '--qemu=-smp 4' --until "smp: done" --timeout 90 | %FileCheck %s --check-prefix=C4
