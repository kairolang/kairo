// `x?.cb(args)` where `cb` is a function-pointer field: on a null `x` the
// call does not run and its arguments are not evaluated; the result is the
// nullable of the call's. A `void` callee makes it a statement, and the
// field may sit behind further steps (`a?.b.cb(..)`).

var evals: i32 = 0
var calls: i32 = 0

fn twice(n: i32) -> i32 { return n * 2 }
fn note(n: i32) { calls += n }
fn arg(n: i32) -> i32 { evals += 1; return n }

class F {
    pub var cb: fn(i32) -> i32
    pub var say: fn(i32) -> void
    fn F(self) { self.cb = twice; self.say = note }
}

class Outer {
    pub var f: F
    fn Outer(self) { self.f = F() }
}

fn main() -> i32 {
    var f: F? = F()
    var g: F? = null
    var r? = f?.cb(arg(4))
    var s? = g?.cb(arg(5))
    if (r ?? 0) != 8 { return 1 }
    if s != null { return 2 }
    if evals != 1 { return 3 }

    f?.say(3)
    g?.say(arg(100))
    if calls != 3 || evals != 1 { return 4 }

    var o: Outer? = Outer()
    var n: Outer? = null
    var t? = o?.f.cb(7)
    var u? = n?.f.cb(7)
    if (t ?? 0) != 14 || u != null { return 5 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.e
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.e
// RUN: %t.o2.exe
