// A call in a discriminant is computed only when the callee is an eval fn:
// a run-time function is SC128E, and the reason names it. An eval fn the walk
// cannot finish says where it stopped, and two variants that compute to one
// value are SC130E as two written ones are.

fn width() -> u32 {
    return 4
}

eval fn one() -> u32 {
    return 1
}

eval fn past(s: string) -> u8 {
    return s.data()[9]
}

enum Runs {
    Call = width(),
    // DIAG:      discriminant_eval_call_errors.k:[[#@LINE-1]]:12: error [SC128E]: an enum discriminant must be an integer constant that fits 'u32'; this one does not evaluate: a call is not evaluated at compile time: 'width' is not an 'eval' function
}

enum Stops derives u8 {
    Far = past("ab"),
    // DIAG:      discriminant_eval_call_errors.k:[[#@LINE-1]]:11: error [SC128E]: an enum discriminant must be an integer constant that fits 'u8'; this one does not evaluate: a call is not evaluated at compile time: {{.*}}is not there
}

enum Twice {
    A = one(),
    B = one(),
    // DIAG:      discriminant_eval_call_errors.k:[[#@LINE-1]]:5: error [SC130E]: 'B' has the same value as 'A' (1)
    // DIAG-NEXT: discriminant_eval_call_errors.k:[[#@LINE-3]]:5: note [SC130N]: 'A' is declared here
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
