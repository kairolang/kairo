// A named `import cxx::std::pair` beside a named import of a Kairo `pair`:
// two entities under one name, both written by hand, so the import is the
// mistake and R016E is reported there, with a note at each declaration.

ffi "c++" import "utility"

import geo::pair
// CHECK: cxx_overlay_import_collision.k:[[@LINE+1]]:1: error [R016E]: ambiguous import: 'pair' names more than one non-function symbol
import cxx::std::pair
// CHECK-DAG: geo.k:1:{{[0-9]+}}: note [R016N]: 'pair' could be the struct declared here
// CHECK-DAG: note [R016N]: 'pair' could be the {{.*}} declared here

fn f() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/inputs/cxx_overlay_import --type-check-only 2>&1 || true; } | %FileCheck %s
