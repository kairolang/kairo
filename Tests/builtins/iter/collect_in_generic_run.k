// `collect` on a chain whose source is a record over the calling function's
// own generic parameter: the source's ExactSize comes from an extension
// whose bound the parameter's bound meets, so the sized `collect` is chosen
// over the plain one in the generic body, as it is at a concrete type. The
// sized one sizes the vector once, by `remaining()`; REMAINING counts it.
// A `map` over it is sized through Map's own extension.

import std::iter::*
import std::io

interface Keyed {
    fn make(k: i64) -> Self
    fn key(const self) -> i64
}

class Num impl Keyed {
    var k: i64

    fn Num(self, k: i64) {
        self.k = k
    }

    fn make(k: i64) -> Num = Num(k)
    fn key(const self) -> i64 = self.k
}

var REMAINING: i32 = 0

class <E impl Keyed> Upto {
    var lo: i64
    var hi: i64

    pub fn Upto(self, n: i64) {
        self.lo = 0
        self.hi = n
    }
}

extend <E impl Keyed> Upto<E> impl Iterator {
    type Item = E
    fn next(self) -> E? {
        if self.lo == self.hi {
            return null
        }

        self.lo += 1
        return E::make(self.lo - 1)
    }
}

extend <E impl Keyed> Upto<E> impl ExactSize {
    fn remaining(const self) -> usize {
        REMAINING += 1
        return (self.hi - self.lo) as usize
    }
}

fn <E impl Keyed> collect_sized(n: i64) -> [E] {
    return iter(Upto<E>(n)).collect<[E]>()
}

fn <E impl Keyed> twice(x: E) -> E = E::make(x.key() * 2)

fn <E impl Keyed> collect_mapped(n: i64) -> [E] {
    return iter(Upto<E>(n)).map<E>(twice<E>).collect<[E]>()
}

fn keys(const v: [Num]) -> string {
    var s = ""
    for var i: usize = 0; i < v.size(); i += 1 {
        s.push_string(f"{v[i].key()} ")
    }

    return s
}

fn main() -> i32 {
    var a = collect_sized<Num>(4)
    io::println(f"sized: {keys(a)}remaining {REMAINING}")
    var b = collect_mapped<Num>(3)
    io::println(f"mapped: {keys(b)}remaining {REMAINING}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: sized: 0 1 2 3 remaining 1
// CHECK: mapped: 0 2 4 remaining 2
