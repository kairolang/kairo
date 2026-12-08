// A subscript ranks on the unsafe axis as a call does. `unsafe v[i]`, the
// prefix written directly on the subscript, takes the unsafe `op []`, and
// `unsafe v[i] = x` / `unsafe v[i] += x` the unsafe `op []=` (or the unsafe
// `op []` that returns the place, where the type declares no `op []=`). A
// bare subscript never takes an unsafe form: with only unsafe forms it needs
// the prefix outside unsafe scope, and in unsafe scope with both it takes
// the safe one and is warned. A type with no unsafe form takes the prefix
// and runs the safe one. A split subscript (`op []` + `op []=`) declares an
// unsafe twin of each form, and no declaration is warned.
//
// The prefix makes a place only of a subscript it is written on: `unsafe k
// = 4` and `unsafe (s[0]) = 5` are not assignable.

class Pair {
    pub var a: [i32; 4] = [1, 2, 3, 4]
    fn op [] (self, i: usize) -> *i32 { return &self.a[i] }
    fn op [] (self, i: usize) unsafe -> *i32 { return &self.a[i] }
}

class Split {
    pub var a: [i32; 4] = [1, 2, 3, 4]
    fn op [] (const self, i: usize) -> *const i32 { return &self.a[i] }
    fn op []= (self, i: usize) -> *i32 { return &self.a[i] }
    fn op [] (const self, i: usize) unsafe -> *const i32 { return &self.a[i] }
    fn op []= (self, i: usize) unsafe -> *i32 { return &self.a[i] }
}

class Only {
    pub var a: [i32; 4] = [1, 2, 3, 4]
    fn op [] (const self, i: usize) unsafe -> *const i32 { return &self.a[i] }
    fn op []= (self, i: usize) unsafe -> *i32 { return &self.a[i] }
}

class Safe {
    pub var a: [i32; 4] = [1, 2, 3, 4]
    fn op [] (const self, i: usize) -> *const i32 { return &self.a[i] }
    fn op []= (self, i: usize) -> *i32 { return &self.a[i] }
}

fn main() -> i32 {
    var p = Pair()
    var s = Split()
    var o = Only()
    var f = Safe()
    var k = 0

    k = p[0]
    k = unsafe p[0]
    p[0] = 1
    unsafe p[0] = 1
    k = s[0]
    k = unsafe s[0]
    s[0] = 1
    unsafe s[0] = 1
    unsafe s[0] += 1
    k = unsafe f[0]
    unsafe f[0] = 1
    unsafe f[0] += 1

    k = o[1]
    o[1] = 2
    k = unsafe o[1]
    unsafe o[1] = 2
    var *q = unsafe o.op[](1)
    var *w = unsafe o.op []=(1)
    var *r = o.op[](1)

    unsafe {
        k = o[1]
        o[1] = 2
        k = s[2]
        s[2] = 3
        s[2]++
        k = unsafe s[2]
        unsafe s[2] = 3
    }

    k = unsafe (s[2])
    unsafe k = 4
    unsafe (s[0]) = 5
    return k + put()
}

// A diagnostic names the form the use takes: `op []=` for a store or an
// update, and for the setter form, here the only one and unsafe.
class Put {
    pub var a: [i32; 4] = [1, 2, 3, 4]
    fn op [] (const self, i: usize) -> i32 { return self.a[i] }
    fn op []= (self, i: usize, v: i32) unsafe { self.a[i] = v }
}

fn put() -> i32 {
    var t = Put()
    t[1] = 2
    unsafe t[1] = 2
    unsafe { t[2] = 3 }
    return t[1]
}

// A split subscript with a safe read form and an unsafe-only place form: a
// soft use (an address, a receiver) or a store through a setter lands on the
// unsafe form and is an error, with no fix-it: the use may be a mistake. A
// prefixed use is fine.
class Soft {
    pub var a: [i32; 4] = [1, 2, 3, 4]
    fn op [] (const self, i: usize) -> *const i32 { return &self.a[i] }
    fn op []= (self, i: usize) unsafe -> *i32 { return &self.a[i] }
}

struct Cnt { var n: i32 }

extend Cnt {
    fn inc(self) { self.n += 1 }
}

class SoftRecv {
    pub var c: [Cnt; 2] = [Cnt { n: 1 }, Cnt { n: 2 }]
    fn op [] (const self, i: usize) -> *const Cnt { return &self.c[i] }
    fn op []= (self, i: usize) unsafe -> *Cnt { return &self.c[i] }
}

fn soft() {
    var b = Soft()
    var *p = &b[0]
    var unsafe *q = unsafe &b[0]
    var r = SoftRecv()
    r[1].inc()
    (unsafe r[1]).inc()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
//
// CHECK: unsafe_subscript_selection.k:60:9: error [SC001E]: 'op []' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_selection.k":{60:9-60:9}:"unsafe "
// CHECK-NEXT: unsafe_subscript_selection.k:30:5: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_subscript_selection.k:61:5: error [SC001E]: 'op []=' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_selection.k":{61:5-61:5}:"unsafe "
// CHECK-NEXT: unsafe_subscript_selection.k:31:5: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_subscript_selection.k:66:14: error [SC001E]: 'op []' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_selection.k":{66:14-66:14}:"unsafe "
// CHECK-NEXT: unsafe_subscript_selection.k:30:5: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_subscript_selection.k:71:13: warning [SC001W]: 'op []' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_selection.k":{71:13-71:13}:"unsafe "
// CHECK-NEXT: unsafe_subscript_selection.k:24:5: note [SC001N]: the unsafe overload is declared here
// CHECK: unsafe_subscript_selection.k:72:9: warning [SC001W]: 'op []=' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_selection.k":{72:9-72:9}:"unsafe "
// CHECK-NEXT: unsafe_subscript_selection.k:25:5: note [SC001N]: the unsafe overload is declared here
// CHECK: unsafe_subscript_selection.k:73:9: warning [SC001W]: 'op []=' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_selection.k":{73:9-73:9}:"(unsafe "
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_selection.k":{73:13-73:13}:")"
// CHECK-NEXT: unsafe_subscript_selection.k:25:5: note [SC001N]: the unsafe overload is declared here
// CHECK: unsafe_subscript_selection.k:78:17: warning [SC001W]: 'op []' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// CHECK-NEXT: fix-it:"{{.*}}unsafe_subscript_selection.k":{78:17-78:17}:"unsafe "
// CHECK-NEXT: unsafe_subscript_selection.k:24:5: note [SC001N]: the unsafe overload is declared here
// CHECK: unsafe_subscript_selection.k:79:5: error [SC071E]: left side of assignment is not assignable
// CHECK: unsafe_subscript_selection.k:80:5: error [SC071E]: left side of assignment is not assignable
// CHECK: unsafe_subscript_selection.k:80:13: warning [SC001W]: 'op []' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one
// A store through a setter that only exists unsafe, with a safe read form: no fix-it.
// CHECK: unsafe_subscript_selection.k:94:5: error [SC001E]: 'op []=' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: unsafe_subscript_selection.k:89:5: note [SC001N]: declared 'unsafe' here
// A soft use (an address) landing on an unsafe-only place form: no fix-it.
// CHECK: unsafe_subscript_selection.k:124:15: error [SC001E]: 'op []=' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: unsafe_subscript_selection.k:107:5: note [SC001N]: declared 'unsafe' here
// A method receiver, the same: no fix-it.
// CHECK: unsafe_subscript_selection.k:127:5: error [SC001E]: 'op []' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: unsafe_subscript_selection.k:119:5: note [SC001N]: declared 'unsafe' here
