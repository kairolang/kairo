// A thread other than main, with a 64 KiB stack mostly in use, writes
// through sys::tty on x86_64 and aarch64 UEFI: the console's
// firmware calls go through the firmware gate (sys's cold::firmware), so
// they run on the gate's stack. (../legacy/inputs/threads_program.k)

// CHECK: threads tty: written from deep in a 64 KiB stack
// CHECK-NEXT: threads tty: joined

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, shell
// RUN: rm -rf %t.sys %t.efi %t.aa64.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DTTY --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "joined" | %FileCheck %s %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DTTY --target=aarch64-unknown-uefi -o %t.aa64.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64.efi --until "joined" | %FileCheck %s %}
