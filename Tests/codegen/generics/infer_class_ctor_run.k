// A construction of a generic class infers its arguments from the constructor's
// arguments, by the rule a generic function call has: Box(4), a typed value, a nested
// Box(Box(4i16)), a nullable, a slice, a closure, a pointer, a pack, a defaulted generic
// parameter, a second constructor, a copy constructor, inside a generic body, as an
// argument of a deduced call, in a method's return and in a field's default.

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
    pub fn sz(const self) -> usize = sizeof T
}
class <T> Opt {
    pub var v: T?
    pub fn Opt(self, v: T?) { self.v = v }
    pub fn sz(const self) -> usize = sizeof T
}
class <T, U> Pair {
    pub var a: T
    pub var b: U
    pub fn Pair(self, a: T, b: U) { self.a = a  self.b = b }
}
class <T> Span {
    pub var n: usize
    pub fn Span(self, const xs: [T;]) { self.n = xs.size() }
    pub fn sz(const self) -> usize = sizeof T
}
class <T> Fn1 {
    pub var f: fn(T) -> T
    pub fn Fn1(self, f: fn(T) -> T) { self.f = f }
    pub fn sz(const self) -> usize = sizeof T
}
class <T> Ptr {
    pub var p: *T
    pub fn Ptr(self, p: *T) { self.p = p }
    pub fn sz(const self) -> usize = sizeof T
}
class <...T> Tup {
    pub var n: i32
    pub fn Tup(self, ...xs: T) {
        self.n = 0
        for x in xs { self.n += 1 }
    }
}
class <T = i64> DfltT {
    pub fn DfltT(self) { }
    pub fn sz(const self) -> usize = sizeof T
}
class <T> W {
    pub var v: T
    pub fn W(self, v: T) { self.v = v }
    pub fn W(self, a: T, b: T) { self.v = b }
}
class <T> Q {
    pub var n: i32
    pub fn Q(self, k: i32, v: T) { self.n = k }
    pub fn sz(const self) -> usize = sizeof T
}
class <T> Num {
    pub var v: T
    pub var n: i32
    pub fn Num(self, v: T, n: i32 = 7) { self.v = v  self.n = n }
}
class <T> Cp {
    pub var v: T
    pub fn Cp(self, v: T) { self.v = v }
    @copy fn Cp(self, const o: Self) { self.v = o.v }
}
class <T> GenCtor {
    pub var v: T
    pub fn <U> GenCtor(self, v: T, u: U) { self.v = v }
}
class Holder {
    pub var b: Box<i64> = Box<i64>(3)
    pub fn Holder(self) { }
}
struct <T> SP {
    pub var v: T
    fn SP(self, v: T) { self.v = v }
}
class <T> Bx2 {
    pub var v: T
    pub fn Bx2(self, v: T) { self.v = v }
    pub fn dup(const self) -> Bx2<T> { return Bx2(self.v) }
}

fn <U> wrap_size(u: U) -> usize {
    var c = Box(u)
    return c.sz()
}
fn <T> unbox(const b: Box<T>) -> T = b.v
fn <T> mk(x: T) -> Box<T> { return Box(x) }
fn <T> mk2(x: T) = Box(x)

fn main() -> i32 {
    var a = Box(4)
    if a.v != 4 || a.sz() != 4 { return 1 }
    var l: i64 = 4
    var b = Box(l)
    if b.sz() != 8 || b.v != 4 { return 2 }
    if wrap_size(1i64) != 8 || wrap_size(1i8) != 1 { return 3 }

    var p = Pair(1i64, 2.5f32)
    if p.a != 1 || p.b != 2.5 { return 4 }
    var nested = Box(Box(4i16))
    if nested.v.sz() != 2 || nested.v.v != 4 { return 5 }

    var n: i64? = 5
    if Opt(n).sz() != 8 { return 6 }
    var arr: [i16; 3] = [1, 2, 3]
    var sp = Span(arr)
    if sp.sz() != 2 || sp.n != 3 { return 7 }
    var fn1 = Fn1(fn (x: i64) -> i64 = x + 1)
    if fn1.sz() != 8 || (fn1.f)(4) != 5 { return 8 }
    var x: i16 = 3
    if Ptr(&x).sz() != 2 { return 9 }
    var t = Tup(1, "a", 2.5)
    if t.n != 3 { return 10 }

    var w1 = W(1i64)
    var w2 = W(1i64, 2i64)
    if w1.v + w2.v != 3 { return 11 }
    var q = Q(3, 2i16)
    if q.sz() != 2 || q.n != 3 { return 12 }
    var n1 = Num(1i64)
    var n2 = Num(1i64, 2)
    if n1.n + n2.n != 9 { return 13 }

    var cp = Cp<i32>(4)
    var cp2 = Cp(cp)
    if cp2.v != 4 { return 14 }   // a declared @copy constructor is the more specialized candidate: Cp<i32>
    var cp3 = Box(b)
    if cp3.v.v != 4 { return 15 }
    var gc = GenCtor(1i64, 2i8)
    if gc.v != 1 { return 16 }

    var h = Holder()
    if h.b.v != 3 { return 17 }
    if unbox(Box(5i64)) != 5 || Box(2i8).sz() != 1 { return 18 }
    var mkd = mk(5i64)
    var mkd2 = mk2(6i16)
    if mkd.v != 5 || mkd2.v != 6 { return 19 }
    var spv = SP(4i16)
    if spv.v != 4 { return 20 }
    var bx = Bx2<i32>(5)
    if bx.dup().v != 5 { return 21 }
    var dt = DfltT()
    if dt.sz() != 8 { return 22 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
