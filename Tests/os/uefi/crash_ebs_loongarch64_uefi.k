// A crash and a CPU exception on a thread of a loongarch64 UEFI image after
// ExitBootServices: the firmware's console is gone, so the report goes to
// the board's UART, and the machine stops.
// (inputs/threads_la_ebs.k, inputs/threads_la_trap.c)

// CRASH: threads la ebs: a crash after ExitBootServices
// FAULT: kairo: CPU exception 12 at 0x

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-loongarch64-uefi
// RUN: rm -rf %t.sys %t.c.efi %t.f.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_la_ebs.k %S/inputs/threads_la_trap.c -DCRASH --target=loongarch64-unknown-uefi -o %t.c.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.c.efi --until "ExitBootServices" --timeout 60 | %FileCheck %s --check-prefix=CRASH %}
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_la_ebs.k %S/inputs/threads_la_trap.c -DFAULT --target=loongarch64-unknown-uefi -o %t.f.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.f.efi --until "CPU exception" --timeout 60 | %FileCheck %s --check-prefix=FAULT %}
