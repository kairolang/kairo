// A Kairo struct with a field of an unknown type, used as a C++ container's
// element: the field has no canonical type, so no stand-in is built for the
// record. The unknown name is the one error.
ffi "c++" import "vector"

struct S { var x: Bogus; var y: i32 }

fn main() -> i32 {
    var v: cxx::std::vector<S>
    v.push_back(S{ y: 1 })
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: standin_unresolved_field.k:6:19: error [R021E]: unknown type name 'Bogus'
// CHECK-NOT: unwrap!
