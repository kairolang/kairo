// A declaration-scope `eval if` on `T == i32` with a type parameter has a
// different answer for each instance, while the members it chooses are the same
// for all; and a type against a value folds to nothing.

struct Point {
    var x: i32
}

class <T> Open {
    eval if T == i32 {
        var a: i32
    } else {
        var b: i32
    }
}

eval if Point == 5 {
    fn f() -> i32 {
        return 1
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: eval_if_type_compare_decl_scope.k:10:13: error [SC230E]: the condition of an 'eval if' outside a function body must fold once types are resolved; it depends on a type parameter
// CHECK-DAG: eval_if_type_compare_decl_scope.k:17:9: error [SC230E]: the condition of an 'eval if' outside a function body must fold once types are resolved; this name is not an 'eval' constant
