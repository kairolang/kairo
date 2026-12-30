// A value a statement keeps to its end has the type the instance gives it. The
// specialization of a record may declare a member with another type than the
// first declaration does, and a generic body prints the member's value whole,
// or hands all of it to a call: 700 is not cut to the `u8` the body was checked
// with. An `i64` and an `f64` keep what an `i16` and an `i32` cannot hold

import std::io::println

class <T> Box {
    pub var k: T

    pub fn Box(self, const k: T) {
        self.k = k
    }

    pub fn get(const self) -> T {
        return self.k
    }

    pub fn op [] (const self, i: usize) -> T {
        return self.k
    }

    pub fn op () (const self, i: i32) -> T {
        return self.k
    }
}

class <> Box<u8> {
    pub var k: i32 = 700

    pub fn get(const self) -> i32 {
        return self.k
    }

    pub fn op [] (const self, i: usize) -> i32 {
        return self.k
    }

    /// Another one of the name still gives a `u8`
    pub fn op [] (const self, s: string) -> u8 {
        return 1
    }

    pub fn op () (const self, i: i32) -> i32 {
        return self.k
    }
}

class <> Box<i32> {
    pub var k: f64 = 2.5

    pub fn get(const self) -> f64 {
        return self.k
    }

    pub fn op [] (const self, i: usize) -> f64 {
        return self.k
    }

    pub fn op () (const self, i: i32) -> f64 {
        return self.k
    }
}

class <> Box<i8> {
    pub var k: i64 = 5000000000

    pub fn get(const self) -> i64 {
        return self.k
    }

    pub fn op [] (const self, i: usize) -> i64 {
        return self.k
    }

    pub fn op () (const self, i: i32) -> i64 {
        return self.k
    }
}

fn <U> same(const x: U) -> U {
    return x
}

fn <U> size(const x: U) -> usize {
    return sizeof x
}

fn <U> text(const x: U) -> string {
    return f"<{x}>"
}

fn <T> bare(const b: *Box<T>) {
    println(f"bare {b->get()}")
}

fn <T> bound(const b: *Box<T>) {
    var s = f"bound {b->get()}"
    println(s)
}

fn <T> looped(const b: *Box<T>) {
    for var i: i32 = 0; i < 2; ++i {
        println(f"loop {i} {same(b->get())}")
    }
}

fn <T> call(const b: *Box<T>) {
    println(f"call {same(b->get())}")
}

/// `get` is only inherited here, and declared by the specialization
class <T> Heir derives Box<T> {
    pub fn Heir(self, const k: T) {
        Box<T>::Box(self, k)
    }
}

class <> Heir<u8> {
    pub var k: i32 = 700

    pub fn get(const self) -> i32 {
        return self.k
    }
}

/// `Heir` is between this and the member the body is checked with
class <T> Last derives Heir<T> {
    pub fn Last(self, const k: T) {
        Heir<T>::Heir(self, k)
    }
}

class <> Last<u8> derives Heir<u8> {
    pub fn Last(self) { }
}

fn <T> inherited(const b: *Heir<T>, const c: *Last<T>) {
    println(f"inherited {same(b->get())} {same(c->get())}")
}

class <T> Store {
    pub var k: T

    pub fn Store(self, const k: T) {
        self.k = k
    }

    pub fn read(const self) -> T {
        return self.k
    }

    pub fn tag(const self) -> Mark {
        return Mark(5)
    }
}

/// `make` belongs to the type, so nothing in a call of it depends on `T`
class <T> Maker {
    pub static fn make() -> Mark {
        return Mark(6)
    }
}

class <> Maker<u8> {
    pub static fn make() -> i32 {
        return 700
    }
}

/// `read` is only inherited here, from a type with no specialization
class <T> Shelf derives Store<T> {
    pub fn Shelf(self, const k: T) {
        Store<T>::Store(self, k)
    }
}

class <> Shelf<u8> {
    pub var k: i32 = 700

    pub fn read(const self) -> i32 {
        return self.k
    }

    pub fn tag(const self) -> i32 {
        return self.k
    }
}

class Mark {
    pub var a: i32

    pub fn Mark(self, a: i32) {
        self.a = a
    }

    pub fn op finally (self) {
        self.a = -1
    }
}

fn show(const x: Mark) -> i32 {
    return -x.a
}

fn show(const x: i32) -> i32 {
    return x
}

/// The first declaration of `tag` names no parameter of the record
fn <T> above(const b: *Shelf<T>) {
    println(f"above {same(b->read())} {show(b->tag())}")
}

fn <T> owned() {
    println(f"static {show(Maker<T>::make())}")
}

fn <T> arms(const b: *Box<T>, n: i32) {
    println(f"moved {same(if n > 0 => b->get() else => b->k)}")
    println(f"ends {same(if n > 0 => b->get() else => crash!("none"))}")
    println(f"unsafe {same(unsafe b->get())}")
}

fn <T> operators(const b: *Box<T>) {
    println(f"element {same((*b)[0])}")
    println(f"called {same((*b)(1))}")
}

fn <T> written(const b: *Box<T>) {
    println(f"text {text(b->get())}")
}

fn <U> put(const x: U) panic(Bad) -> i32 {
    if sizeof x > 100 {
        panic Bad { n: 1 }
    }

    println(f"put {x}")
    return 1
}

fn <T> checked(const b: *Box<T>) panic {
    var n = put(b->get())
    println(f"checked {n}")
}

fn <T> nested(const b: *Box<T>) {
    println(f"nested {same(same(b->k))}")
}

fn <T> two(const b: *Box<T>) {
    println(f"two {same(b->get())} {same(b->get())}")
}

fn <T> listed(const b: *Box<T>) {
    var a: [string; 1] = [f"listed {same(b->get())}"]
    println(a[0])
}

fn <T> sized(const b: *Box<T>) {
    println(f"size {size(b->get())}")
}

struct Bad {
    var n: i32
}

fn <U> check(x: U) panic(Bad) -> U {
    if sizeof x > 100 {
        panic Bad { n: 1 }
    }

    return x
}

/// The members of a slice are declared twice too, with the same types
fn <T> plain(const xs: [T;], const b: *Box<T>, n: i32) {
    println(f"slice {same(xs[0])} {xs.size()}")
    println(
        f"match {same(match n { case 0 => b->get() case 1 => b->k default => b->get() })}",
    )

    println(f"try {same(try check(b->get()) catch => b->get())}")
}

class Label {
    pub var s: string

    pub fn Label(self, const s: string) {
        self.s = s.copy()
    }
}

class <T> Named derives Label {
    pub fn Named(self, const b: *Box<T>) {
        Label::Label(self, f"base {same(b->get())}")
    }
}

fn <T> based(const b: *Box<T>) {
    var n = Named<T>(b)
    println(n.s)
}

fn <T> chosen(const b: *Box<T>, n: i32) {
    println(
        f"chosen {same(match n { case 0 => b->get() case 1 => b->k default => b->get() })}",
    )
}

/// An element of a vector that a hole makes is read before the vector ends
fn <T> element(const xs: [T;]) requires T impl Copyable {
    println(f"element {xs.to_vec()[0]}")
}

fn <T> all(const b: *Box<T>) {
    bare(b)
    bound(b)
    looped(b)
    call(b)
    operators(b)
    arms(b, 1)
    written(b)
    try checked(b) catch => println("bad")
    nested(b)
    two(b)
    listed(b)
    sized(b)
    based(b)
    chosen(b, 0)
    chosen(b, 1)
}

fn main() -> i32 {
    var first  = Box<u16>(300)
    var narrow = Box<u8>()
    var wide   = Box<i8>()
    var real   = Box<i32>()
    all(&first)
    all(&narrow)
    all(&wide)
    all(&real)

    plain([300 as u16], &first, 0)
    plain([300 as u16], &first, 1)
    element([300 as u16])

    println("done")
    var h = Heir<u8>()
    var l = Last<u8>()
    inherited(&h, &l)
    var s = Shelf<u16>(300)
    var t = Shelf<u8>()
    above(&s)
    above(&t)
    owned<u16>()
    owned<u8>()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      bare 300
// CHECK-NEXT: bound 300
// CHECK-NEXT: loop 0 300
// CHECK-NEXT: loop 1 300
// CHECK-NEXT: call 300
// CHECK-NEXT: element 300
// CHECK-NEXT: called 300
// CHECK-NEXT: moved 300
// CHECK-NEXT: ends 300
// CHECK-NEXT: unsafe 300
// CHECK-NEXT: text <300>
// CHECK-NEXT: put 300
// CHECK-NEXT: checked 1
// CHECK-NEXT: nested 300
// CHECK-NEXT: two 300 300
// CHECK-NEXT: listed 300
// CHECK-NEXT: size 2
// CHECK-NEXT: base 300
// CHECK-NEXT: chosen 300
// CHECK-NEXT: chosen 300
// CHECK-NEXT: bare 700
// CHECK-NEXT: bound 700
// CHECK-NEXT: loop 0 700
// CHECK-NEXT: loop 1 700
// CHECK-NEXT: call 700
// CHECK-NEXT: element 700
// CHECK-NEXT: called 700
// CHECK-NEXT: moved 700
// CHECK-NEXT: ends 700
// CHECK-NEXT: unsafe 700
// CHECK-NEXT: text <700>
// CHECK-NEXT: put 700
// CHECK-NEXT: checked 1
// CHECK-NEXT: nested 700
// CHECK-NEXT: two 700 700
// CHECK-NEXT: listed 700
// CHECK-NEXT: size 4
// CHECK-NEXT: base 700
// CHECK-NEXT: chosen 700
// CHECK-NEXT: chosen 700
// CHECK-NEXT: bare 5000000000
// CHECK-NEXT: bound 5000000000
// CHECK-NEXT: loop 0 5000000000
// CHECK-NEXT: loop 1 5000000000
// CHECK-NEXT: call 5000000000
// CHECK-NEXT: element 5000000000
// CHECK-NEXT: called 5000000000
// CHECK-NEXT: moved 5000000000
// CHECK-NEXT: ends 5000000000
// CHECK-NEXT: unsafe 5000000000
// CHECK-NEXT: text <5000000000>
// CHECK-NEXT: put 5000000000
// CHECK-NEXT: checked 1
// CHECK-NEXT: nested 5000000000
// CHECK-NEXT: two 5000000000 5000000000
// CHECK-NEXT: listed 5000000000
// CHECK-NEXT: size 8
// CHECK-NEXT: base 5000000000
// CHECK-NEXT: chosen 5000000000
// CHECK-NEXT: chosen 5000000000
// CHECK-NEXT: bare 2.5
// CHECK-NEXT: bound 2.5
// CHECK-NEXT: loop 0 2.5
// CHECK-NEXT: loop 1 2.5
// CHECK-NEXT: call 2.5
// CHECK-NEXT: element 2.5
// CHECK-NEXT: called 2.5
// CHECK-NEXT: moved 2.5
// CHECK-NEXT: ends 2.5
// CHECK-NEXT: unsafe 2.5
// CHECK-NEXT: text <2.5>
// CHECK-NEXT: put 2.5
// CHECK-NEXT: checked 1
// CHECK-NEXT: nested 2.5
// CHECK-NEXT: two 2.5 2.5
// CHECK-NEXT: listed 2.5
// CHECK-NEXT: size 8
// CHECK-NEXT: base 2.5
// CHECK-NEXT: chosen 2.5
// CHECK-NEXT: chosen 2.5
// CHECK-NEXT: slice 300 1
// CHECK-NEXT: match 300
// CHECK-NEXT: try 300
// CHECK-NEXT: slice 300 1
// CHECK-NEXT: match 300
// CHECK-NEXT: try 300
// CHECK-NEXT: element 300
// CHECK-NEXT: done
// CHECK-NEXT: inherited 700 700
// CHECK-NEXT: above 300 -5
// CHECK-NEXT: above 700 700
// CHECK-NEXT: static -6
// CHECK-NEXT: static 700
