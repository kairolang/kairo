// A construction through a generic alias inside a generic body infers the alias's parameter
// from an argument of the body's own type: `B3(x)` in `fn <X>` is a Box<X>. The alias's
// body may nest the parameter or fix another one.

class <T> Box { pub var v: T  pub fn Box(self, v: T) { self.v = v } }
class <T, U> P {
    pub var a: T
    pub var b: U
    pub fn P(self, a: T, b: U) { self.a = a  self.b = b }
}

type <T> B3 = Box<T>
type <T> BP = Box<*T>
type <U> PI = P<i64, U>

fn <X> one(x: X) -> Box<X> { return B3(x) }
fn <X> two(x: X) -> P<i64, X> { var p = PI(7, x)  return p }
fn <X> ptr(p: *X) -> X { var b = BP(p)  return *b.v }

fn main() -> i32 {
    var n: i16 = 5
    if one(4).v != 4 || one(n).v != 5 || ptr(&n) != 5 { return 1 }
    var q = two(n)
    if q.a != 7 || q.b != 5 || sizeof q.a != 8 || sizeof q.b != 2 { return 2 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
