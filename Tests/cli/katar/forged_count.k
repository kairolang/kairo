// The entry count in a trailer is the archive's word. ktextract must reach the
// first bad table entry without setting memory aside for that many.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux
// RUN: mkdir -p %t.d
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: { python3 -I %S/inputs/forged_count.py %t.d/ktextract %t.d/work || true; } | %FileCheck %s
// CHECK: exit 1
// CHECK-NEXT: Error: malformed archive table
