// A field default that gives away a move-only field declared before it moves
// it, as `self.m` does in a method: into a field of its type, a nullable, a
// call's parameter, an array, a vector and a tuple.

import std::io::println

// Counts what is destroyed holding a value, so a copy or a lost value shows.
var dropped: i32 = 0

class Own {
    pub var v: i32
    fn Own(self, v: i32) {
        self.v = v
    }

    @move fn Own(self, o: Self) {
        self.v = o.v
        o.v    = 0
    }

    fn op finally(self) {
        dropped += self.v
    }
}

fn take(o: Own) -> i32 {
    return o.v
}

class Direct {
    pub var m: Own    = Own(1)
    pub var k: Own    = m
    pub var s: string = "text"
    pub var t: string = s
}

class Shapes {
    pub var a: Own        = Own(10)
    pub var n: Own?       = a
    pub var b: Own        = Own(20)
    pub var c: i32        = take(b)
    pub var d: Own        = Own(30)
    pub var e: [Own; 1]   = [d]
    pub var f: Own        = Own(40)
    pub var g: [Own]      = [f]
    pub var h: Own        = Own(50)
    pub var i: (Own, i32) = (h, 5)
}

// The default does not run where the literal writes the field.
struct Lit {
    var m: string
    var k: string = m
}

fn main() -> i32 {
    if true {
        var r = Direct()
        println(f"{r.m.v} {r.k.v} [{r.s}] [{r.t}]")
    }

    println(f"dropped {dropped}")
    dropped = 0
    if true {
        var s = Shapes()
        println(f"{s.c} {s.e[0].v} {s.g[0].v} {s.i.0.v} {s.i.1}")
        println(f"{s.a.v} {s.b.v} {s.d.v} {s.f.v} {s.h.v} {s.n != null}")
    }

    println(f"dropped {dropped}")

    var x = Lit { m: "given" }
    var y = Lit { m: "one", k: "two" }
    println(f"[{x.m}] [{x.k}] / [{y.m}] [{y.k}]")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines

// CHECK:      0 1 [] [text]
// CHECK-NEXT: dropped 1
// CHECK-NEXT: 20 30 40 50 5
// CHECK-NEXT: 0 0 0 0 0 true
// CHECK-NEXT: dropped 150
// CHECK-NEXT: [] [given] / [one] [two]
