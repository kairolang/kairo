// An entry ktextract cannot write in full (a full disk, a file size limit) is
// an error, not an extracted file. inputs/write_error.py sets the limit.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: host-windows
// RUN: mkdir -p %t.d
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: { python3 -I %S/inputs/write_error.py %t.d/ktextract %t.d/work || true; } | %FileCheck %s
// CHECK: exit 1
// CHECK-NOT: extracted:
// CHECK: Error: failed to write data for 'big'
// CHECK-NOT: files written
