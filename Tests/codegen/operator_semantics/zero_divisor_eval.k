// OperatorSemantics: an `eval` value divided by a divisor that is 0 at
// compile time is SC470E, as anywhere else; it never reaches the backend's
// constant evaluator.
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --implicit-check-not=CL001E --implicit-check-not=SC470E

eval ZERO: i32 = 0

// CHECK: zero_divisor_eval.k:[[@LINE+1]]:{{[0-9]+}}: error [SC470E]: integer division by zero: the divisor is 0
eval PER: i32 = 64 / ZERO

// CHECK: zero_divisor_eval.k:[[@LINE+1]]:{{[0-9]+}}: error [SC470E]: integer remainder by zero: the divisor is 0
eval REM: u64 = 64 % 0

fn main() -> i32 {
    return PER + REM as i32
}
