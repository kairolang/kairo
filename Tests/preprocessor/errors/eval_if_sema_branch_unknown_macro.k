// An unknown macro in an `eval if` branch whose condition has no
// `defined!` is an error only if Sema keeps the branch: the branch Sema
// discards is not expanded, at file scope and in a function body.

eval if 1 == 2 {
    eval A: i32 = discarded_a!()
} else {
    eval A: i32 = 1
}

fn f() -> i32 {
    eval if 2 < 1 {
        return discarded_b!()
    }

    return 0
}

eval if 1 + 1 == 2 {
    eval B: i32 = kept_b!()
} else {
    eval B: i32 = discarded_c!()
}

fn main() -> i32 { return A + B + f() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=discarded_
// CHECK: eval_if_sema_branch_unknown_macro.k:20:19: error [R013E]: unknown macro 'kept_b!' (macros must be defined or imported before use)
