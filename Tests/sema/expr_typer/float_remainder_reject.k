// `%` and `%=` are built in on integers only. A float operand on either side,
// a literal or a library float included, is SC067E at the operator, with a
// note on the float operand, in the type check: no backend error is left
// for the build to find. Integer `%` is unchanged, and a generic bounded by
// a `%` requirement still does not accept a float.

interface Rem { fn op % (const self, const o: Self) -> Self }

fn <T impl Rem> rem(const a: T, const b: T) -> T { return a % b }

fn f(a: f64, b: f64) -> f64 { return a % b }
fn g(a: f32, b: f32) -> f32 {
    var x = a
    x %= b
    return x
}
fn lit() -> f64 { return 5.5 % 2.0 }
fn left(a: f64, b: i32) -> f64 { return a % b }
fn right(a: i32, b: f64) -> f64 { return a % b }
fn wide(a: f256, b: f256) -> f256 { return a % b }
fn ok(a: i32, b: i32) -> i32 {
    var x = a % b
    x %= 3
    return x
}

fn main() -> i32 {
    rem(1.0, 2.0)
    return rem(7, 4)
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: float_remainder_reject.k:11:40: error [SC067E]: '%' requires integer operands, not 'f64' and 'f64'
// CHECK-NEXT: float_remainder_reject.k:11:38: note [{{[A-Z0-9]+}}]: this operand is 'f64'
// CHECK: float_remainder_reject.k:14:7: error [SC067E]: '%=' requires integer operands, not 'f32' and 'f32'
// CHECK-NEXT: float_remainder_reject.k:14:5: note [{{[A-Z0-9]+}}]: this operand is 'f32'
// CHECK: float_remainder_reject.k:17:30: error [SC067E]: '%' requires integer operands, not '{{f64|float literal}}' and '{{f64|float literal}}'
// CHECK: float_remainder_reject.k:18:43: error [SC067E]: '%' requires integer operands, not 'f64' and 'i32'
// CHECK-NEXT: float_remainder_reject.k:18:41: note [{{[A-Z0-9]+}}]: this operand is 'f64'
// CHECK: float_remainder_reject.k:19:44: error [SC067E]: '%' requires integer operands, not 'i32' and 'f64'
// CHECK-NEXT: float_remainder_reject.k:19:46: note [{{[A-Z0-9]+}}]: this operand is 'f64'
// CHECK: float_remainder_reject.k:20:46: error [SC067E]: '%' requires integer operands, not 'f256' and 'f256'
// CHECK-NEXT: float_remainder_reject.k:20:44: note [{{[A-Z0-9]+}}]: this operand is 'f256'
// CHECK: float_remainder_reject.k:28:5: error [SC162E]: 'f64' does not conform to 'Rem': no member 'op %' with the requirement's signature
// CHECK-NOT: error
