// A call whose only overload is unsafe, as the receiver of another call:
// `unsafe a.f().g()` would prefix `g`, so the fix-it parenthesizes the
// receiver, `(unsafe a.f()).g()`. The call written last in the chain takes
// the plain prefix.

class A {
    pub var v: i32 = 0
    fn f(self) unsafe -> A { return A() }
    fn g(self) -> i32 { return 1 }
    fn h(self) unsafe -> i32 { return 2 }
}

fn main() -> i32 {
    var a = A()
    var x = a.f().g()
    var y = a.h()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
//
// CHECK: unsafe_call_chain_receiver.k:15:13: error [SC001E]: 'f' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_chain_receiver.k":{15:13-15:13}:"(unsafe "
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_chain_receiver.k":{15:18-15:18}:")"
// CHECK-NEXT: unsafe_call_chain_receiver.k:8:5: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_call_chain_receiver.k:16:13: error [SC001E]: 'h' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_chain_receiver.k":{16:13-16:13}:"unsafe "
// CHECK-NEXT: unsafe_call_chain_receiver.k:10:5: note [SC001N]: declared 'unsafe' here
