// Preemption of a loongarch64 UEFI image's boot core. A thread spins on an
// atomic with no call in its loop until a thread created after it sets the
// flag: only a timer interrupt lets the setter run. Before ExitBootServices
// the interrupt is the firmware's own timer, which reaches the scheduler
// through sys's EENTRY wrapped around the firmware's; after it the stable
// timer (TCFG) is sys's, at 1 kHz, and also ends main's 20 ms sleep.
// (../legacy/inputs/threads_program.k; inputs/threads_la_ebs.k, whose line
// goes to the runtime's console, the board's UART after the exit)

// FW: threads preempt: the spinner ended, counter 1
// OWN: threads la ebs: the spinner ended, counter 1, slept 20 ms true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-loongarch64-uefi
// RUN: rm -rf %t.sys %t.fw.efi %t.own.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DPREEMPT --target=loongarch64-unknown-uefi -o %t.fw.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.fw.efi --until "done" --timeout 60 | %FileCheck %s --check-prefix=FW %}
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_la_ebs.k %S/inputs/threads_la_trap.c --target=loongarch64-unknown-uefi -o %t.own.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.own.efi --until "slept" --timeout 60 | %FileCheck %s --check-prefix=OWN %}
