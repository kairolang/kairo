// The firmware gate serialises every call, the main thread's too: main's
// call stays open across thread switches (a preemption between two calls
// of one operation leaves it so), and a second thread's call, made meanwhile,
// waits for it instead of running inside it, on one core and on four.
// (inputs/threads_fw_main.k, inputs/threads_fw_main.c)

// CHECK: fw gate: calls did not overlap
// CHECK-NEXT: fw gate: done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, uefi-run-x86_64, shell
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_fw_main.k %S/inputs/threads_fw_main.c --target=x86_64-unknown-uefi -o %t.efi
// RUN: %uefi_run x86_64 %t.efi '--qemu=-smp 1' --until "fw gate: done" --timeout 90 | %FileCheck %s
// RUN: %uefi_run x86_64 %t.efi '--qemu=-smp 4' --until "fw gate: done" --timeout 90 | %FileCheck %s
