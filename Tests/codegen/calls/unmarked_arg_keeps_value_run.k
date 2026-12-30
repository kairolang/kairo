// An `@inout` overload runs only for a marked argument, `f(&r)`. An unmarked
// `f(r)` runs the `const` or by-value one and leaves r as it was, whatever the
// call is: a function, a method, a method beside its base's, an extension's,
// an operator, a constructor, a generic, one with a default or a named
// argument, and whatever the argument is.
import std::io::println

class R {
    pub var a: i64 = 1
    pub var b: i64 = 0
    pub var c: i64 = 0

    fn R(self) { }
}

fn free(@inout x: R) -> i32 {
    x.a = 7
    return 2
}

fn free(const x: R) -> i32 {
    return 1
}

fn dflt(@inout x: R, k: i32 = 0) -> i32 {
    x.a = 7
    return 2 + k
}

fn dflt(const x: R) -> i32 {
    return 1
}

fn arr(@inout x: [i32; 3]) -> i32 {
    x[0] = 7
    return 2
}

fn arr(const x: [i32; 3]) -> i32 {
    return 1
}

fn opt(@inout x: R?) -> i32 {
    x = null
    return 2
}

fn opt(const x: R?) -> i32 {
    return 1
}

fn <T> gen(@inout x: T, k: i32) -> i32 {
    return 2
}

fn <T> gen(const x: T, k: i32) -> i32 {
    return 1
}

fn <T> mixed(@inout x: T) -> i32 {
    return 2
}

fn mixed(const x: R) -> i32 {
    return 1
}

class Base {
    pub var v: i32 = 0

    fn Base(self) { }

    pub fn m(const self, const x: R) -> i32 {
        return 1
    }

    pub fn n(const self, @inout x: R) -> i32 {
        x.a = 7
        return 2
    }
}

class Derived derives Base {
    pub var w: i32 = 0

    fn Derived(self) { }

    pub fn m(const self, @inout x: R) -> i32 {
        x.a = 7
        return 2
    }

    pub fn n(const self, const x: R) -> i32 {
        return 1
    }
}

class Num {
    pub var v: i32 = 0

    fn Num(self) { }

    fn Num(self, const o: R) {
        self.v = 1
    }

    fn Num(self, @inout o: R) {
        o.a    = 7
        self.v = 2
    }

    fn op +(const self, const o: R) -> i32 {
        return 1
    }

    fn op +(const self, @inout o: R) -> i32 {
        o.a = 7
        return 2
    }

    fn op ()(const self, const o: R) -> i32 {
        return 1
    }

    fn op ()(const self, @inout o: R) -> i32 {
        o.a = 7
        return 2
    }
}

extend Num {
    pub fn ext(const self, @inout x: R) -> i32 {
        x.a = 7
        return 2
    }

    pub fn ext(const self, const x: R) -> i32 {
        return 1
    }
}

class <T> Box {
    pub var v: i32 = 0

    fn Box(self) { }

    pub fn m(const self, @inout x: T) -> i32 {
        return 2
    }

    pub fn m(const self, const x: T) -> i32 {
        return 1
    }

    pub fn inner(const self, @inout x: T) -> i32 {
        return self.m(x)
    }
}

fn main() -> i32 {
    var r = R()
    println(f"function {free(r)} {r.a}")
    println(f"default {dflt(r)} {r.a}")
    println(f"named {free(x: r)} {r.a}")

    var d  = Derived()
    var *p = &d
    println(f"method {d.m(r)} {p->m(r)} {d.n(r)} {r.a}")

    var n = Num()
    var s = Num(r)
    println(f"operator {n + r} {n(r)} {r.a}")
    println(f"constructor {s.v} {r.a}")
    println(f"extension {n.ext(r)} {r.a}")

    var b = Box<R>()
    println(f"generic {gen(r, 0)} {mixed(r)} {b.m(r)} {b.inner(&r)}")

    var a: [i32; 3] = [1, 2, 3]
    println(f"array {arr(a)} {a[0]}")

    var o: R? = R()
    println(f"nullable {opt(o)} {o != null}")

    var v: [R] = [R()]
    var *q     = &r
    println(f"place {free(v[0])} {free(*q)} {v[0].a} {r.a}")

    println(f"marked {free(&r)} {r.a}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe %t.O2.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// RUN: %kairo %s -O2 -o %t.O2.exe
// RUN: %t.O2.exe > %t.O2.out
// RUN: %FileCheck %s --match-full-lines < %t.O2.out
// CHECK:      function 1 1
// CHECK-NEXT: default 1 1
// CHECK-NEXT: named 1 1
// CHECK-NEXT: method 1 1 1 1
// CHECK-NEXT: operator 1 1 1
// CHECK-NEXT: constructor 1 1
// CHECK-NEXT: extension 1 1
// CHECK-NEXT: generic 1 1 1 1
// CHECK-NEXT: array 1 1
// CHECK-NEXT: nullable 1 true
// CHECK-NEXT: place 1 1 1 1
// CHECK-NEXT: marked 2 7
