// ktextract reaches every output through directory handles and follows no link
// inside the destination, one that points back into it included.
// inputs/link_confinement.py fills a destination before extracting into it.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: host-windows
// RUN: mkdir -p %t.d
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: { python3 -I %S/inputs/link_confinement.py %t.d/ktextract %t.d/work || true; } | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK-DAG: PASS mid_outside
// CHECK-DAG: PASS mid_dangling
// CHECK-DAG: PASS mid_inside
// CHECK-DAG: PASS last_outside
// CHECK-DAG: PASS last_dangling
// CHECK-DAG: PASS last_inside
// CHECK-DAG: PASS file_for_dir
// CHECK-DAG: PASS dir_for_file
// CHECK-DAG: PASS existing
// CHECK-DAG: PASS linked_destination
// CHECK-DAG: PASS deep
