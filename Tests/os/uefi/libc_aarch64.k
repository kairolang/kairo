// The os layer's C library on an aarch64 UEFI image: strtol, getenv and the
// memory functions (../legacy/inputs/libc_checks.c, run by
// ../legacy/inputs/libc_program.k).

// CHECK: libc checks: 0 failed, done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-aarch64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %S/../legacy/inputs/libc_program.k %S/../legacy/inputs/libc_checks.c --target=aarch64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-aarch64 %{ %uefi_run aarch64 %t.efi --until "done" | %FileCheck %s %}
