// Two ffi imports of one file that reach the same header bring each of its
// names once: an overload set reached both ways lists every function once, and
// the import-use dump names both imports as the name's origins.
ffi "c++" import "kit.hh"
ffi "c++" import "kit_more.hh"

fn main() -> i32 {
    var p = pick
    return base() + more()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="is declared here"
// CHECK: named_once.k:8:13: error [SC094E]: 'pick' names an overloaded function
// CHECK: kit.hh:3:5: note {{.*}}'pick' is declared here
// CHECK: kit.hh:4:8: note {{.*}}'pick' is declared here
//
// RUN: rm -f %t.json
// RUN: { %kairo %s --type-check-only --dump-import-uses=%t.json 2>/dev/null || true; }
// RUN: %FileCheck %s --check-prefix=USES --input-file=%t.json
// USES-DAG: "name": "base", "origins": [{{[0-9]+}}, {{[0-9]+}}]
// USES-DAG: "name": "more", "origins": [{{[0-9]+}}]
