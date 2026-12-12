// sys::osthread on an x86_64 UEFI image with four cores lent by MP
// Services. A thread overruns its 64 KiB stack on a lent core: the canary
// under it is found damaged at its next switch, a yield or a sleep, and
// the report comes from the boot core, which gets the crash from the lent
// core, its other cores back and its interrupt gates as they were; the
// image then exits with EFI_ABORTED. Two threads that overrun at once on
// two lent cores give one report. On one core the same thread reports
// from the boot core directly. (inputs/canary_smp_program.k, inputs/canary_smp.c)

// CHECK: kairo: stack overflow on thread 2
// CHECK-NEXT: BdsDxe: failed to start {{.*}}: Aborted
// TWO: kairo: stack overflow on thread {{[23]}}
// TWO-NEXT: BdsDxe: failed to start {{.*}}: Aborted

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, uefi-run-x86_64, shell
// RUN: rm -rf %t.sys %t.y.efi %t.w.efi %t.t.efi %t.one.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/canary_smp_program.k %S/../legacy/inputs/threads_smp.c %S/inputs/canary_smp.c -DAP -DYIELD --target=x86_64-unknown-uefi -o %t.y.efi
// RUN: %uefi_run x86_64 %t.y.efi '--qemu=-smp 4' --until "Aborted" --timeout 90 | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/inputs/canary_smp_program.k %S/../legacy/inputs/threads_smp.c %S/inputs/canary_smp.c -DAP -DWAIT --target=x86_64-unknown-uefi -o %t.w.efi
// RUN: %uefi_run x86_64 %t.w.efi '--qemu=-smp 4' --until "Aborted" --timeout 90 | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/inputs/canary_smp_program.k %S/../legacy/inputs/threads_smp.c %S/inputs/canary_smp.c -DAP -DTWO --target=x86_64-unknown-uefi -o %t.t.efi
// RUN: %uefi_run x86_64 %t.t.efi '--qemu=-smp 4' --until "Aborted" --timeout 90 | %FileCheck %s --check-prefix=TWO
// RUN: %kairo --sys-dir %t.sys %S/inputs/canary_smp_program.k %S/../legacy/inputs/threads_smp.c %S/inputs/canary_smp.c -DYIELD --target=x86_64-unknown-uefi -o %t.one.efi
// RUN: %uefi_run x86_64 %t.one.efi '--qemu=-smp 1' --until "Aborted" --timeout 90 | %FileCheck %s
