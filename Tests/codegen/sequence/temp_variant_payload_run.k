// A temporary the payload of an enum variant points into lives to the end of
// the statement, in a variant whose payload is built in place too: one that
// is matched, handed to a call, or an operand of a division.

import std::io::println

class D {
    var n: i32
    var b: [i32; 4]

    fn D(self, n: i32) {
        self.n = n
        self.b = [n, n, n, n]
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        self.b  = other.b
        other.n = -other.n
    }

    fn op finally(self) {
        if self.n > 0 {
            say(f"~{self.n}")
        }

        self.b[0] = -100
    }

    fn all(const self) -> [const i32;] {
        return self.b
    }
}

var out: string = ""

fn say(const s: string) {
    out.push_string(s)
    out.push_string(" ")
}

fn n(x: i32) -> i32 {
    say(f"n{x}")
    return x
}

fn end(const tag: string, v: i32) {
    println(f"{tag}: {v} {out}")
    out.clear()
}

enum E {
    A { v: [const i32;] },
    C { v: [const i32;], k: i32 },
    F { v: [const i32;], d: D },
    G { v: [const i32;], a: [i32; 2] },
}

enum <T> Opt { Some { p: [const i32;], v: T }, Nil }

fn head(const e: E) -> i32 {
    match e {
        case .A(var v) {
            return v[0]
        } case .C(var v, var k) {
            return v[0]
        } case .F(var v, const d) {
            return v[0]
        } case .G(var v, const a) {
            return v[0]
        }
    }
}

fn <T> first(const o: Opt<T>) -> i32 {
    match o {
        case .Some(var p, const v) {
            return p[0]
        } default {
            return 0
        }
    }
}

fn <T> through(v: T) -> i32 {
    return first<T>(Opt<T>::Some { p: D(6).all(), v: v })
}

fn main(argc: i32) -> i32 {
    var x = 0
    x = head(E::C { v: D(1).all(), k: 4 })
    end("number", x)
    x = head(E::F { v: D(1).all(), d: D(2) })
    end("class", x)
    x = head(E::G { v: D(1).all(), a: [1, 2] })
    end("array", x)
    x = head(E::F { v: D(1).all(), d: D(2) }) / n(1)
    end("divided", x)
    x = first<i32>(Opt<i32>::Some { p: D(1).all(), v: 5 })
    end("generic number", x)
    x = first<D>(Opt<D>::Some { p: D(1).all(), v: D(2) })
    end("generic class", x)
    x = through<i32>(argc)
    end("in a generic", x)

    match E::F { v: D(1).all(), d: D(2) } {
        case .F(var v, const d) {
            x = v[0]
        }
        default { }
    }

    end("matched", x)
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      number: 1 ~1
// CHECK-NEXT: class: 1 ~2 ~1
// CHECK-NEXT: array: 1 ~1
// CHECK-NEXT: divided: 1 n1 ~2 ~1
// CHECK-NEXT: generic number: 1 ~1
// CHECK-NEXT: generic class: 1 ~2 ~1
// CHECK-NEXT: in a generic: 6 ~6
// CHECK-NEXT: matched: 1 ~2 ~1
