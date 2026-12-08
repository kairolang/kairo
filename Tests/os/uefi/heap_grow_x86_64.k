// An allocation far larger than the heap's static buffer succeeds in a UEFI
// image, and the block is StaticHeap's: StaticHeap is the image's global
// allocator, and the start code gave it a grow hook over the firmware's
// pages (inputs/heap_program.k).

// CHECK: grown: 1 MiB true, from the heap true, consistent true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %S/inputs/heap_program.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi | %FileCheck %s %}
