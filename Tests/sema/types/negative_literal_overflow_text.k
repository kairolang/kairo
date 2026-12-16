// RUN: { %kairo %s --type-check-only --error-format=basic 2>&1 || true; } | %FileCheck %s
//
// SC075E names a negated literal with its sign.

fn main() -> i32 {
    var b: u8 = 1
    // CHECK: error [SC075E]: literal '-1' does not fit in 'u8'
    var x = -1 + b
    return x as i32
}
