// The os layer's C library on an x86_64 UEFI image: strtol, getenv and the
// memory functions (../legacy/inputs/libc_checks.c, run by
// ../legacy/inputs/libc_program.k).

// CHECK: libc checks: 0 failed, done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %S/../legacy/inputs/libc_program.k %S/../legacy/inputs/libc_checks.c --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "done" | %FileCheck %s %}
