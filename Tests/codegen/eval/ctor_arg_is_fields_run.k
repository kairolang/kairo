// An eval constructor in a generic value argument is run, and the argument is
// the object it leaves (generics.mdx, Value parameters): `G<P(1, 2)>` and
// `G<P { x: 1, y: 2 }>` are one type, whatever the constructor does to get
// there.
struct P {
    var x: i32
    var y: i32
    eval fn P(self, x: i32, y: i32) {
        self.x = x
        self.y = y
    }
}

class <eval V: P> G {
    fn G(self) { }
    fn sum(const self) -> i32 { return V.x * 10 + V.y }
}

class <> G<P { x: 7, y: 7 }> {
    fn G(self) { }
    fn sum(const self) -> i32 { return 1 }
}

eval fn twice(n: i32) -> i32 { return n * 2 }

// computed fields, a local, a loop, a branch, an early return
struct Sum {
    var total: i32
    var count: i32 = 1
    eval fn Sum(self, n: i32) {
        self.total = 0
        if n < 0 {
            return
        }

        var last = twice(n)
        for var i = 1; i <= last; ++i {
            if i == 3 {
                continue
            }

            self.total += i
        }

        self.count = last
    }
}

class <eval S: Sum> Of {
    fn Of(self) { }
    fn get(const self) -> i32 { return S.total + S.count }
}

// an array filled in a loop, read back through a method
struct Table {
    var rows: [i32; 4] = [0, 0, 0, 0]
    var best: i32      = 0
    eval fn Table(self, step: i32) {
        for i in 0..4 {
            self.rows[i] = (i as i32) * step
        }

        var at: usize = 0
        while at < 4 {
            if self.rows[at] > self.best {
                self.best = self.rows[at]
            }

            at += 1
        }
    }
}

class <eval T: Table> Uses {
    fn Uses(self) { }
    fn get(const self) -> i32 { return T.rows[1] + T.best }
}

struct Line {
    var from: P
    var to:   P
    eval fn Line(self, n: i32) {
        self.from = P(n, n)
        self.to   = P(n + 1, twice(n))
    }
}

class <eval L: Line> Draw {
    fn Draw(self) { }
    fn len(const self) -> i32 { return G<L.to>().sum() - G<L.from>().sum() }
}

struct <T> Pair {
    var a: T
    var b: T
    eval fn Pair(self, a: T, b: T) {
        self.a = a
        self.b = b
    }
}

class <eval V: Pair<i32>> Both {
    fn Both(self) { }
    fn sum(const self) -> i32 { return V.a + V.b }
}

fn <eval N: i32> named() -> G<P(N, N + 1)> { return G<P(N, N + 1)>() }
fn <eval N: i32> branch() -> i32 { return Of<Sum(N)>().get() }

// wraps at the parameter's type, as the arithmetic at run time
struct Byte {
    var v: u8
    eval fn Byte(self, a: u8, b: u8) { self.v = a + b }
}

class <eval B: Byte> Holds {
    fn Holds(self) { }
    fn get(const self) -> i32 { return B.v as i32 }
}

eval ORIGIN: P = P(1, 2)

fn main() -> i32 {
    var a: G<P { x: 1, y: 2 }> = G<P(1, 2)>()
    var b: G<ORIGIN>           = a
    var c: G<P(0 + 1, 4 / 2)>  = b
    var r                      = c.sum()                 // 12
    r += G<P(7, 7)>().sum() + G<P { x: 7, y: 7 }>().sum() // 2, the specialization

    var d: Of<Sum { total: 7, count: 4 }> = Of<Sum(2)>()  // 1 + 2 + 4
    var e: Of<Sum { total: 0 }>           = Of<Sum(-5)>()
    r += d.get() + e.get()                                // 11 + 1

    var f: Uses<Table { rows: [0, 3, 6, 9], best: 9 }> = Uses<Table(3)>()
    r += f.get()                                          // 12

    var g: Draw<Line { from: P(3, 3), to: P { x: 4, y: 6 } }> = Draw<Line(3)>()
    r += g.len()                                          // 46 - 33

    var h: Both<Pair<i32> { a: 1, b: 2 }> = Both<Pair<i32>(1, 2)>()
    r += h.sum()                                          // 3

    var i: G<P { x: 4, y: 5 }> = named<4>()
    r += i.sum() - 40                                     // 5
    r += branch<2>()                                      // 11

    var j: Holds<Byte { v: 4 }> = Holds<Byte(250, 10)>()
    r += j.get()                                          // 4
    return r                                              // 74
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 74
