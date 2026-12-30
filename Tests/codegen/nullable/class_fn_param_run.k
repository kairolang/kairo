// A parameter `T?` whose `T` the class's own arguments make a `fn` takes a
// function's name and a closure with no capture, as a parameter written
// `(fn(..) -> ..)?` does: in a method, a constructor, a base constructor, a
// static, an extension's method, `op ()` and a method the class inherits. So
// does a `T` that is itself a nullable `fn`, and a struct's field.

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s

import std::io::println

type F = fn(i32) -> i32

fn twice(x: i32) -> i32 {
    return x * 2
}

fn at(f: F?, x: i32) -> i32 {
    if f? {
        return f(x)
    }

    return -1
}

class <T> Slot {
    pub var v: T? = null

    fn Slot(self) { }

    fn Slot(self, v: T?) {
        self.v = v
    }

    fn set(self, v: T?) {
        self.v = v
    }

    fn late(self, a: i32, v: T?, b: i32 = 1) -> i32 {
        self.v = v
        return a * 10 + b
    }

    fn <U> with(self, u: U, v: T?) -> U {
        self.v = v
        return u
    }

    fn op () (self, v: T?) {
        self.v = v
    }

    static fn there(v: T?) -> bool {
        return v?
    }
}

extend <T> Slot<T> {
    fn put(self, v: T?) {
        self.v = v
    }
}

class Named derives Slot<F> {
    fn Named(self) {
        Slot<F>::Slot(self, twice)
    }

    fn clear(self) {
        Slot<F>::set(self, null)
    }

    fn again(self) {
        Slot<F>::set(self, twice)
    }
}

class <U> Child derives Slot<U> {
    fn Child(self) {
        Slot<U>::Slot(self)
    }
}

class <T> Box {
    pub var v: T

    fn Box(self, v: T) {
        self.v = v
    }
}

struct <T> Pair {
    var v: T?
    var n: i32
}

struct Outer {
    var s: Slot<F> = Slot<F>()
}

fn <U> fill(x: U) -> U {
    var s = Slot<fn(U) -> U>()
    s.set(fn (y: U) -> U { return y })
    if s.v? {
        return (s.v)(x)
    }

    return x
}

fn main() -> i32 {
    var s = Slot<F>()
    s.set(twice)
    // CHECK: method 8
    println(f"method {at(s.v, 4)}")
    s.set(fn (x: i32) -> i32 { return x + 3 })
    // CHECK: closure 7
    println(f"closure {at(s.v, 4)}")
    // CHECK: default 21 8
    println(f"default {s.late(2, twice)} {at(s.v, 4)}")
    s.set(null)
    // CHECK: named 25 8
    println(f"named {s.late(b: 5, v: twice, a: 2)} {at(s.v, 4)}")
    s.set(null)
    // CHECK: generic 9 8
    println(f"generic {s.with<i32>(9, twice)} {at(s.v, 4)}")
    s.set(null)
    s(twice)
    // CHECK: call 8
    println(f"call {at(s.v, 4)}")
    s.set(null)
    s.put(twice)
    // CHECK: extension 8
    println(f"extension {at(s.v, 4)}")
    // CHECK: ctor 8
    println(f"ctor {at(Slot<F>(twice).v, 4)}")
    // CHECK: static true
    println(f"static {Slot<F>::there(twice)}")

    var n = Named()
    // CHECK: base 8
    println(f"base {at(n.v, 4)}")
    n.clear()
    n.again()
    // CHECK: by name 8
    println(f"by name {at(n.v, 4)}")
    n.clear()
    n.set(twice)
    // CHECK: inherited 8
    println(f"inherited {at(n.v, 4)}")

    var c = Child<F>()
    c.set(twice)
    // CHECK: through 8
    println(f"through {at(c.v, 4)}")

    var o  = Outer {}
    var *p = &o
    p->s.set(twice)
    // CHECK: field 8
    println(f"field {at(o.s.v, 4)}")

    // CHECK: whole 8
    println(f"whole {at(Box<F?>(twice).v, 4)}")
    // CHECK: literal 8
    println(f"literal {at(Pair<F> { v: twice, n: 1 }.v, 4)}")
    // CHECK: body 6
    println(f"body {fill<i32>(6)}")

    var r = Slot<unsafe fn(i32) -> i32>()
    r.set(twice)
    // CHECK: raw true
    println(f"raw {r.v?}")
    return 0
}
