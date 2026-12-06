// A macro defined only in an `eval if` branch the preprocessor decides
// false does not exist: a use of it is an unknown macro, at file scope and
// from a function body's dead branch alike.

macro ON! { 1 }

eval if !defined!(ON) {
    macro GONE! { 5 }
}

eval if defined!(ON) {
    eval KEPT: i32 = 1
} else {
    macro ALSO_GONE!(x) { x }
}

fn body() -> i32 {
    eval if !defined!(ON) {
        macro local! { 3 }
    }

    return local!
}

fn main() -> i32 {
    return GONE! + ALSO_GONE!(KEPT) + body()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: eval_if_dead_branch_macro_unknown.k:22:12: error [R013E]: unknown macro 'local!'
// CHECK-DAG: eval_if_dead_branch_macro_unknown.k:26:12: error [R013E]: unknown macro 'GONE!'
// CHECK-DAG: eval_if_dead_branch_macro_unknown.k:26:20: error [R013E]: unknown macro 'ALSO_GONE!'
