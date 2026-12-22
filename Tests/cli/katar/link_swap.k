// A directory or a file name in the destination can turn into a link while
// ktextract is extracting, after anything it looked at. The write must not
// follow it out. inputs/link_swap.py swaps one in while a large entry is read.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: host-windows
// RUN: mkdir -p %t.d
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: { python3 -I %S/inputs/link_swap.py %t.d/ktextract %t.d/work || true; } | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK: PASS directory
// CHECK-NEXT: PASS file
