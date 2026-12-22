// A dropped result warns only for @must_use. The const and pure attributes
// the compiler spells on its functions, inferred or written, never warn at a
// call that drops the result; a C function keeps what its header says.

ffi "c" import "keeps_warning.h"

struct S { var n: i32 }

extend S {
    fn m(self) -> i32 { return self.n }
    fn op +(self, o: i32) -> i32 { return self.n + o }
    @must_use
    fn kept(self) -> i32 { return self.n }
}

class C {
    var n: i32 = 1
    fn own(self) -> i32 { return self.n }
    fn op -(self, o: i32) -> i32 { return self.n - o }
    fn op [](self, i: i32) -> i32 { return self.n + i }
    static fn st(x: i32) -> i32 { return x * 2 }
}

fn plain(x: i32) -> i32 { return x + 1 }

@pure
fn marked(x: i32) -> i32 { return x + 2 }

@pure
fn <T> generic(x: T) -> i32 { return 1 }

@must_use
@pure
fn needed(x: i32) -> i32 { return x + 3 }

fn main() -> i32 {
    var x = S { n: 1 }
    var c = C {}
    x.m()
    x + 1
    c.own()
    c - 1
    c[1]
    C::st(3)
    plain(2)
    (plain(2))
    marked(2)
    generic(3)
    generic<i32>(4)
    if x.n > 0 { plain(1) }
    match x.n { case 1 { plain(1) } case _ { marked(2) } }
    var v = x.n > 0
    if (v) => (plain(1)) else => marked(2)
    var w = fn () -> i32 { plain(1); return 1 }
    w()
    var total = 0
    for var i: i32 = 0; i < 3; plain(i) {
        i += 1
        total += i
    }

    needed(1)
    x.kept()
    c_pure(1)
    c_warns(1)
    return total - 6
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs/dropped_call -o %t.exe > %t.log 2>&1 || { cat %t.log; false; }
// RUN: %FileCheck %s --implicit-check-not="warning [" < %t.log
// RUN: %t.exe
// CHECK: dropped_pure_call.k:62:5: warning [SC268W]: the result of 'needed' is dropped
// CHECK: dropped_pure_call.k:63:5: warning [SC268W]: the result of 'kept' is dropped
// CHECK: dropped_pure_call.k:64:{{[0-9]+}}: warning [C1119W]: ignoring return value of function declared with pure attribute
// CHECK: dropped_pure_call.k:65:{{[0-9]+}}: warning [C1117W]
