// sys::osthread on an x86_64 UEFI image. A thread spins on an atomic with no
// call in its loop until a thread created after it sets the flag: on one core
// only the scheduler's timer lets the setter run.
// (../legacy/inputs/threads_program.k)

// CHECK: threads preempt: the spinner ended, counter 1

// --- lit wiring -----------------------------------------------------------
// XFAIL: *
// Waits on preemption of the UEFI boot core before ExitBootServices: the
// firmware keeps the timer there, and the scheduler preempts only once it
// wraps the firmware's interrupt gates. Until then the spinner keeps the core.
// REQUIRES: sysroot-x86_64-uefi, uefi-run-x86_64, shell
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DPREEMPT --target=x86_64-unknown-uefi -o %t.efi
// RUN: %uefi_run x86_64 %t.efi --until "done" --timeout 30 | %FileCheck %s
