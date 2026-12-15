// Constructors and virtual methods with `void` parameters: the argument is
// evaluated once, in order; a base initializer passes the `void` parameter on;
// a constructor with a const field, one with defaults, one that moves an
// argument, and constructors whose twins would collide with another
// constructor build the object they are written to; a virtual call reaches
// the override's body, a qualified one the base's.

// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe
// RUN: %t.o2.exe | %FileCheck %s --match-full-lines

import std::io::*

var trace: i32 = 0

fn effect() -> void {
    trace = trace * 10 + 1
}

fn step(d: i32) -> i32 {
    trace = trace * 10 + d
    return d
}

struct Marker { }

class Tok {
    pub var n: i32

    fn Tok(self, n: i32) {
        self.n = n
    }

    @move fn Tok(self, other: Self) {
        self.n = other.n
    }
}

class Base {
    pub var b: i32

    fn Base(self, a: void, b: i32) {
        var u = a
        self.b = b
    }

    virtual fn get(const self, a: void, x: i32) -> i32 {
        return self.b + x
    }

    virtual fn twice(const self, a: void, x: i32) -> i32 {
        return self.get(a, x) * 2
    }
}

class Derived derives Base {
    pub var d: i32 = 5

    fn Derived(self, b: i32, a: void, d: i32) {
        Base::Base(self, a, b)
        self.d = d
    }

    override fn get(const self, a: void, x: i32) -> i32 {
        return self.d * 100 + Base::get(self, a, x)
    }
}

class Fixed {
    pub const n: i32
    pub var   m: i32

    fn Fixed(self, a: void, x: i32, y: i32) {
        var u = a
        if x < 0 {
            self.n = 0
        } else {
            self.n = x
        }

        var w = a
        self.m = self.n + y
    }
}

class Over {
    pub var tag: i32

    fn Over(self) {
        self.tag = 1
    }

    fn Over(self, a: void) {
        self.tag = 2
    }

    fn Over(self, x: i32) {
        self.tag = 3
    }

    fn Over(self, a: void, x: i32) {
        self.tag = 4
    }

    fn Over(self, x: i32, a: void, y: i32) {
        self.tag = 5
    }

    fn Over(self, a: void, x: i32, y: i32, z: i32 = 6) {
        self.tag = z
    }
}

class Own {
    pub var t: Tok

    fn Own(self, a: void, t: Tok, k: i32) {
        self.t = Tok(t.n + k)
    }
}

struct Pair {
    var x: i32
    var y: i32

    fn Pair(self, a: void, x: i32) {
        self.x = x
        self.y = x * 2
    }
}

fn main() -> i32 {
    var b = Base(effect(), step(2))
    println(f"{b.get(effect(), step(3))} {trace}")
    trace = 0
    var d = Derived(step(4), Marker {}, step(6))
    println(f"{d.b} {d.d} {trace}")
    var p: *Base = &d
    println(f"{p->get((), 1)} {p->twice((), 1)}")
    var f = Fixed((), 7, 1)
    var g = Fixed((), -7, 1)
    println(f"{f.n} {f.m} {g.n} {g.m}")
    println(
        f"{Over().tag} {Over(()).tag} {Over(1).tag} {Over((), 1).tag} {Over(1, (), 2).tag} {Over((), 1, 2).tag}",
    )

    var t = Tok(8)
    println(f"{Own((), t, 1).t.n}")
    var q = Pair((), 4)
    var r = Pair { x: 1, y: 3 }
    println(f"{q.x} {q.y} {r.x} {r.y}")
    return 0
}

// CHECK: 5 1213
// CHECK-NEXT: 4 6 46
// CHECK-NEXT: 605 1210
// CHECK-NEXT: 7 8 0 1
// CHECK-NEXT: 1 2 3 4 5 6
// CHECK-NEXT: 9
// CHECK-NEXT: 4 8 1 3
