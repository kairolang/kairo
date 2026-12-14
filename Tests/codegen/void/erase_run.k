// Functions with `void` parameters, erased from the backend signature, keep
// every call form working: arguments are evaluated once, left to right; a
// zero-sized value (`Marker`) is accepted for a `void` parameter and
// evaluated; the function as a `fn` value and through a generic instance
// calls the same body; methods, static methods, recursion, a default after
// the `void` parameter, a `@no_inline` function, a closure capturing the
// parameter, a move-only argument, and a parameter that cannot be passed on
// at all (that function keeps its `void` parameter).

// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe
// RUN: %t.o2.exe | %FileCheck %s --match-full-lines

import std::io::*

var trace: i32 = 0

fn step(d: i32) -> i32 {
    trace = trace * 10 + d
    return d
}

fn effect() -> void {
    trace = trace * 10 + 1
}

struct Marker { }

fn mark() -> Marker {
    trace = trace * 10 + 9
    return Marker {}
}

class Tok {
    pub var n: i32

    fn Tok(self, n: i32) {
        self.n = n
    }

    @move fn Tok(self, other: Self) {
        self.n = other.n
    }
}

class Pin {
    pub var n: i32

    fn Pin(self, n: i32) {
        self.n = n
    }

    @copy fn Pin(self, const other: Self) = delete
}

fn take(a: void, x: i32, b: void, y: i32) -> i32 {
    var u = a
    return x * 10 + y
}

fn eat(a: void, t: Tok) -> i32 {
    return t.n
}

fn pinned(a: void, p: Pin) -> i32 {
    return p.n
}

fn count(a: void, n: i32) -> i32 {
    if n == 0 {
        return 0
    }

    return 1 + count(a, n - 1)
}

fn dflt(x: i32, a: void, y: i32 = 7) -> i32 {
    return x + y
}

@no_inline
fn cold(a: void, x: i32) -> i32 {
    return x + 1
}

fn hold(a: void, x: i32) -> i32 {
    var c = fn () |a, x| -> i32 { var w = a; return x * 3 }
    return c()
}

fn <T> twice(f: fn(void, T) -> i32, v: T) -> i32 {
    return f((), v) + f(Marker {}, v)
}

class Acc {
    pub var total: i32

    fn Acc(self, total: i32) {
        self.total = total
    }

    fn add(self, a: void, x: i32) -> void {
        self.total += x
    }

    static fn make(a: void, x: i32) -> Acc {
        return Acc(x)
    }
}

fn main() -> i32 {
    println(f"{take(effect(), step(2), effect(), step(3))} {trace}")
    trace = 0
    var m = Marker {}
    println(f"{take(m, step(4), mark(), step(5))} {trace}")
    trace = 0
    var g: fn(void, i32) -> i32 = cold
    println(f"{g(mark(), 5)} {g((), 6)} {trace}")
    println(f"{twice(count, 2)}")
    var t = Tok(8)
    println(f"{eat((), t)} {pinned((), Pin(2))}")
    println(f"{count(Marker {}, 4)} {dflt(1, ())} {dflt(1, (), 2)}")
    println(f"{hold((), 5)}")
    var acc = Acc::make((), 10)
    acc.add(effect(), 5)
    acc.add(Marker {}, 1)
    println(f"{acc.total}")
    return 0
}

// CHECK: 23 1213
// CHECK-NEXT: 45 495
// CHECK-NEXT: 6 7 9
// CHECK-NEXT: 4
// CHECK-NEXT: 8 2
// CHECK-NEXT: 4 8 3
// CHECK-NEXT: 15
// CHECK-NEXT: 16
