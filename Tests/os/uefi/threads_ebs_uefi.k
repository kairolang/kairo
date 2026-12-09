// sys::osthread on an x86_64 UEFI image whose first thread is created after
// ExitBootServices: the firmware's Stall is gone, so the clock times the
// counter against PIT channel 2 and hands the scheduler its rate, and with
// no firmware timer left the idle thread polls the deadlines. A thread
// sleeps 20 ms and is joined. (../legacy/inputs/threads_program.k)

// CHECK: threads ebs: slept 20 ms true, flag 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, shell
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DEBS --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "done" | %FileCheck %s %}
