// A crash while another thread holds the firmware gate's lock, stopped
// inside a firmware call: the crash owner's output goes through that gate
// (the runtime's console on UEFI) and never waits for the lock, whose
// holder may never run again, so the @handler(crash)'s report completes.
// (../legacy/inputs/crash_handler_threads.k, ../legacy/inputs/threads_fwhold.c)

// CHECK: crash handler entered
// CHECK-NEXT: crash handler calls 1 end

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, shell
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/crash_handler_threads.k %S/../legacy/inputs/threads_fwhold.c -DFWHOLD --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "end" | %FileCheck %s %}
