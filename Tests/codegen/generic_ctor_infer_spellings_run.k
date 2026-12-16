// Every spelling of a construction infers the generic arguments it does not
// write, by the rule a generic function call has: through an alias (its own
// parameters inferred, a partly written class's included), by braces (each
// written field an argument), with some arguments written, and a generic
// class named through an instance. Defaults, type packs, value parameters
// and a constructor with generic parameters of its own deduce as they do
// in a function.

class <T> Box {
    pub var v: T

    pub fn Box(self, v: T) {
        self.v = v
    }
}

type <T> B3 = Box<T>

class <T, U> P {
    pub var a: T
    pub var b: U

    pub fn P(self, a: T, b: U) {
        self.a = a
        self.b = b
    }
}

type <U> PI = P<i64, U>

class <T, U, V = bool> Dp {
    pub var t: T
    pub var u: U

    pub fn Dp(self, t: T, u: U) {
        self.t = t
        self.u = u
    }

    pub fn width(const self) -> i32 {
        return sizeof V as i32
    }
}

struct <T> Bx {
    pub var v: T
}

type <T> BA = Bx<T>

struct <T> Ptr {
    pub var p: *T
}

struct <K, V> KV {
    pub var k: K
    pub var v: V
}

class <...Ts> Tup {
    pub var n: i32 = 0

    pub fn Tup(self, ...xs: Ts) {
        self.n = 2
    }
}

class <eval N: usize> Buf {
    pub var n: i32 = 0

    pub fn Buf(self, const a: [i32; N]) {
        self.n = N as i32
    }
}

class <T> Gen {
    pub var t: T

    pub fn <M> Gen(self, t: T, m: M) {
        self.t = t
    }
}

class <T> O {
    pub class <U> I {
        pub var u: U

        pub fn I(self, u: U) {
            self.u = u
        }
    }
}

fn <X> twice(x: X) -> P<X, X> {
    return P<X>(x, x)
}

fn <X> boxed(x: X) -> Box<X> {
    return B3(x)
}

fn main() -> i32 {
    var a:   Box<i32>           = B3(4)
    var c:   P<i64, f64>        = P<i64>(1, 2.5)
    var pi:  P<i64, f64>        = PI(2, 0.5)
    var d:   Dp<i32, i16, bool> = Dp(3, 4 as i16)
    var e:   Bx<i32>            = Bx { v: 5 }
    var x:   i32                = 6
    var p:   Ptr<i32>           = Ptr { p: &x }
    var t:   Tup<i32, bool>     = Tup(1, true)
    var arr: [i32; 3]           = [1, 2, 3]
    var b:   Buf<3>             = Buf(arr)
    var g:   Gen<i32>           = Gen(4, true)
    var i:   O<i32>::I<i32>     = O<i32>::I(7)
    var tw:  P<i32, i32>        = twice(8)
    var bx:  Box<i32>           = boxed(9)
    var ba:  Bx<i32>            = BA { v: 10 }
    var kv:  KV<i64, bool>      = KV<i64> { k: 11, v: true }
    var r = a.v + (c.a as i32) + (pi.a as i32) + d.width() + e.v + *p.p + t.n + b.n
    r = r + g.t + i.u + tw.a + bx.v + ba.v + (kv.k as i32)
    if c.b < 2.0 || pi.b > 1.0 || !kv.v {
        return 1
    }

    return r
}

// 4 + 1 + 2 + 1 + 5 + 6 + 2 + 3 + 4 + 7 + 8 + 9 + 10 + 11 = 73

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 73
