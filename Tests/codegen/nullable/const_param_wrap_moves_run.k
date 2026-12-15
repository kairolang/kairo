// A `const x: T?` parameter given a `T` is a reference to a new `T?` the
// value goes into, so a move-only value moves there as it does into a
// by-value `x: T?`. A `T?` passed whole is borrowed.

import std::io

var made: i32 = 0
var gone: i32 = 0

/// Move-only, counts what is destroyed holding a value.
class Res {
    pub var id: i32
    fn Res(self, id: i32) {
        self.id = id
        made += 1
    }

    @move
    fn Res(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id != 0 {
            gone += 1
        }
    }
}

/// Copies, and says how often.
class Tally {
    pub var copies: i32
    fn Tally(self) {
        self.copies = 0
    }

    @copy
    fn Tally(self, const other: Self) {
        self.copies = other.copies + 1
    }
}

fn len(const v: string?) -> i32 {
    return if v? => v.size() as i32 else => -1
}

fn id_of(const r: Res?) -> i32 {
    return if r? => r.id else => -1
}

fn copies_of(const t: Tally?) -> i32 {
    return if t? => t.copies else => -1
}

var seq: i32 = 0

fn next() -> i32 {
    seq += 1
    return seq
}

fn between(a: i32, const v: string?, b: i32) -> i32 {
    return a * 100 + len(v) * 10 + b
}

fn second(const t: (string?, i32)) -> i32 {
    return t.1
}

class Sink {
    pub var total: i32
    fn Sink(self) {
        self.total = 0
    }

    fn Sink(self, const v: string?) {
        self.total = len(v)
    }

    fn add(self, const v: string?) {
        self.total += len(v)
    }

    fn op + (const self, const v: string?) -> i32 {
        return self.total + len(v)
    }

    fn op [] (const self, const v: string?) -> i32 {
        return len(v)
    }

    fn op []= (self, const k: i32, const v: string?) {
        self.total = k + len(v)
    }
}

class <T> Slot {
    pub var puts: i32
    fn Slot(self) {
        self.puts = 0
    }

    fn put(self, const v: T?) {
        if v? {
            self.puts += 1
        }
    }

    fn op [] (const self, const k: T) -> i32 {
        return 7
    }
}

fn <T> has(const v: T?) -> i32 {
    return if v? => 1 else => 0
}

fn <T> hand(a: T) -> i32 {
    return has<T>(a)
}

fn <T> keep(a: T) -> i32 {
    var s = Slot<T>()
    s.put(null)
    s.put(a)
    return s.puts
}

struct Named {
    var name: string
    var n:    i32
}

fn inner(s: string) -> i32 {
    return len(s)
}

fn strings() {
    var a: string = "abc"
    io::println(f"local {len(a)}")

    var b = Named { name: "four", n: 2 }
    io::println(f"field {len(b.name)} {b.n}")

    var c: string = "abcde"
    io::println(f"copy {len(c.copy())} {len(c.copy())} {c.size()}")

    var d: string? = "ab"
    io::println(f"whole {len(d)} {len(d)} {len(null)}")
    if d? {
        io::println(f"narrowed {len(d)} {d.size()}")
    }

    var e: string = "abcdef"
    io::println(f"param {inner(e)}")

    var g: string = "abc"
    io::println(f"order {between(next(), g, next())}")

    var h:     string? = "abcd"
    var dflt:  string  = "none"
    var picked         = len(h ?? dflt)
    io::println(f"coalesce {picked}")

    var i: string = "x"
    io::println(f"tuple {second((i, 4))}")

    var j: string = "again"
    var n         = len(j)
    j = "now"
    io::println(f"assigned {n} {j.size()}")
}

fn members() {
    var a: string = "abc"
    var b: string = "ab"
    var c: string = "a"
    var d: string = "abcd"
    var e: string = "abcde"
    var s         = Sink(a)
    s.add(b)
    io::println(f"method {s.total}")
    io::println(f"operator {s + c} {s[d]}")
    s[10] = e
    io::println(f"setter {s.total}")

    var k: string = "key"
    var q         = Slot<string?>()
    io::println(f"key {q[k]}")
}

fn generics() {
    var a: string = "abc"
    var b: string = "abc"
    var c: string = "abc"
    io::println(
        f"generic {has<string>(a)} {hand(b)} {keep(c)} {hand(4)} {keep(4)}",
    )
}

fn classes() {
    var r = Res(3)
    var n = id_of(r)
    io::println(f"moved {n} made {made} gone {gone}")
    var w: Res? = Res(5)
    io::println(f"lent {id_of(w)} {id_of(w)} made {made} gone {gone}")
}

fn main() -> i32 {
    strings()
    members()
    generics()
    classes()
    io::println(f"end made {made} gone {gone}")

    var t = Tally()
    io::println(f"copied {copies_of(t)} {copies_of(t)} {t.copies}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe | %FileCheck %s
// CHECK: local 3
// CHECK-NEXT: field 4 2
// CHECK-NEXT: copy 5 5 5
// CHECK-NEXT: whole 2 2 -1
// CHECK-NEXT: narrowed 2 2
// CHECK-NEXT: param 6
// CHECK-NEXT: order 132
// CHECK-NEXT: coalesce 4
// CHECK-NEXT: tuple 4
// CHECK-NEXT: assigned 5 3
// CHECK-NEXT: method 5
// CHECK-NEXT: operator 6 4
// CHECK-NEXT: setter 15
// CHECK-NEXT: key 7
// CHECK-NEXT: generic 1 1 1 1 1
// CHECK-NEXT: moved 3 made 1 gone 1
// CHECK-NEXT: lent 5 5 made 2 gone 1
// CHECK-NEXT: end made 2 gone 2
// CHECK-NEXT: copied 1 1 0
