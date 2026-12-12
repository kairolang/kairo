// sys::osthread in an x86_64 UEFI image: the main thread lets a timed wait
// run out, then creates and joins a thread, 8 times; every create succeeds,
// so main's static record is never reaped. (../legacy/inputs/threads_main_wait.k)

// CHECK: main wait: 8 threads ran, 8 waits timed out
// CHECK-NEXT: main wait: done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, shell
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_main_wait.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "main wait: done" | %FileCheck %s %}