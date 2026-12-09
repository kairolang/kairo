// A struct is its fields: braces build one field by field even when it
// declares constructors, and none of them runs. A field the braces leave
// out takes its default (a constant, an expression reading an earlier
// field, an array literal, a string); an array field takes its literal.
// Covered: a local
// written in declared order and one written out of order (built where it
// is), a returned value, an argument, a field of another struct, a
// generic struct, and the constructor still called by name.

struct P {
    var x:    i32
    var y:    i32 = 7
    var z:    i32 = x * 2
    var a:    [i32; 3] = [1, 2, 3]
    var name: string = "dflt"

    // Every field gets a marker no brace above writes, so a run of this
    // constructor shows.
    fn P(self, v: i32) {
        self.x    = v
        self.y    = -100
        self.z    = -100
        self.a    = [-100, -100, -100]
        self.name = "ctor"
    }
}

struct Outer {
    var p: P = P(0)
    var k: i32
}

struct <T> Box {
    var v: T
    var n: i32 = 5

    fn Box(self, v: T) {
        self.v = v
        self.n = -100
    }
}

fn mk(v: i32) -> P {
    return P { x: v, y: v + 1 }
}

fn sum(p: P) -> i32 {
    return p.x + p.y + p.z
}

fn main() -> i32 {
    var p = P { x: 3 }
    if p.x != 3 || p.y != 7 || p.z != 6 { return 1 }
    if p.a[0] != 1 || p.a[1] != 2 || p.a[2] != 3 { return 2 }
    if p.name != "dflt" { return 3 }

    var q = P { a: [9, 8, 7], name: "q", x: 1 }
    if q.x != 1 || q.y != 7 || q.z != 2 { return 4 }
    if q.a[0] != 9 || q.a[1] != 8 || q.a[2] != 7 { return 5 }
    if q.name != "q" { return 6 }

    var r = mk(4)
    if r.x != 4 || r.y != 5 || r.z != 8 || r.a[2] != 3 { return 7 }

    if sum(P { x: 2, z: 1 }) != 10 { return 8 }

    var o = Outer { p: P { x: 6, name: "in" }, k: 1 }
    if o.p.x != 6 || o.p.y != 7 || o.p.name != "in" || o.k != 1 { return 9 }

    var b = Box<i32> { v: 3 }
    if b.v != 3 || b.n != 5 { return 10 }

    var c = P(10)
    if c.x != 10 || c.y != -100 || c.name != "ctor" { return 11 }

    var bc = Box<i32>(8)
    if bc.v != 8 || bc.n != -100 { return 12 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
