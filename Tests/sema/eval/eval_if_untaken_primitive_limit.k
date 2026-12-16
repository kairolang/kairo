// A primitive limit its type does not have is an error where its code is
// kept. An `eval if` arm that is not taken names nothing, so an arm that asks
// for what a type lacks (a bool's MAX, an integer's EPSILON) is no error; the
// same spelling in a kept arm, in a condition, or outside every `eval if`
// still is.

eval if defined!(__no_such_macro_a__) {
    fn dead_decl() -> bool {
        return bool::MAX
    }
}

fn dead() {
    eval if defined!(__no_such_macro_a__) {
        var a = bool::MAX
        var b = f8e4m3::INFINITY.is_nan()
    } else if defined!(__no_such_macro_b__) {
        var c = byte::MIN
    } else {
        var d = 1
    }
}

fn kept() {
    eval if !defined!(__no_such_macro_a__) {
        var a = bool::MAX
    } else {
        var b = i32::EPSILON
    }

    eval if i32::EPSILON == 1 {
        var c = 1
    }

    var d = f8e4m3::INFINITY
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: eval_if_untaken_primitive_limit.k:26:17: error [R024E]: 'bool' has no 'MAX'
// CHECK: eval_if_untaken_primitive_limit.k:31:13: error [R024E]: 'i32' has no 'EPSILON'
// CHECK: eval_if_untaken_primitive_limit.k:35:13: error [R024E]: 'f8e4m3' has no 'INFINITY'
