// Braces of a struct that declares a constructor run their values in order, as
// a plain struct's do: a field given a place has the value it had there, also
// when a value written behind it changes the place. So does one given an `if`, a
// `match` or a `??` that picks a place. A value moved from a local is moved
// there too, and its destructor runs once where a value behind it leaves the
// function and where none does.

import std::io::println

struct V { var k: i32 = 0 }
struct Plain { var a: i32 = 0; var b: i32 = 0 }
struct Num {
    var a: i32 = 0
    var b: i32 = 0
    fn Num(self, n: i32) { }
}

struct Wide {
    var a: i64  = 0
    var o: i32? = null
    var b: i32  = 0
    fn Wide(self, n: i32) { }
}

struct Obj {
    var v: V   = V { }
    var b: i32 = 0
    fn Obj(self, n: i32) { }
}

struct Arr {
    var a: [i32; 2] = [0, 0]
    var b: i32      = 0
    fn Arr(self, n: i32) { }
}

struct Ptr {
    var p: *i32
    var b: i32  = 0
    fn Ptr(self, p: *i32) {
        self.p = p
    }
}

struct <T> Gen {
    var a: T
    var b: i32 = 0
    fn Gen(self, a: T) {
        self.a = a
    }
}

struct Bad {
    fn op panic (const self) -> string {
        return "bad"
    }
}

class Res {
    pub var n: i32
    fn Res(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        println(f"drop {self.n}")
        self.n = -1
    }

    @move fn Res(self, other: Self) = default
}

class Put {
    pub var n: i32
    fn Put(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        println(f"put {self.n}")
    }

    @move fn Put(self, other: Self) {
        self.n  = other.n
        other.n = -1
    }
}

struct Box {
    var r: Res = Res(0)
    var b: i32 = 0
    fn Box(self, n: i32) { }
}

struct Bin {
    var r: Put = Put(0)
    var b: i32 = 0
    fn Bin(self, n: i32) { }
}

fn set(i: *i32) -> i32 {
    *i = 9
    return 1
}

fn fails(n: i32) panic(Bad) -> i32 {
    if n > 7 {
        panic Bad { }
    }

    return n
}

fn moved(n: i32) panic(Bad) -> i32 {
    var x = Res(n)
    var y = Box { r: x, b: fails(n) }
    println(f"box {y.r.n} {y.b}")
    return 1
}

fn put(n: i32) panic(Bad) -> i32 {
    var x = Put(n)
    var y = Bin { r: x, b: fails(n) }
    println(f"bin {y.r.n} {y.b}")
    return 1
}

fn returned(n: i32) -> i32 {
    var x = Res(n)
    var p = Put(n)
    var y = Box { r: x, b: ({ if n > 7 { return 0 } n }) }
    var z = Bin { r: p, b: ({ if n == 6 { return 0 } n }) }
    println(f"returned {y.r.n} {z.r.n}")
    return 1
}

fn picked(k: bool, n: i32) -> i32 {
    var x = Res(n)
    var z = Res(n + 1)
    var y = Box { r: (if (k) => x else => z), b: ({ if n > 7 { return 0 } n }) }
    println(f"picked {y.r.n} {y.b}")
    return 1
}

fn places() {
    var i: i32  = 4
    var j: i32  = 5
    var k       = true
    var o: i32? = null
    var a       = Num { a: (if (k) => i else => j), b: set(&i) }
    i = 4
    var b = Num { a: (if (!k) => j else if (k) => ((i)) else => j), b: set(&i) }
    i = 4
    var c = Num { a: ((i)), b: set(&i) }
    i = 4
    var d = Num { a: o ?? i, b: set(&i) }
    i = 4
    var e = Num { a: (match j { case 5 => i default => j }), b: set(&i) }
    println(f"{a.a} {b.a} {c.a} {d.a} {e.a}")
}

fn turn(p: **i32, to: *i32) -> i32 {
    *p = to
    return 1
}

fn <T impl Copyable> gen(t: T, other: T) -> T {
    var x = t
    var p = Gen<T> { a: x, b: ({ x = other; 1 }) }
    return p.a
}

fn main() -> i32 {
    var i: i32 = 4
    var o      = Plain { a: i, b: set(&i) }
    i = 4
    var n = Num { a: i, b: set(&i) }
    println(f"{o.a} {n.a} {i}")

    i = 4
    var w = Wide { a: i, o: i, b: set(&i) }
    println(f"{w.a} {unwrap!(w.o)}")

    var x = V { k: 4 }
    var v = Obj { v: x, b: set(&x.k) }
    println(f"{v.v.k} {x.k}")

    i = 4
    var a = Arr { a: [i, set(&i)], b: i }
    println(f"{a.a[0]} {a.a[1]} {a.b}")

    var j: i32 = 5
    i = 4
    var q: *i32 = &i
    var p       = Ptr { p: q, b: turn(&q, &j) }
    println(f"{*p.p} {*q}")
    println(f"{gen(4, 9)}")

    // written in another order, they run as written
    i = 4
    var r = Num { b: set(&i), a: i }
    println(f"{r.a}")
    places()
    println(f"{try moved(5) catch => 0}")
    println(f"{try moved(9) catch => 0}")
    println(f"{try put(5) catch => 0}")
    println(f"{try put(9) catch => 0}")
    println(f"{returned(5)}")
    println(f"{returned(6)}")
    println(f"{returned(9)}")
    println(f"{picked(true, 3)}")
    println(f"{picked(false, 10)}")
    return 0
}

// OUT:      4 4 9
// OUT-NEXT: 4 4
// OUT-NEXT: 4 9
// OUT-NEXT: 4 1 9
// OUT-NEXT: 4 5
// OUT-NEXT: 4
// OUT-NEXT: 9
// OUT-NEXT: 4 4 4 4 4
// OUT-NEXT: box 5 5
// OUT-NEXT: drop 5
// OUT-NEXT: 1
// OUT-NEXT: drop 9
// OUT-NEXT: 0
// OUT-NEXT: bin 5 5
// OUT-NEXT: put 5
// OUT-NEXT: 1
// OUT-NEXT: put 9
// OUT-NEXT: 0
// OUT-NEXT: returned 5 5
// OUT-NEXT: put 5
// OUT-NEXT: drop 5
// OUT-NEXT: 1
// OUT-NEXT: drop 6
// OUT-NEXT: put 6
// OUT-NEXT: 0
// OUT-NEXT: put 9
// OUT-NEXT: drop 9
// OUT-NEXT: 0
// OUT-NEXT: picked 3 3
// OUT-NEXT: drop 3
// OUT-NEXT: drop 4
// OUT-NEXT: 1
// OUT-NEXT: drop 11
// OUT-NEXT: drop 10
// OUT-NEXT: 0

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
