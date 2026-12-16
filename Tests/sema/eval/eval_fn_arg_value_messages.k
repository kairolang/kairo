eval fn three() -> usize = 3

class <eval N: usize> B {
    fn B(self) { }
}

fn take4(const b: B<4>) -> i32 { return 1 }
fn last4(const a: [i32; 4]) -> i32 { return a[3] }

fn main() -> i32 {
    var a: [i32; three()] = [1, 2, 3]
    return take4(B<three()>()) + last4(a)
}

// A type whose length or argument calls an eval fn is named by the value the
// fn gives, in messages too.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: eval_fn_arg_value_messages.k:12:12: error [SC063E]: no matching overload for call to 'take4'
// CHECK-NEXT: eval_fn_arg_value_messages.k:7:1: note [I900N]: candidate not viable: cannot convert argument of type 'B<3>' to parameter 'b' of type 'B<4>'
// CHECK: eval_fn_arg_value_messages.k:12:34: error [SC063E]: no matching overload for call to 'last4'
// CHECK-NEXT: eval_fn_arg_value_messages.k:8:1: note [I900N]: candidate not viable: cannot convert argument of type '[i32; 3]' to parameter 'a' of type '[i32; 4]'
