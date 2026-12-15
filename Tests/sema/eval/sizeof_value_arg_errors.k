class <eval N: usize> Buf { fn Buf(self) { } }

struct Own { var raw: [u8; sizeof Own] }

fn object(x: i32) { var a = Buf<sizeof x>() }
fn <eval N: usize> value() { var a = Buf<sizeof N>() }
fn none() { var a = Buf<sizeof Missing>() }
fn <T> outside() { var a = Buf<alignof U>() }

// The type measured is named and is whole where it is measured: an object's
// type is not known yet, and a struct has no size inside its own body.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :3:{{[0-9]+}}: error [SC192E]: {{.*}}'Own' has no size inside its own body
// CHECK-DAG: :5:{{[0-9]+}}: error [SC192E]: {{.*}}'sizeof' of an object is not computed here; name its type
// CHECK-DAG: :6:{{[0-9]+}}: error [R023E]: 'N' is a value parameter and cannot be used as a type
// CHECK-DAG: :7:{{[0-9]+}}: error [R021E]: unknown type name 'Missing'
// CHECK-DAG: :8:{{[0-9]+}}: error [R021E]: unknown type name 'U'
