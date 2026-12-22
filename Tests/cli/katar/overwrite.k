// ktextract never writes into a file that is already there: it makes a new one
// and renames it over the name, with the permission bits of the file replaced.
// inputs/overwrite.py fills a destination before extracting into it.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: host-windows
// RUN: mkdir -p %t.d
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: { python3 -I %S/inputs/overwrite.py %t.d/ktextract %t.d/work || true; } | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK-DAG: PASS hard_link
// CHECK-DAG: PASS permission_bits
// CHECK-DAG: PASS long_name
// CHECK-DAG: PASS entries_like_temporaries
// CHECK-DAG: PASS leftovers
// CHECK-DAG: PASS twice
