// A UEFI image with no @handler(oom) that asks for more than the heap and
// the firmware have (64 GiB) gets the default out-of-memory handler: its
// message on the console, then the image exits (inputs/heap_program.k, OOM).

// CHECK: kairo: out of memory
// CHECK-NOT: not reached

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %S/inputs/heap_program.k -DOOM --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "out of memory" | %FileCheck %s %}
