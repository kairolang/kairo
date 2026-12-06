// The calls `unsafe` on a function allows. `unsafe f(x)` selects the unsafe
// overload, and falls back to the safe ones when f has none. A bare call
// selects the safe overload when there is one. In unsafe scope (an
// `unsafe { }` block, `unsafe (e)`, an unsafe fn's body) a bare call may
// reach a function whose only overload is unsafe. None of it is diagnosed,
// and which overload ran is printed.

import std::io::println

fn say(x: i32) unsafe -> i32 { println(f"say {x}"); return x }
fn foo() unsafe -> i32 { println("foo"); return 1 }
fn bar(x: i64) -> i32 { println("bar safe"); return 2 }
fn bar(x: i32) unsafe -> i32 { println("bar unsafe"); return 3 }
fn plain(x: i32) -> i32 { println("plain"); return x }

class M {
    pub var v: i32 = 7
    fn get(self) unsafe -> i32 { println("get"); return self.v }
}

class U {
    pub var v: i32 = 0
    fn U(self, v: i32) unsafe { println("U"); self.v = v }
}

fn mk() -> M { return M() }

class Pin {
    pub var v: i32 = 0
    fn Pin(self) { }
    fn Pin(self, v: i32) { self.v = v }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

struct PinS { var v: i32; var p: Pin }

fn helper() unsafe -> i32 { return foo() }

fn main() -> i32 {
    var a = unsafe say(2)
    var p = PinS { p: Pin(1), v: unsafe say(3) }
    var b = unsafe foo()
    var c = bar(1)
    var d = unsafe bar(1)
    var e = unsafe plain(4)
    var m = M()
    var g = unsafe m.get()
    var h = unsafe mk().get()
    var u = unsafe U(5)
    var k = 0
    unsafe {
        k = foo()
    }

    var q = unsafe (foo())
    var r = unsafe helper()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG-NOT: {{.}}
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: say 2
// CHECK-NEXT: say 3
// CHECK-NEXT: foo
// CHECK-NEXT: bar safe
// CHECK-NEXT: bar unsafe
// CHECK-NEXT: plain
// CHECK-NEXT: get
// CHECK-NEXT: get
// CHECK-NEXT: U
// CHECK-NEXT: foo
// CHECK-NEXT: foo
// CHECK-NEXT: foo
