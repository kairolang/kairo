// sys::osthread on an x86_64 UEFI image, where threads share the boot core and
// switch when they wait, sleep, yield or end. A thread overruns its 64 KiB
// stack: the canary under it is found damaged at its next switch and the
// program stops. (../legacy/inputs/threads_program.k)

// CHECK: kairo: stack overflow on thread 2

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, shell
// RUN: rm -rf %t.sys %t.efi %t.aa64.efi %t.rv64.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DCANARY --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "thread 2" | %FileCheck %s %}
