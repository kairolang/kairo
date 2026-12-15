// What a declaration-scope `eval if` on a `typeof` comparison cannot decide is
// SC230E: a type parameter, whose answer is each instance's, and a side that
// only typing an expression can name.

fn value() -> i32 {
    return 1
}

class <T> Open {
    eval if typeof T == i32 {
        var a: i32
    } else {
        var b: i32
    }
}

eval if typeof value() == i32 {
    fn f() -> i32 {
        return 1
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: eval_if_typeof_decl_scope_reject.k:10:13: error [SC230E]: the condition of an 'eval if' outside a function body must fold once types are resolved; it depends on a type parameter
// CHECK-DAG: eval_if_typeof_decl_scope_reject.k:17:9: error [SC230E]: the condition of an 'eval if' outside a function body must fold once types are resolved; only primitives, type names and type aliases without arguments are compared by 'typeof' here
