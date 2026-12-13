// sys::osthread over every core of a loongarch64 UEFI machine. The
// firmware's MP Services list only the boot core; the others wait in the
// firmware's start code, and the scheduler starts each through its mailbox
// and an IPI, from the MADT's core list. Each core's stable timer preempts
// its threads, IPIs wake it, and before ExitBootServices a firmware call
// runs on the boot core. 32 threads spread over 1, 2 and 4 cores; a mutex
// and condition variable pass every item once; threads on every core print
// through the firmware's console; ExitBootServices with threads on every
// core loses none; a spinner on every core gives way to threads that
// yield only by its own core's timer; and an image that returns gives
// every core back to the firmware, which goes on to its next boot option.
// (../legacy/inputs/threads_smp_program.k, inputs/threads_la_smp.k,
// inputs/threads_la_core.c)

// S1: smp spread: cores 1, work 3200000
// S2: smp spread: cores 2, work 3200000
// S4: smp spread: cores 4, work 3200000
// MUTEX: smp mutex: taken 20000, sum 3049990000, counter 120000
// FWCALL-DAG: smp fwcall: thread 0 line 3
// FWCALL-DAG: smp fwcall: thread 7 line 3
// FWCALL: smp fwcall: cores {{[234]}}, work 640000
// E2: smp ebs: status 0, work 6400000, cores before 2, after 2
// E4: smp ebs: status 0, work 6400000, cores before 4, after 4
// P2: threads la smp: preempted on cores 2
// P2-NEXT: threads la smp: cores 2, returning
// P2: starting Boot0000
// P4: threads la smp: preempted on cores 4
// P4-NEXT: threads la smp: cores 4, returning
// P4: starting Boot0000

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-loongarch64-uefi
// RUN: rm -rf %t.sys %t.s.efi %t.m.efi %t.f.efi %t.e.efi %t.p2.efi %t.p4.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_program.k %S/inputs/threads_la_core.c -DSPREAD --target=loongarch64-unknown-uefi -o %t.s.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.s.efi --until "smp: done" --timeout 90 | %FileCheck %s --check-prefix=S1 %}
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.s.efi '--qemu=-smp 2' --until "smp: done" --timeout 90 | %FileCheck %s --check-prefix=S2 %}
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.s.efi '--qemu=-smp 4' --until "smp: done" --timeout 90 | %FileCheck %s --check-prefix=S4 %}
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_program.k %S/inputs/threads_la_core.c -DMUTEX --target=loongarch64-unknown-uefi -o %t.m.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.m.efi '--qemu=-smp 4' --until "smp: done" --timeout 120 | %FileCheck %s --check-prefix=MUTEX %}
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_program.k %S/inputs/threads_la_core.c -DFWCALL --target=loongarch64-unknown-uefi -o %t.f.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.f.efi '--qemu=-smp 4' --until "smp: done" --timeout 90 | %FileCheck %s --check-prefix=FWCALL %}
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_smp_program.k %S/inputs/threads_la_core.c -DEBS --target=loongarch64-unknown-uefi -o %t.e.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.e.efi '--qemu=-smp 2' --until "smp: done" --timeout 90 | %FileCheck %s --check-prefix=E2 %}
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.e.efi '--qemu=-smp 4' --until "smp: done" --timeout 90 | %FileCheck %s --check-prefix=E4 %}
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_la_smp.k %S/inputs/threads_la_core.c -DC2 -DPREEMPT --target=loongarch64-unknown-uefi -o %t.p2.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.p2.efi '--qemu=-smp 2' --until "starting Boot0000" --timeout 90 | %FileCheck %s --check-prefix=P2 %}
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_la_smp.k %S/inputs/threads_la_core.c -DC4 -DPREEMPT --target=loongarch64-unknown-uefi -o %t.p4.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.p4.efi '--qemu=-smp 4' --until "starting Boot0000" --timeout 90 | %FileCheck %s --check-prefix=P4 %}
