// A crash on a lent core, on x86_64 UEFI before ExitBootServices. With a
// @handler(crash): it runs once, and the other threads stand still while it
// runs (the lent cores went back to the firmware, the boot core runs only
// the crashing thread). With the default handler: the report comes from
// the boot core and the image exits with EFI_ABORTED; the firmware, its
// cores and interrupt gates back, boots the image again from its next
// boot option, lends it its cores again, and reports the same.
// (../legacy/inputs/threads_smp_crash.k, ../legacy/inputs/threads_smp_program.k)

// CHECK: smp crash: handler entered
// CHECK-NEXT: smp crash: on a secondary core
// CHECK-NEXT: smp crash: others stopped
// CHECK-NEXT: smp crash: one report end
// ABORT: smp abort: crashed on a secondary core
// ABORT-NEXT: BdsDxe: failed to start {{.*}}: Aborted
// ABORT-NEXT: smp abort: crashed on a secondary core
// ABORT: BdsDxe: No bootable option

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, uefi-run-x86_64, shell
// RUN: rm -rf %t.sys %t.efi %t.a.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_crash.k %S/../legacy/inputs/threads_smp.c --target=x86_64-unknown-uefi -o %t.efi
// RUN: %uefi_run x86_64 %t.efi '--qemu=-smp 4' --until "end" --timeout 90 | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_program.k %S/../legacy/inputs/threads_smp.c -DABORT --target=x86_64-unknown-uefi -o %t.a.efi
// RUN: %uefi_run x86_64 %t.a.efi '--qemu=-smp 4' --until "No bootable option" --timeout 90 | %FileCheck %s --check-prefix=ABORT
