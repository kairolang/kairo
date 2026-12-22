// ../legacy/static_local_init_run.k as a UEFI image: built and linked
// wherever the target's root can be made, booted where QEMU and firmware are.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, shell
// RUN: rm -f %t.efi %t.free.efi
// RUN: %kairo %S/../legacy/static_local_init_run.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "static: done" | %FileCheck %S/../legacy/static_local_init_run.k %}
// RUN: %kairo %S/../legacy/static_local_init_run.k --freestanding --target=x86_64-unknown-uefi -o %t.free.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.free.efi --until "static: done" | %FileCheck %S/../legacy/static_local_init_run.k %}
