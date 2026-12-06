// In unsafe scope a bare call may reach an unsafe-only function, but when a
// safe and an unsafe overload both take the arguments the choice must be
// written: the bare call selects the safe one and is warned, with
// `unsafe bar(1)` as the fix-it. `unsafe bar(1)` itself is not warned.
// The scopes: an unsafe fn's body, an `unsafe { }` block, `unsafe (e)`.

fn bar(x: i64) -> i32 { return 2 }
fn bar(x: i32) unsafe -> i32 { return 3 }

fn body() unsafe -> i32 { return bar(1) }

fn main() -> i32 {
    var k = 0
    unsafe {
        k = bar(1)
    }

    var q = unsafe (bar(1))
    var r = unsafe bar(1)
    var s = unsafe body()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
//
// CHECK: unsafe_call_both_overloads_in_scope.k:10:34: warning [SC001W]: 'bar' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_both_overloads_in_scope.k":{10:34-10:34}:"unsafe "
// CHECK-NEXT: unsafe_call_both_overloads_in_scope.k:8:1: note [SC001N]: the unsafe overload is declared here
// CHECK: unsafe_call_both_overloads_in_scope.k:15:13: warning [SC001W]: 'bar' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_both_overloads_in_scope.k":{15:13-15:13}:"unsafe "
// CHECK-NEXT: unsafe_call_both_overloads_in_scope.k:8:1: note [SC001N]: the unsafe overload is declared here
// CHECK: unsafe_call_both_overloads_in_scope.k:18:21: warning [SC001W]: 'bar' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_both_overloads_in_scope.k":{18:21-18:21}:"unsafe "
// CHECK-NEXT: unsafe_call_both_overloads_in_scope.k:8:1: note [SC001N]: the unsafe overload is declared here
