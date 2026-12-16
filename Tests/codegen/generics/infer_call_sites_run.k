// Where a call with deduced arguments stands: a method, a static method, a method of an
// extension, an operator, a generic method of a generic class, an extension of a generic
// type, inside another generic body (T from U), inside a closure, as the argument of
// another deduced call, in a for head, in a return, in an eval if, in a default argument,
// in a generator and in a function that may panic.

struct S { var x: i32 }
extend S {
    fn <T> sz(self, v: T) -> usize = sizeof T
    fn <T> put(self, v: T) -> T = v
    static fn <T> mk(v: T) -> usize = sizeof T
    fn <T> op +(const self, o: T) -> usize = sizeof T
}
class C {
    pub var base: i32
    pub fn <T> sz(self, v: T) -> usize = sizeof T
    pub fn <T, U> two(self, x: T, y: U) -> usize = sizeof T * 10 + sizeof U
    pub static fn <T> mk(v: T) -> usize = sizeof T
}
class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
    pub fn <U> mix(const self, u: U) -> usize = sizeof T * 10 + sizeof U
    pub fn <U> op +(const self, u: U) -> usize = sizeof T * 100 + sizeof U
    pub static fn <U> make(u: U) -> usize = sizeof T * 10 + sizeof U
}
extend <T> [T] { fn <U> pair(const self, u: U) -> usize = sizeof T * 10 + sizeof U }
extend <T> Box<T> { fn <U> pair2(self, u: U) -> usize = sizeof T * 10 + sizeof U }
struct E { fn op panic (const self) -> string = "e" }

fn <T> id(x: T) -> T = x
fn <T> pair(a: T, b: T) -> T = b
fn <T> sz(x: T) -> usize = sizeof T
fn <U> outer(u: U) -> usize = sz(id(u))
fn <U> outer2(u: U) -> usize = sz(u) * 10 + sz(id(id(u)))
fn <T> mk(x: T) -> [T] {
    var v: [T] = []
    v.push(x)
    v.push(x)
    return v
}
fn <T> ret(x: T) -> T { return id(x) }
fn <T> branch(x: T) -> i32 {
    eval if sizeof T == 1 { return 1 } else { return 2 }
}
fn with_defaults(a: i64 = id(5), b: i32 = id(2)) -> i64 = a + b as i64
fn <T> rep(x: T, n: i32) -> yield T {
    for i in 0..n { yield x }
}
fn <T> check(x: T, bad: bool) panic(E) -> T {
    if bad { panic E {} }
    return x
}

fn main() -> i32 {
    var s = S { x: 1 }
    if s.sz(1i64) != 8 || s.put(5) != 5 || S::mk(1i16) != 2 || s + 1i16 != 2 || s + 1.5 != 8 { return 1 }
    var c = C { base: 0 }
    var cp = &c
    if c.sz(1i64) != 8 || C::mk(1i16) != 2 || c.two(1i8, 2i64) != 18 || cp->two(1i8, 2i16) != 12 { return 2 }
    var b = Box<i64>(1)
    if b.mix(1i8) != 81 || b + 1i8 != 801 || Box<i64>::make(1i8) != 81 || b.pair2(2.5) != 88 { return 3 }
    var v: [i64] = [1]
    if v.pair(1i8) != 81 { return 4 }

    if outer(1i64) != 8 || outer2(1i16) != 22 { return 5 }

    var k: i64 = 3
    var f = fn (a: i32) -> i64 { return id(k) + id(a) }
    var g = fn () -> usize = sz(k)
    if f(2) != 5 || g() != 8 { return 6 }

    var a: i16 = 2
    if sz(id(id(a))) != 2 || sz(pair(id(a), 3)) != 2 || sz(pair(3, id(a))) != 2 || pair(id(1), id(2)) != 2 { return 7 }

    var t: i64 = 0
    for x in mk(5i64) { t += id(x) }
    for i in 0..id(3) { t += 1 }
    if t != 13 || ret(4) != 4 { return 8 }

    if branch(1u8) != 1 || branch(1i32) != 2 { return 9 }
    if with_defaults() != 7 || with_defaults(1) != 3 { return 10 }

    var total: i64 = 0
    for x in rep(3i64, 4) { total += x }
    var tu = 0
    for x in rep(2, 3) { tu += x }
    if total != 12 || tu != 6 { return 11 }

    var r = try check(5, false) catch => return 12
    var q = try check(4i64, false) catch => return 12
    var z = try check(4i8, true) catch => 77
    if r != 5 || q != 4 || z != 77 { return 13 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
