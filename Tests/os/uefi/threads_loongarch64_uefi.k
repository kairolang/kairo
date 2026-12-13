// sys::osthread on a loongarch64 UEFI image: threads share the boot core,
// switched by `$tp`-keyed records and a 160-byte callee-saved frame. Two
// threads joined; a `thread` global per thread; 32 threads on one core;
// threads that allocate and free at once; sys::sync's wait and wake between
// two threads, a timed wait and a sleep; a sleeper woken while main only
// yields; the wake, bucket, timeout, sleep-order, TLS-alignment, scoped
// allocator and red-zone suite. (../legacy/inputs/threads_program.k)

// JOIN: threads join: sum 42, main id 1
// TLS: threads tls: 1701 1702 1703, main 1
// MANY: threads many: 320000
// HEAP: threads heap: 252500 252500 252500, handed back 0
// WAKE: threads wake: 2000 turns, timed wait false after 5 ms true, sleep 10 ms true
// SLEEPY: threads sleepy: the sleeper woke while main yielded true
// SUITE: suite wake: wake_one woke 1, wake_all the rest, 3 in all
// SUITE-NEXT: suite buckets: a wake of another word woke 0, its own 16
// SUITE-NEXT: suite timeout race: 200 waits returned
// SUITE-NEXT: suite sleep order: 3 2 1, early 0
// SUITE-NEXT: suite tls64: aligned true, distinct true
// SUITE-NEXT: suite scoped: each thread's scope its own true
// SUITE-NEXT: suite red zone: bad reads 0

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-loongarch64-uefi
// RUN: rm -rf %t.sys %t.d && mkdir -p %t.d
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DJOIN --target=loongarch64-unknown-uefi -o %t.d/join.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.d/join.efi --until "done" | %FileCheck %s --check-prefix=JOIN %}
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DTLS --target=loongarch64-unknown-uefi -o %t.d/tls.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.d/tls.efi --until "done" | %FileCheck %s --check-prefix=TLS %}
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DMANY --target=loongarch64-unknown-uefi -o %t.d/many.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.d/many.efi --until "done" | %FileCheck %s --check-prefix=MANY %}
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DHEAP --target=loongarch64-unknown-uefi -o %t.d/heap.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.d/heap.efi --until "done" | %FileCheck %s --check-prefix=HEAP %}
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DWAKE --target=loongarch64-unknown-uefi -o %t.d/wake.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.d/wake.efi --until "done" | %FileCheck %s --check-prefix=WAKE %}
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DSLEEPY --target=loongarch64-unknown-uefi -o %t.d/sleepy.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.d/sleepy.efi --until "done" | %FileCheck %s --check-prefix=SLEEPY %}
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k %S/../legacy/inputs/threads_more.c -DSUITE --target=loongarch64-unknown-uefi -o %t.d/suite.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.d/suite.efi --until "done" | %FileCheck %s --check-prefix=SUITE %}
