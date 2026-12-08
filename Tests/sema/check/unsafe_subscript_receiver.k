// A subscript that is a method's receiver is typed with the place form of a
// split subscript, and settles on the read form when the method takes
// `const self`. On the unsafe axis that is one choice: `(unsafe v[i]).m()`
// takes the unsafe form both times, and so does a member written through
// `(unsafe v[i]).f`. A bare receiver in unsafe scope, with a safe and an
// unsafe form to choose from, is warned once, and the fix-it puts the
// prefix inside parentheses: `unsafe v[i].m()` would prefix `m`.

struct Cell { var n: i32 }

extend Cell {
    fn inc(self) { self.n += 1 }
    fn get(const self) -> i32 { return self.n }
}

class Cells {
    pub var c: [Cell; 2] = [Cell { n: 1 }, Cell { n: 2 }]
    fn op [] (const self, i: usize) -> *const Cell { return &self.c[i] }
    fn op []= (self, i: usize) -> *Cell { return &self.c[i] }
    fn op [] (const self, i: usize) unsafe -> *const Cell { return &self.c[i] }
    fn op []= (self, i: usize) unsafe -> *Cell { return &self.c[i] }
}

fn main() -> i32 {
    var cs = Cells()
    (unsafe cs[1]).inc()
    var a = (unsafe cs[1]).get()
    (unsafe cs[0]).n = 10
    var b = (unsafe cs[0]).n
    cs[1].inc()
    var c = cs[1].get()
    unsafe {
        cs[1].inc()
        var d = cs[1].get()
        cs[0].n = 3
    }

    return a + b + c
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
//
// CHECK: unsafe_subscript_receiver.k:33:9: warning [SC001W]: 'op []' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_receiver.k":{33:9-33:9}:"(unsafe "
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_receiver.k":{33:14-33:14}:")"
// CHECK-NEXT: unsafe_subscript_receiver.k:21:5: note [SC001N]: the unsafe overload is declared here
// CHECK: unsafe_subscript_receiver.k:34:17: warning [SC001W]: 'op []' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_receiver.k":{34:17-34:17}:"(unsafe "
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_receiver.k":{34:22-34:22}:")"
// CHECK-NEXT: unsafe_subscript_receiver.k:21:5: note [SC001N]: the unsafe overload is declared here
// CHECK: unsafe_subscript_receiver.k:35:9: warning [SC001W]: 'op []=' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_receiver.k":{35:9-35:9}:"(unsafe "
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_receiver.k":{35:14-35:14}:")"
// CHECK-NEXT: unsafe_subscript_receiver.k:21:5: note [SC001N]: the unsafe overload is declared here
