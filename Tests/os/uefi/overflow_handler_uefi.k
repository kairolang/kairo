// A thread overruns its 64 KiB stack in an x86_64 UEFI program with a
// @handler(crash): the handler runs with the overflow's message and the exit
// status 128 + SIGSEGV. Before ExitBootServices the canary under the stack
// is found damaged at the thread's next switch and the handler runs on the
// runtime's crash stack (the boot core's, also when the thread ran on a
// core MP Services lent); after it the page tables are the program's, the
// thread's writes reach the guard page, and the handler runs on the core's
// fault stack. (../legacy/inputs/overflow_handler_program.k)

// CHECK-NOT: overflow: not reached
// CHECK-NOT: overflow: guard missed
// CHECK: overflow handler: kairo: stack overflow on thread {{[23]}} code 139

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, uefi-run-x86_64, shell
// RUN: rm -rf %t.sys %t.canary.efi %t.ebs.efi %t.guard.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/overflow_handler_program.k %S/inputs/canary_smp.c --target=x86_64-unknown-uefi -o %t.canary.efi
// RUN: %uefi_run x86_64 %t.canary.efi '--qemu=-smp 1' --until "code 139" --timeout 90 | %FileCheck %s
// RUN: %uefi_run x86_64 %t.canary.efi '--qemu=-smp 4' --until "code 139" --timeout 90 | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/overflow_handler_program.k %S/inputs/canary_smp.c -DEBS --target=x86_64-unknown-uefi -o %t.ebs.efi
// RUN: %uefi_run x86_64 %t.ebs.efi '--qemu=-smp 4' --until "code 139" --timeout 90 | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/overflow_handler_program.k %S/inputs/canary_smp.c -DEBS -DGUARD --target=x86_64-unknown-uefi -o %t.guard.efi
// RUN: %uefi_run x86_64 %t.guard.efi '--qemu=-smp 1' --until "code 139" --timeout 90 | %FileCheck %s
// RUN: %uefi_run x86_64 %t.guard.efi '--qemu=-smp 4' --until "code 139" --timeout 90 | %FileCheck %s
