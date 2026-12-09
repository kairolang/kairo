// A `thread` global on the main thread of an x86_64 UEFI image: the start
// code gives the main thread its thread-local block and points the thread
// register at it (the GS base, holding a stand-in TEB) before the static constructors run
// (../legacy/inputs/tls_program.k, shared with the BIOS run).

// CHECK: tls main: counter 42, zeroed 84, label per-thread ok

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %S/../legacy/inputs/tls_program.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "thread ok" | %FileCheck %s %}
