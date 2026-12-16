// f128 in an x86_64, an i686 and an aarch64 UEFI image: its arithmetic,
// comparison and conversions link, with compiler-rt's helpers compiled into
// the runtime, and give the bits they give under an OS
// (../inputs/f128_program.k). No firmware to run the i686 image on.

// CHECK: f128 1.333333333: 0 failed, done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, sysroot-i686-uefi, sysroot-aarch64-uefi
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/../inputs/f128_program.k -DWITH_F80 --target=x86_64-unknown-uefi -o %t/x64.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t/x64.efi --until "done" | %FileCheck %s %}
// RUN: %kairo %S/../inputs/f128_program.k -O3 --freestanding --target=x86_64-unknown-uefi -o %t/free.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t/free.efi --until "done" | %FileCheck %s %}
// RUN: %kairo %S/../inputs/f128_program.k --target=aarch64-unknown-uefi -o %t/a64.efi
// RUN: %if uefi-run-aarch64 %{ %uefi_run aarch64 %t/a64.efi --until "done" | %FileCheck %s %}
// RUN: %kairo %S/../inputs/f128_program.k --target=i686-unknown-uefi -o %t/x86.efi
