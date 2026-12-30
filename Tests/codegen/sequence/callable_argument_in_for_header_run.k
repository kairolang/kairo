// A temporary handed to a `fn` value or a closure in the header of a `for` loop
// lives as long as the loop reads what the call left: a slice of it, addresses
// in a list, a generator that keeps it. One the result cannot point into ends
// with the call.

import std::io::println

var ended: i32 = 0

class D {
    var b: [i32; 4]
    var n: i32

    fn D(self, n: i32) {
        self.n = n
        self.b = [n, n, n, n]
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        self.b  = other.b
        other.n = 0
    }

    fn op finally(self) {
        self.b[0] = -100
        self.b[1] = -100
        if self.n > 0 {
            ended += 1
        }
    }

    pub fn at(const self) -> *const i32 {
        return &self.b[0]
    }
}

/// The field of the nested class has the type of the class around it.
class <T> Outer {
    pub class Inner {
        pub var v: T

        fn Inner(self, v: T) {
            self.v = v
        }
    }

    pub var z: i32 = 0

    fn Outer(self) { }

    pub fn made(const self, v: T) -> Inner {
        return Inner(v)
    }
}

fn view(const d: D) -> [const i32;] {
    return d.b
}

fn list(const d: D) -> [*const i32] {
    return [d.at(), d.at()]
}

fn each(const d: D) -> yield i32 {
    yield d.b[0]
    yield d.b[1]
}

fn inner(const d: D) -> Outer<*const i32>::Inner {
    return Outer<*const i32>().made(d.at())
}

fn size(d: D) -> i32 {
    return d.n
}

@no_inline fn n(x: i32) -> i32 {
    return x
}

fn read(p: *const i32, k: i32) -> i32 {
    return *p + k
}

struct Holder {
    var f: fn(D) -> [const i32;] = view
}

fn end(const tag: string, v: i32) {
    println(f"{tag}: {v}, ended {ended}")
    ended = 0
}

fn main() -> i32 {
    var s                        = 0
    var f: fn(D) -> [const i32;] = view
    for v in f(D(3)) {
        s += v
    }

    end("slice", s)
    s = 0
    for v in f(D(3))[0..2] {
        s += v
    }

    end("part of it", s)
    s = 0
    var h = Holder { }
    for v in h.f(D(3)) {
        s += v
    }

    end("field", s)
    s = 0
    var c = fn (const d: D) -> [const i32;] {
        return d.b
    }

    for v in c(D(3)) {
        s += v
    }

    end("closure", s)
    s = 0
    for v in (if n(1) == 1 => f(D(3)) else => f(D(4))) {
        s += v
    }

    end("arm", s)
    s = 0
    var l = list
    for v in l(D(3)) {
        s += *v
    }

    end("list", s)
    s = 0
    var g = each
    for v in g(D(3)) {
        s += v
    }

    end("generator", s)
    s = 0
    var z: fn(D) -> i32 = size
    for i in 0..z(D(3)) {
        s += ended
    }

    end("number", s)
    var i = inner
    end("nested", read(i(D(3)).v, n(1)))
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      slice: 12, ended 1
// CHECK-NEXT: part of it: 6, ended 1
// CHECK-NEXT: field: 12, ended 1
// CHECK-NEXT: closure: 12, ended 1
// CHECK-NEXT: arm: 12, ended 1
// CHECK-NEXT: list: 6, ended 1
// CHECK-NEXT: generator: 6, ended 1
// CHECK-NEXT: number: 3, ended 1
// CHECK-NEXT: nested: 4, ended 0
