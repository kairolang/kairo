// sys::osthread on an x86_64 UEFI image whose first thread is created
// after ExitBootServices, on one core and on four: the scheduler takes its
// own interrupt table and timer at once and starts the cores MP Services
// listed before the exit by INIT-SIPI. Every core runs threads, a thread
// that never yields is preempted on the boot core, and a crash runs the
// @handler(crash) once while the other threads stand still.
// (inputs/late_ebs_program.k, ../legacy/inputs/threads_smp.c)

// C1: late: exit_boot_services 0
// C1-NEXT: late: cores 1, work 16000000
// C1-NEXT: late: spinner preempted and stopped
// C1-NEXT: late: done
// C4: late: exit_boot_services 0
// C4-NEXT: late: cores 4, work 16000000
// C4-NEXT: late: spinner preempted and stopped
// C4-NEXT: late: done
// CRASH: late: exit_boot_services 0
// CRASH-NEXT: late crash: handler entered
// CRASH-NEXT: late crash: others stopped
// CRASH-NEXT: late crash: one report end

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, uefi-run-x86_64, shell
// RUN: rm -rf %t.sys %t.efi %t.c.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/late_ebs_program.k %S/../legacy/inputs/threads_smp.c --target=x86_64-unknown-uefi -o %t.efi
// RUN: %uefi_run x86_64 %t.efi '--qemu=-smp 1' --until "late: done" --timeout 90 | %FileCheck %s --check-prefix=C1
// RUN: %uefi_run x86_64 %t.efi '--qemu=-smp 4' --until "late: done" --timeout 90 | %FileCheck %s --check-prefix=C4
// RUN: %kairo --sys-dir %t.sys %S/inputs/late_ebs_program.k %S/../legacy/inputs/threads_smp.c -DCRASH --target=x86_64-unknown-uefi -o %t.c.efi
// RUN: %uefi_run x86_64 %t.c.efi '--qemu=-smp 4' --until "end" --timeout 90 | %FileCheck %s --check-prefix=CRASH
// RUN: %uefi_run x86_64 %t.c.efi '--qemu=-smp 1' --until "end" --timeout 90 | %FileCheck %s --check-prefix=CRASH
