// An attribute nothing knows, written before an expression, is SC145E like
// one before a declaration, not a feature still to come (SC116E). A known
// name that has no expression meaning yet keeps SC116E.

fn f() -> i32 {
    var a = @try_resize_in_place 3
    var b = @bogus 4
    var c = @align(16) 5
    return a + b + c
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="warning [" --implicit-check-not="error ["
// CHECK: attr_expr_unknown.k:6:13: error [SC145E]: unknown attribute '@try_resize_in_place'
// CHECK: attr_expr_unknown.k:7:13: error [SC145E]: unknown attribute '@bogus'
// CHECK: attr_expr_unknown.k:8:13: error [SC116E]: the expression attribute '@align' is not yet supported
