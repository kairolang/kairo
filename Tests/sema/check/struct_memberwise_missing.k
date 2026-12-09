// A struct's memberwise `==`, `hash` or `<=>` calls the same operation on
// every field, so each field's type must implement the interface the `impl`
// names: SC398E at the field, with a note at the `impl`, once per field.
// The member keeps its declaration, so the struct still conforms and a
// struct holding it reports nothing more; its body is never typed, so no
// second error comes from inside it. A pointer field is not hashed
// memberwise. struct_memberwise_class_generic.k has the cases typing
// reports, which these errors stop before.

struct Q {
    var v: i32
}

struct NoEq impl Eq {
    var a: i32
    var q: Q
}

struct Holder impl Eq {
    var inner: NoEq
}

struct Floats impl Eq, Hash {
    var x: f64
    var y: f64
}

struct Order impl Ord {
    var q: Q
}

struct Ptr impl Hash {
    var p: *i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK-DAG: struct_memberwise_missing.k:16:12: error [SC398E]: field 'q' of 'NoEq' has no 'op ==': 'Q' does not implement 'Eq'
// CHECK-DAG: struct_memberwise_missing.k:14:18: note [SC398N]: 'impl Eq' asks for 'op ==' written from every field of 'NoEq'; one written for 'NoEq' replaces it
// CHECK-DAG: struct_memberwise_missing.k:24:12: error [SC398E]: field 'x' of 'Floats' has no 'hash': 'f64' does not implement 'Hash'
// CHECK-DAG: struct_memberwise_missing.k:25:12: error [SC398E]: field 'y' of 'Floats' has no 'hash': 'f64' does not implement 'Hash'
// CHECK-DAG: struct_memberwise_missing.k:29:12: error [SC398E]: field 'q' of 'Order' has no 'op <=>': 'Q' does not implement 'Ord'
// CHECK-DAG: struct_memberwise_missing.k:32:17: note [SC398N]: 'impl Hash' asks for 'hash' written from every field of 'Ptr'; one written for 'Ptr' replaces it
// CHECK-DAG: struct_memberwise_missing.k:33:12: error [SC398E]: field 'p' of 'Ptr' has no 'hash': '*i32' is a pointer, which is hashed by its address only through 'Hash', never by a member call
