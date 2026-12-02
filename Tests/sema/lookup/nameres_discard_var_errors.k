// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="redefinition of '_'"
//
// `var _ = e` binds no name (variables.mdx, Discards): reading or
// assigning `_` after it is an undeclared name, the same as after
// `var (a, _) = t`. A real redefinition is still R029E.

fn num(i: i32) -> i32 { return i }

fn read_one() -> i32 {
    var _ = num(1)
    // CHECK: nameres_discard_var_errors.k:[[@LINE+1]]:12: error [R020E]: use of undeclared identifier '_'
    return _
}

fn read_after_two() -> i32 {
    var _ = num(1)
    const _ = num(2)
    // CHECK: nameres_discard_var_errors.k:[[@LINE+1]]:13: error [R020E]: use of undeclared identifier '_'
    var y = _
    return y
}

fn assign() {
    var _ = num(1)
    // CHECK: nameres_discard_var_errors.k:[[@LINE+1]]:5: error [R020E]: use of undeclared identifier '_'
    _ = 2
}

fn real_redefinition() -> i32 {
    var _ = num(1)
    var x = num(2)
    var _ = num(3)
    // CHECK: nameres_discard_var_errors.k:[[@LINE+1]]:5: error [R029E]: redefinition of 'x'
    var x = num(4)
    return x
}

