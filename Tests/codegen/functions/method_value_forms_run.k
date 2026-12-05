// A method is no value by itself; what stands in for it does compile and
// run: a closure that calls the method (const and mutating) passed to a
// higher-order function, a static method as a `fn` value, and a generic
// function whose instance the parameter's `fn` type deduces.

import std::io

class Sq {
    var w: f64
    fn area(const self) -> f64 {
        return self.w * self.w
    }

    fn grow(self) -> void {
        self.w += 1.0
    }

    static fn unit() -> f64 {
        return 1.0
    }
}

fn <T> pick(a: T, b: T) -> T {
    return b
}

fn apply(f: fn (*Sq) -> f64, p: *Sq) -> f64 {
    return f(p)
}

fn each(f: fn (*Sq) -> void, p: *Sq) {
    f(p)
}

fn take_unit(f: fn () -> f64) -> f64 {
    return f()
}

fn take_pick(f: fn (i32, i32) -> i32) -> i32 {
    return f(1, 2)
}

fn main() -> i32 {
    var s    = Sq { w: 2.0 }
    var area = fn (p: *Sq) -> f64 { return p->area() }
    var grow = fn (p: *Sq) { p->grow() }
    each(grow, &s)
    var a = apply(area, &s)
    var u = take_unit(Sq::unit)
    var k = Sq::unit
    var p = take_pick(pick)
    io::println(f"{a} {u} {k()} {p}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: 9 1 1 2
