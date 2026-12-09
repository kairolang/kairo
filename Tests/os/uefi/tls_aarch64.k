// A `thread` global on the main thread of an aarch64 UEFI image: the start
// code gives the main thread its thread-local block and points the thread
// register at it (x18, holding a stand-in TEB) before the static constructors run
// (../legacy/inputs/tls_program.k, shared with the BIOS run).

// CHECK: tls main: counter 42, zeroed 84, label per-thread ok

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-aarch64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %S/../legacy/inputs/tls_program.k --target=aarch64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-aarch64 %{ %uefi_run aarch64 %t.efi --until "thread ok" | %FileCheck %s %}
