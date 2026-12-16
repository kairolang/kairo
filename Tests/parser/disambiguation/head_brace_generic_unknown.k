// `Vector<i32> { } {` in a head: the parser does not know `Vector` (the
// builtin prelude is bound after parsing), and a name with generic arguments
// and no call is never a loop's iterable, so the braces are its initializer
// and the error is the initializer's own, not an undeclared `x`.

fn f() -> i32 {
    var s = 0
    for x in Vector<i32> { } { s += x }
    return s
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: head_brace_generic_unknown.k:8:14: error [SC088E]: 'Vector' declares a constructor
// CHECK-NOT: R020E

// RUN: { %kairo %s --type-check-only --print-ast=flat 2>&1 || true; } | %FileCheck %s --check-prefix=TREE
// TREE: for x in Vector<i32> {  } { s += x };
