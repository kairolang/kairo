// `unsafe` on a function is an overload axis of its own. A function whose
// only overload is unsafe is called as `unsafe say(2)`; a bare call to it
// outside unsafe scope is an error, wherever the call sits, with the prefix
// as the fix-it and a note at the declaration. Free functions, methods and
// constructors alike.

fn say(x: i32) unsafe -> i32 { return x }
struct S { var v: i32 }
struct T { var a: i32; var b: i32 }
class C { pub var v: i32 = 0; fn C(self, v: i32) { self.v = v } }
class M { pub var v: i32 = 0; fn get(self) unsafe -> i32 { return self.v } }
class U { pub var v: i32 = 0; fn U(self, v: i32) unsafe { self.v = v } }
fn take(x: i32) -> i32 { return x }

class Pin {
    pub var v: i32 = 0
    fn Pin(self) { }
    fn Pin(self, v: i32) { self.v = v }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

struct PinS { var v: i32; var p: Pin }

fn main() -> i32 {
    var a = say(1)
    var s = S { v: say(2) }
    var t = T { b: say(3), a: 0 }
    var c = C(say(4))
    var d = take(say(5))
    var e = [say(6)]
    var f = (say(7), 0)
    say(8)
    var m = M()
    var g = m.get()
    var u = U(9)
    var p = PinS { p: Pin(1), v: say(10) }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
//
// CHECK: unsafe_call_needs_prefix.k:26:13: error [SC001E]: 'say' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_needs_prefix.k":{26:13-26:13}:"unsafe "
// CHECK-NEXT: unsafe_call_needs_prefix.k:7:1: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_call_needs_prefix.k:27:20: error [SC001E]: 'say' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_needs_prefix.k":{27:20-27:20}:"unsafe "
// CHECK-NEXT: unsafe_call_needs_prefix.k:7:1: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_call_needs_prefix.k:28:20: error [SC001E]: 'say' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_needs_prefix.k":{28:20-28:20}:"unsafe "
// CHECK-NEXT: unsafe_call_needs_prefix.k:7:1: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_call_needs_prefix.k:29:15: error [SC001E]: 'say' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_needs_prefix.k":{29:15-29:15}:"unsafe "
// CHECK-NEXT: unsafe_call_needs_prefix.k:7:1: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_call_needs_prefix.k:30:18: error [SC001E]: 'say' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_needs_prefix.k":{30:18-30:18}:"unsafe "
// CHECK-NEXT: unsafe_call_needs_prefix.k:7:1: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_call_needs_prefix.k:31:14: error [SC001E]: 'say' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_needs_prefix.k":{31:14-31:14}:"unsafe "
// CHECK-NEXT: unsafe_call_needs_prefix.k:7:1: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_call_needs_prefix.k:32:14: error [SC001E]: 'say' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_needs_prefix.k":{32:14-32:14}:"unsafe "
// CHECK-NEXT: unsafe_call_needs_prefix.k:7:1: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_call_needs_prefix.k:33:5: error [SC001E]: 'say' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_needs_prefix.k":{33:5-33:5}:"unsafe "
// CHECK-NEXT: unsafe_call_needs_prefix.k:7:1: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_call_needs_prefix.k:35:13: error [SC001E]: 'get' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_needs_prefix.k":{35:13-35:13}:"unsafe "
// CHECK-NEXT: unsafe_call_needs_prefix.k:11:31: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_call_needs_prefix.k:36:13: error [SC001E]: 'U' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_needs_prefix.k":{36:13-36:13}:"unsafe "
// CHECK-NEXT: unsafe_call_needs_prefix.k:12:31: note [SC001N]: declared 'unsafe' here
// CHECK: unsafe_call_needs_prefix.k:37:34: error [SC001E]: 'say' is declared 'unsafe': the call must be prefixed with 'unsafe'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_call_needs_prefix.k":{37:34-37:34}:"unsafe "
// CHECK-NEXT: unsafe_call_needs_prefix.k:7:1: note [SC001N]: declared 'unsafe' here
