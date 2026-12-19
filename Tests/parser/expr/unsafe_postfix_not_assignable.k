// `unsafe (p)->f` and `unsafe *p` are values (the prefix covers the whole
// operand), so assigning to them is SC071E; the parenthesized prefix is the place form.

struct S {
    var f: i32
}

fn main() -> i32 {
    var s = S{f: 1}
    var unsafe *p = unsafe (&s as unsafe *S)
    unsafe (p)->f = 5
    unsafe *p = S{f: 7}
    unsafe (*p).f += 1
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG: unsafe_postfix_not_assignable.k:11:5: error [SC071E]: left side of assignment is not assignable
// DIAG: unsafe_postfix_not_assignable.k:12:5: error [SC071E]: left side of assignment is not assignable
// DIAG: unsafe_postfix_not_assignable.k:13:5: error [SC071E]: left side of assignment is not assignable
