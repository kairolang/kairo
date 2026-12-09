// sys::osthread on an x86_64 UEFI image, where threads share the boot core and
// switch when they wait, sleep, yield or end: 32 threads, more than any core
// count, each add 10000 to one counter. (../legacy/inputs/threads_program.k)

// CHECK: threads many: 320000

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, shell
// RUN: rm -rf %t.sys %t.efi %t.aa64.efi %t.rv64.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DMANY --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "done" | %FileCheck %s %}
