// A call through a bound gives the type its instance has. The requirement's own
// type parameter is inferred from the instance's value, the instance's argument
// picks among requirements of one name, a member of the result can be a
// specialization's, and so can the row an associated type is read off. 700 is
// no `u8`, and the generic body was checked with one

import std::io::println

interface Items {
    type Item
    fn get(const self) -> Self::Item
}

class <T> Box impl Items {
    pub type Item = T
    pub var k: T

    pub fn Box(self, const k: T) {
        self.k = k
    }

    pub fn get(const self) -> T {
        return self.k
    }
}

class <> Box<u8> impl Items {
    pub type Item = i32
    pub var k: i32

    pub fn Box(self, const k: u8) {
        self.k = 700
    }

    pub fn get(const self) -> i32 {
        return self.k
    }
}

interface <T> Source {
    fn box(const self) -> Box<T>
}

interface Keep {
    fn <U> same(const self, const u: U) -> U
}

interface <T> Pick {
    fn pick(const self, x: T) -> T
    fn pick(const self, x: i32) -> i32
}

interface <T> Low {
    fn low(const self, x: T) -> T
}

interface <T> High derives Low<T> {
    fn low(const self, x: i32) -> i32
}

interface <T> Twice derives Low<T>, Low<i32> {
    fn other(const self) -> i32
}

interface <T impl Items> Reads {
    fn read(const self) -> T::Item
}

interface <T> Me {
    fn me(const self, x: T) -> Self
    fn me(const self, x: i32) -> i32
}

interface Plain {
    fn own(const self, x: i32) -> i32
}

interface <T> Own derives Plain {
    fn own(const self, x: T) -> Self
}

extend u8 impl Me<u8>, Own<u8> {
    pub fn me(const self, x: u8) -> u8 {
        return x
    }

    pub fn me(const self, x: i32) -> i32 {
        return x + 3
    }

    pub fn own(const self, x: u8) -> u8 {
        return x
    }

    pub fn own(const self, x: i32) -> i32 {
        return x + 4
    }
}

class All {
    pub fn All(self) { }

    pub fn read(const self) -> i32 {
        return 700
    }

    pub fn box(const self) -> Box<u8> {
        return Box<u8>(9 as u8)
    }

    pub fn <U> same(const self, const u: U) -> U {
        return u
    }

    pub fn pick(const self, x: u8) -> u8 {
        return x
    }

    pub fn pick(const self, x: i32) -> i32 {
        return x + 1
    }

    pub fn low(const self, x: u8) -> u8 {
        return x
    }

    pub fn low(const self, x: i32) -> i32 {
        return x + 2
    }

    pub fn other(const self) -> i32 {
        return 0
    }
}

fn seven() -> i32 {
    return 7
}

fn <A, B> show(const a: A, const b: B) -> string {
    return f"{a} {b}"
}

fn <T, C impl Source<T>> member(const c: C, const b: *Box<T>) {
    println(f"member {show(c.box().get(), seven())}")
}

fn <T, C impl Keep> inferred(const c: C, const b: *Box<T>) {
    println(f"inferred {show(c.same(b->get()), seven())}")
}

fn <T, C impl Pick<T>> picked(const c: C, const b: *Box<T>) {
    println(f"picked {show(c.pick(b->get()), seven())}")
}

fn <T, C impl High<T>> above(const c: C, const b: *Box<T>) {
    println(f"above {show(c.low(b->get()), seven())}")
}

fn <T, C impl Twice<T>> twice(const c: C, const b: *Box<T>) {
    println(f"twice {show(c.low(b->get()), seven())}")
}

fn <T, C impl Reads<Box<T>>> item(const c: C, const b: *Box<T>) {
    println(f"item {show(c.read(), seven())}")
}

fn <T, C impl Me<T>> me(const c: C, const b: *Box<T>) {
    println(f"me {show(c.me(b->get()), seven())}")
}

fn <T, C impl Own<T>> own(const c: C, const b: *Box<T>) {
    println(f"own {show(c.own(b->get()), seven())}")
}

fn main() -> i32 {
    var b = Box<u8>(9 as u8)
    eval if defined!(MEMBER) {
        member(All(), &b)
    }

    eval if defined!(INFERRED) {
        inferred(All(), &b)
    }

    eval if defined!(PICKED) {
        picked(All(), &b)
    }

    eval if defined!(ABOVE) {
        above(All(), &b)
    }

    eval if defined!(TWICE) {
        twice(All(), &b)
    }

    eval if defined!(ITEM) {
        item(All(), &b)
    }

    eval if defined!(ME) {
        me(5 as u8, &b)
    }

    eval if defined!(OWN) {
        own(5 as u8, &b)
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// XFAIL until a value kept for its statement takes the instance's type here
// XFAIL: *
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -DMEMBER -DINFERRED -DPICKED -DABOVE -DTWICE -DITEM -DME -DOWN -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      member 700 7
// CHECK-NEXT: inferred 700 7
// CHECK-NEXT: picked 701 7
// CHECK-NEXT: above 702 7
// CHECK-NEXT: twice 702 7
// CHECK-NEXT: item 700 7
// CHECK-NEXT: me 703 7
// CHECK-NEXT: own 704 7
