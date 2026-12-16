// A bound, a requires clause or a second overload picks among generics by the deduced
// type: an interface bound met, a derives bound, a kind bound, the builtin Ord and Eq
// bounds, requires clauses on the size of T, overloads that differ in the shape of the
// parameter (T, *T, T?), a generic beside non-generic overloads, and two generics whose
// bounds exclude each other.

interface Named { fn name(const self) -> i32 }
interface Other { fn other(const self) -> i32 }
struct SN { var x: i32 }
struct SO { var x: i32 }
extend SN impl Named { fn name(const self) -> i32 = 7 }
extend SO impl Other { fn other(const self) -> i32 = 8 }

class Base {
    pub var b: i32
    pub fn Base(self, b: i32) { self.b = b }
    pub fn get(const self) -> i32 = self.b
}
class Derived derives Base {
    pub fn Derived(self) { Base::Base(self, 5) }
}
class Plain { pub var v: i32 }
struct Rec { pub var v: i32 }

fn <T impl Named> nm(const x: T) -> i32 = x.name()
fn <T derives Base> from_base(const x: T) -> i32 = x.get()
fn <T: class> is_class(x: T) -> i32 = 1
fn <T: struct> is_struct(x: T) -> i32 = 2
fn <T impl Ord> max_of(const a: T, const b: T) -> T {
    if a > b { return a }
    return b
}
fn <T impl Eq> same(const a: T, const b: T) -> bool = a == b
fn <T> by_size(x: T) -> i32 requires sizeof T == 1 { return 1 }
fn <T> by_size(x: T) -> i32 requires sizeof T == 4 { return 4 }
fn <T> by_size(x: T) -> i32 requires sizeof T == 8 { return 8 }
fn <T> shape(const x: T) -> i32 = 1
fn <T> shape(x: *T) -> i32 = 2
fn <T> shape(x: T?) -> i32 = 4
fn <T> plain_or_generic(x: T) -> i32 = 1
fn plain_or_generic(x: i32) -> i32 = 2
fn <T impl Named> either(const x: T) -> i32 = 10 + x.name()
fn <T impl Other> either(const x: T) -> i32 = 20 + x.other()

fn main() -> i32 {
    var sn = SN { x: 1 }
    if nm(sn) != 7 || nm(SN { x: 2 }) != 7 { return 1 }
    var d = Derived()
    if from_base(d) != 5 { return 2 }
    var c = Plain { v: 1 }
    var r = Rec { v: 1 }
    if is_struct(r) != 2 || is_class(c) != 1 { return 3 }

    if max_of(3, 9) != 9 || max_of(2.5, 1.0) != 2.5 { return 4 }
    var u: u8 = 3
    if max_of(u, 7) != 7 { return 5 }
    if !same(4, 4) || same(4, 5) || !same("a", "a") { return 6 }

    var b: i64 = 1
    if by_size(u) != 1 || by_size(b) != 8 || by_size(3) != 4 || by_size(3.5) != 8 { return 7 }

    var i: i32 = 1
    var p = &i
    var n: i32? = null
    if shape(i) != 1 || shape(p) != 2 || shape(n) != 4 { return 8 }

    if plain_or_generic(5) != 2 || plain_or_generic(u) != 1 || plain_or_generic("s") != 1 || plain_or_generic(1.5) != 1 { return 9 }
    if either(sn) != 17 || either(SO { x: 0 }) != 28 { return 10 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
