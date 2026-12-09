// sys::osthread, sync and time on x86_64, aarch64 and riscv64 UEFI images:
// wake_one wakes one waiter and wake_all the rest; a wake of one word wakes
// no waiter of another, bucket shared or not; a timed wait raced by wakes
// returns once each time; sleeps of 30, 20 and 10 ms end in reverse order
// and none early; a 64-aligned thread-local is aligned in every thread; two
// threads with scoped allocators open at once allocate from their own; a
// red-zone leaf keeps its locals under preemption.
// (../legacy/inputs/threads_program.k, threads_more.c)

// CHECK: suite wake: wake_one woke 1, wake_all the rest, 3 in all
// CHECK-NEXT: suite buckets: a wake of another word woke 0, its own 16
// CHECK-NEXT: suite timeout race: 200 waits returned
// CHECK-NEXT: suite sleep order: 3 2 1, early 0
// CHECK-NEXT: suite tls64: aligned true, distinct true
// CHECK-NEXT: suite scoped: each thread's scope its own true
// CHECK-NEXT: suite red zone: bad reads 0

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, shell
// RUN: rm -rf %t.sys %t.efi %t.aa64.efi %t.rv64.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k %S/../legacy/inputs/threads_more.c -DSUITE --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "threads: done" | %FileCheck %s %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k %S/../legacy/inputs/threads_more.c -DSUITE --target=aarch64-unknown-uefi -o %t.aa64.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64.efi --until "threads: done" | %FileCheck %s %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k %S/../legacy/inputs/threads_more.c -DSUITE --target=riscv64-unknown-uefi -o %t.rv64.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64.efi --until "threads: done" | %FileCheck %s %}
