// sys::osthread on loongarch64 UEFI after ExitBootServices (mailbox and IPI).
// A core that arrives after the scheduler's start stopped waiting for it
// joins, and a program that waits for it goes on. The library is built with
// OS_LATE_CORES_MS, which holds every started core back 5 seconds where the
// start waits 100 ms: the first thread is created with the boot core alone
// online, then threads run on all four. A crash while the cores are on their
// way reports once.
// (inputs/threads_late_program.k, inputs/threads_cores.c)

// JOIN: late: boot services gone, status 0
// JOIN-NEXT: late: 1 online after the start
// JOIN-NEXT: late: threads ran on 4 cores, 4 online
// JOIN-NEXT: late: done
// CRASH: late: 1 online after the start
// CRASH-NEXT: late: crashed with cores on their way
// CRASH-NOT: late:

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-loongarch64-uefi, uefi-run-loongarch64, shell
// RUN: rm -rf %t.sys %t.os %t.*.efi && cp -r %S/../../../Lib/os %t.os
// RUN: { echo "#define OS_LATE_CORES_MS 5000"; cat %S/../../../Lib/os/include/thread_rt.c; } > %t.os/include/thread_rt.c
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --os-dir %t.os --sys-dir %t.sys %S/inputs/threads_late_program.k %S/inputs/threads_cores.c -DJOIN --target=loongarch64-unknown-uefi -o %t.join.efi
// RUN: %uefi_run loongarch64 %t.join.efi '--qemu=-smp 4' --until "late: done" --timeout 60 | %FileCheck %s --check-prefix=JOIN
// RUN: %kairo --os-dir %t.os --sys-dir %t.sys %S/inputs/threads_late_program.k %S/inputs/threads_cores.c -DCRASH --target=loongarch64-unknown-uefi -o %t.crash.efi
// RUN: %uefi_run loongarch64 %t.crash.efi '--qemu=-smp 4' --until "on their way" --timeout 60 | %FileCheck %s --check-prefix=CRASH
