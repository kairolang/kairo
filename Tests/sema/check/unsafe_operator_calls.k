// An unsafe operator is reached only by the explicit call form: `unsafe
// a.op+(b)`, or `a.op+(b)` inside an unsafe block. Operator syntax never
// calls it, in any scope. The declaration warns about that.

struct V { var x: i32 }

extend V {
    fn op +(self, o: V) unsafe -> V { return V { x: self.x + o.x } }
}

fn main() -> i32 {
    var a = V { x: 1 }
    var b = unsafe a.op+(a)
    unsafe { var c = a.op+(a) }
    var d = a.op+(a)
    var e = a + a
    unsafe { var f = a + a }
    var g = unsafe (a + a)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
//
// CHECK: unsafe_operator_calls.k:8:5: warning [SC001W]: an unsafe operator is not called by operator syntax, not even in an unsafe block or 'unsafe (a + b)': call it as 'unsafe a.op+(b)', or 'a.op+(b)' inside an unsafe block
// CHECK: unsafe_operator_calls.k:15:13: error [SC001E]: 'op +' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_operator_calls.k":{15:13-15:13}:"unsafe "
// CHECK-NEXT: unsafe_operator_calls.k:8:5: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_operator_calls.k:16:13: error [SC001E]: 'op +' is declared 'unsafe': operator syntax never calls it, not even in unsafe scope; call it as 'unsafe x.op+(...)'
// CHECK-NEXT: unsafe_operator_calls.k:8:5: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_operator_calls.k:17:22: error [SC001E]: 'op +' is declared 'unsafe': operator syntax never calls it, not even in unsafe scope; call it as 'unsafe x.op+(...)'
// CHECK-NEXT: unsafe_operator_calls.k:8:5: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_operator_calls.k:18:21: error [SC001E]: 'op +' is declared 'unsafe': operator syntax never calls it, not even in unsafe scope; call it as 'unsafe x.op+(...)'
// CHECK-NEXT: unsafe_operator_calls.k:8:5: note [SC001N]: declared 'unsafe' here
