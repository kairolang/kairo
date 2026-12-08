// os::uefi::image::exit_boot_services ends boot services and gives the
// heap every free range of the memory map: 16 MiB, which the grow hook
// cannot get from the firmware after it, then comes from those ranges. The
// console is gone with boot services, so the result is a crash!, which the
// runtime writes to the serial port (inputs/heap_program.k, EBS).

// CHECK: after exit_boot_services: 16 MiB true, consistent true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %S/inputs/heap_program.k -DEBS --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "consistent" | %FileCheck %s %}
