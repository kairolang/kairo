// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="redefinition of '_'"
//
// A `_` parameter binds no name (variables.mdx, Discards): any number of
// them share a signature, and reading or assigning `_` in the body is an
// undeclared name, as after a body `var _ = e`. A real redefinition beside
// one is still R029E.

fn read_one(_: i32) -> i32 {
    // CHECK: nameres_discard_param_errors.k:[[@LINE+1]]:12: error [R020E]: use of undeclared identifier '_'
    return _
}

fn read_after_two(_: i32, _: i32) -> i32 {
    // CHECK: nameres_discard_param_errors.k:[[@LINE+1]]:13: error [R020E]: use of undeclared identifier '_'
    var y = _
    return y
}

fn read_after_var(_: i32) -> i32 {
    var _ = 5
    // CHECK: nameres_discard_param_errors.k:[[@LINE+1]]:12: error [R020E]: use of undeclared identifier '_'
    return _
}

fn assign(_: i32, _: i32) {
    // CHECK: nameres_discard_param_errors.k:[[@LINE+1]]:5: error [R020E]: use of undeclared identifier '_'
    _ = 2
}

fn <T> gen_read(_: T, _: T) -> T {
    // CHECK: nameres_discard_param_errors.k:[[@LINE+1]]:12: error [R020E]: use of undeclared identifier '_'
    return _
}

class C {
    fn m(self, _: i32, _: i32) -> i32 {
        // CHECK: nameres_discard_param_errors.k:[[@LINE+1]]:16: error [R020E]: use of undeclared identifier '_'
        return _
    }
}

fn closure_read() -> i32 {
    // CHECK: nameres_discard_param_errors.k:[[@LINE+1]]:49: error [R020E]: use of undeclared identifier '_'
    var f = fn (_: i32, _: i32) -> i32 { return _ }
    return f(1, 2)
}

fn real_redefinition(x: i32, _: i32, _: i32) -> i32 {
    // CHECK: nameres_discard_param_errors.k:[[@LINE+1]]:5: error [R029E]: redefinition of 'x'
    var x = 4
    return x
}
