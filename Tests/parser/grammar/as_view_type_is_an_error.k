// `view` is an ordinary name: `a as view` casts to a type named `view`, and
// `a as view S` is that cast followed by the name `S`, as `a as i32 S` is.
// With no type of that name in scope it is an unknown type.
struct Packet { var n: u16 }

fn f(a: i32) {
    type view = i64
    var w = a as view
    var x = a as i32 S
    var y = a as view S
}

fn g(a: i32) {
    var z = a as view Packet
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: as_view_type_is_an_error.k:9:22: error [R020E]: use of undeclared identifier 'S'
// CHECK: as_view_type_is_an_error.k:10:23: error [R020E]: use of undeclared identifier 'S'
// CHECK: as_view_type_is_an_error.k:14:18: error [R021E]: unknown type name 'view'
