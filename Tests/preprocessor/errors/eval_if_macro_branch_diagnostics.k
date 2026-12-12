// An `eval if` a macro makes drops what its untaken branches would report,
// as a written one does: an unknown macro or a compile_error! there is
// nothing, whether the condition asks `defined!` or only Sema decides it,
// in a two-branch chain and an `else if` chain. The kept branch's unknown
// macro is still an error, at the invocation.

macro pick_open!() {
    eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
        eval A: i32 = discarded_a!()
    } else {
        eval A: i32 = 1
    }
}

macro pick_sema!() {
    eval if 1 == 2 {
        compile_error!("discarded_b")
    } else if 2 == 2 {
        eval B: i32 = kept_b!()
    } else {
        eval B: i32 = discarded_c!()
    }
}

pick_open!()
pick_sema!()

fn main() -> i32 { return A + B }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=discarded_
// CHECK: eval_if_macro_branch_diagnostics.k:26:1: error [R013E]: unknown macro 'kept_b!' (macros must be defined or imported before use)
