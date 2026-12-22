// A float hole's digits never depend on an allocation: with FmtBuf's capacity the formatter lays them out in the
// buffer it was given, so an allocator that fails cannot turn a number into empty text.

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %S/inputs/fmt_alloc_fails.c %S/../../Lib/rt/fmt_float.c %S/../../Lib/rt/fmt_layout.c %S/../../Lib/rt/fmt_exact.c %S/../../Lib/rt/fmt_decode.c %S/../../Lib/rt/fmt_dragonbox32.c %S/../../Lib/rt/fmt_dragonbox64.c -I %S/../../Lib -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK: f128 max: 4936 bytes, 118973149535
// CHECK: f128 min: 4972 bytes, 064752
// CHECK: allocations asked for: 0
// CHECK: ok
