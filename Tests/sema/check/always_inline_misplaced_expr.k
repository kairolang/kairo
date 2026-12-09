// A function-only attribute written before an expression on the same line
// applies to nothing: SC143E, with a fix-it that removes it, for
// `@always_inline` and the rest of the family (`@no_inline` here). It is not
// a feature to come, so it is not the expression-attribute gate (SC116E).

class T { var v: i32 }

fn f(p: *T, n: i32) -> i32 {
    @always_inline p
    return @no_inline n + 1
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: always_inline_misplaced_expr.k:9:5: error [SC143E]: '@always_inline' applies only to a function
// CHECK-NEXT: fix-it:"{{.*}}always_inline_misplaced_expr.k":{9:5-9:19}:""
// CHECK: always_inline_misplaced_expr.k:10:12: error [SC143E]: '@no_inline' applies only to a function
// CHECK-NEXT: fix-it:"{{.*}}always_inline_misplaced_expr.k":{10:12-10:22}:""
