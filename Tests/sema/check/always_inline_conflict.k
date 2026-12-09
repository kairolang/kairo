// `@always_inline` and `@no_inline` contradict each other (SC400E, with a
// fix-it that removes `@always_inline`), and `@always_inline` applies only
// to a function (SC143E), on a declaration or a statement alike.

@always_inline @no_inline
fn both() -> i32 { return 1 }

@always_inline
struct NotAFn { var x: i32 }

fn main() -> i32 {
    @always_inline
    var v = 1
    return both() + v
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: always_inline_conflict.k:5:1: error [SC400E]: '@always_inline' and '@no_inline' contradict each other
// CHECK-DAG: always_inline_conflict.k:8:1: error [SC143E]: '@always_inline' applies only to a function
// CHECK-DAG: always_inline_conflict.k:12:5: error [SC143E]: '@always_inline' applies only to a function

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=FIX
// FIX: always_inline_conflict.k:5:1: error [SC400E]
// FIX: fix-it:"{{.*}}always_inline_conflict.k":{5:1-5:{{[0-9]+}}}:""
