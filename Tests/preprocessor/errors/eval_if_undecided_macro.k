// A `macro` in an `eval if` branch that the preprocessor cannot decide is
// S109E: macros are expanded before Sema folds the condition, so the macro
// would exist whether or not the branch is kept. The note points at what
// leaves the condition undecided: an operand other than `true`, `false`,
// `!`, `&&`, `||` and `defined!`, the earlier condition of an else chain,
// or the outer branch of a nested one. A macro of a block that lies inside
// the branch goes with the branch and is no error.

eval WIDE = true

eval if sizeof usize == 8 {
    macro WORD! { 8 }
}

eval if WIDE {
    macro WIDE_ON! { 1 }
}

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) || 1 == 1 {
    macro MIXED! { 1 }
}

eval if WIDE {
    eval X: i32 = 1
} else {
    macro OTHERWISE! { 2 }
}

eval if sizeof usize == 8 {
    eval if true {
        macro NESTED! { 3 }
    }
}

eval if sizeof usize == 8 {
    fn inside() -> i32 {
        macro OWN! { 4 }
        return OWN!
    }
}

fn body() -> i32 {
    eval if sizeof usize == 8 {
        macro LOCAL! { 5 }
    }

    return LOCAL!
}

fn main() -> i32 { return WORD! + WIDE_ON! + MIXED! + NESTED! + body() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=OWN
// CHECK: eval_if_undecided_macro.k:12:11: error [S109E]: macro 'WORD!' is defined in an 'eval if' branch that is decided only after macros are expanded
// CHECK-NEXT: eval_if_undecided_macro.k:11:9: note [S109N]: the preprocessor decides only `true`, `false`, `!`, `&&`, `||` and `defined!`: the rest of this condition is folded after macros are expanded
// CHECK: eval_if_undecided_macro.k:16:11: error [S109E]: macro 'WIDE_ON!'
// CHECK-NEXT: eval_if_undecided_macro.k:15:9: note [S109N]:
// CHECK: eval_if_undecided_macro.k:20:11: error [S109E]: macro 'MIXED!'
// CHECK-NEXT: eval_if_undecided_macro.k:19:9: note [S109N]: the preprocessor decides only
// CHECK: eval_if_undecided_macro.k:26:11: error [S109E]: macro 'OTHERWISE!'
// CHECK-NEXT: eval_if_undecided_macro.k:23:9: note [S109N]:
// CHECK: eval_if_undecided_macro.k:31:15: error [S109E]: macro 'NESTED!'
// CHECK-NEXT: eval_if_undecided_macro.k:29:9: note [S109N]:
// CHECK: eval_if_undecided_macro.k:44:15: error [S109E]: macro 'LOCAL!'
// CHECK-NEXT: eval_if_undecided_macro.k:43:13: note [S109N]:

// RUN: %kairo --explain S109E | %FileCheck %s --check-prefix=EXPLAIN
// EXPLAIN: a macro in an 'eval if' branch that is decided after expansion
