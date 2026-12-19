// An eval binding is reported when what it reads reaches it back, and only
// then: a binding that reads a cycle without being in it is no error.

eval A: i32 = B + 1
eval B: i32 = A + 1
eval C: i32 = A + 2
eval S: i32 = S + 1
eval P: i32 = Q * 2
eval Q: i32 = R + 1
eval R: i32 = P - 1
eval T: i32 = P + Q + R
eval fn g() -> i32 {
    return U + 1
}

eval U: i32 = g()
fn main() -> i32 {
    return C + T
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK: eval_cycle_members.k:4:6: error [SC196E]: the value of 'eval A' depends on itself through 'B'; an eval binding cannot be computed from its own value
// CHECK-NEXT: eval_cycle_members.k:4:15: note [SC196N]: its initializer, which reads it back
// CHECK-NEXT: eval_cycle_members.k:5:6: error [SC196E]: the value of 'eval B' depends on itself through 'A'; an eval binding cannot be computed from its own value
// CHECK-NEXT: eval_cycle_members.k:5:15: note [SC196N]: its initializer, which reads it back
// CHECK-NEXT: eval_cycle_members.k:7:6: error [SC196E]: the value of 'eval S' depends on itself through 'S'; an eval binding cannot be computed from its own value
// CHECK-NEXT: eval_cycle_members.k:7:15: note [SC196N]: its initializer, which reads it back
// CHECK-NEXT: eval_cycle_members.k:8:6: error [SC196E]: the value of 'eval P' depends on itself through 'Q'; an eval binding cannot be computed from its own value
// CHECK-NEXT: eval_cycle_members.k:8:15: note [SC196N]: its initializer, which reads it back
// CHECK-NEXT: eval_cycle_members.k:9:6: error [SC196E]: the value of 'eval Q' depends on itself through 'R'; an eval binding cannot be computed from its own value
// CHECK-NEXT: eval_cycle_members.k:9:15: note [SC196N]: its initializer, which reads it back
// CHECK-NEXT: eval_cycle_members.k:10:6: error [SC196E]: the value of 'eval R' depends on itself through 'P'; an eval binding cannot be computed from its own value
// CHECK-NEXT: eval_cycle_members.k:10:15: note [SC196N]: its initializer, which reads it back
// CHECK-NEXT: eval_cycle_members.k:16:6: error [SC196E]: the value of 'eval U' depends on itself through 'g'; an eval binding cannot be computed from its own value
// CHECK-NEXT: eval_cycle_members.k:16:15: note [SC196N]: its initializer, which reads it back
// CHECK-NOT: error
