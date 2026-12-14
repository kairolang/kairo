// sys::osthread, sync and time on x86 with no OS, i686 and x86_64 (the
// long-mode stage), on the os layer's scheduler:
// wake_one wakes one waiter and wake_all the rest; a wake of one word wakes
// no waiter of another, bucket shared or not; a timed wait raced by wakes
// returns once each time; sleeps of 30, 20 and 10 ms end in reverse order
// and none early; a 64-aligned thread-local is aligned in every thread; two
// threads with scoped allocators open at once allocate from their own; a
// red-zone leaf keeps its locals under preemption.
// (inputs/threads_program.k, inputs/threads_more.c)

// CHECK: suite wake: wake_one woke 1, wake_all the rest, 3 in all
// CHECK-NEXT: suite buckets: a wake of another word woke 0, its own 16
// CHECK-NEXT: suite timeout race: 200 waits returned
// CHECK-NEXT: suite sleep order: 3 2 1, early 0
// CHECK-NEXT: suite tls64: aligned true, distinct true
// CHECK-NEXT: suite scoped: each thread's scope its own true
// CHECK-NEXT: suite red zone: bad reads 0

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k %S/inputs/threads_more.c -DSUITE --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "threads: done" | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k %S/inputs/threads_more.c -DSUITE --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --until "threads: done" | %FileCheck %s
