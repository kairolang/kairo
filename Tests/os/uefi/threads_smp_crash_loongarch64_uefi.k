// A crash on a core other than the boot core of a loongarch64 UEFI image
// before ExitBootServices. With a @handler(crash): it runs once, and the
// other threads stand still while it runs (the other cores went back to
// the firmware's wait, the boot core runs only the crashing thread). With
// the default handler: the report comes from the boot core and the image
// exits with EFI_ABORTED; the firmware boots the image again from its next
// boot option, the scheduler starts the cores again, and the same happens.
// No NMI stops a core: the stop is an IPI, taken with interrupts on, so a
// core inside a scheduler spinlock takes it once it has released the lock.
// (../legacy/inputs/threads_smp_crash.k, ../legacy/inputs/threads_smp_program.k,
// inputs/threads_la_core.c)

// CHECK: smp crash: handler entered
// CHECK-NEXT: smp crash: on a secondary core
// CHECK-NEXT: smp crash: others stopped
// CHECK-NEXT: smp crash: one report end
// ABORT: smp abort: crashed on a secondary core
// ABORT: Aborted
// ABORT: smp abort: crashed on a secondary core
// ABORT: No bootable option

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-loongarch64-uefi
// RUN: rm -rf %t.sys %t.efi %t.a.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_crash.k %S/inputs/threads_la_core.c --target=loongarch64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.efi '--qemu=-smp 4' --until "end" --timeout 90 | %FileCheck %s %}
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_program.k %S/inputs/threads_la_core.c -DABORT --target=loongarch64-unknown-uefi -o %t.a.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.a.efi '--qemu=-smp 4' --until "No bootable option" --timeout 150 | %FileCheck %s --check-prefix=ABORT %}
