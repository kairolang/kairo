// The same three modules through a member template: `Holder<T>::sort_key<K>`
// needs the conformance at the receiver's T and its own K, so the witness is
// found per receiver. Here: a receiver over a type of this file, one bound in a
// generic body, and one whose member is a base's. No free function reaches the
// conformance, which would bring the witness by itself. other.k calls the
// member with the same K on its own receiver and cannot name Item.

import order::Holder
import other
import std::io

struct Item {
    var v: i64
}

fn value(a: *const Item) -> i64 {
    return a->v
}

fn neg(a: *const i32) -> i32 {
    return -*a
}

fn tail(a: *const u8) -> u8 {
    return 255 - *a
}

class Down derives Holder<u8> {
    pub fn Down(self, s: [u8;]) {
        Holder<u8>::Holder(self, s)
    }
}

fn <T, K impl Ord> through(v: [T;], key: fn(*const T) -> K) {
    var h = Holder<T>(v)
    h.sort_key(key)
}

fn main() {
    var a: [Item]  = [Item { v: 3 }, Item { v: 1 }, Item { v: 2 }]
    var s: [Item;] = a
    var h          = Holder<Item>(s)
    h.sort_key(value)
    io::println(f"own {a[0].v} {a[1].v} {a[2].v}")

    var b: [i32]  = [1, 3, 2]
    var t: [i32;] = b
    through(t, neg)
    io::println(f"generic {b[0]} {b[1]} {b[2]}")

    var c: [u8]  = [1, 3, 2]
    var u: [u8;] = c
    var d        = Down(u)
    d.sort_key(tail)
    io::println(f"base {c[0]} {c[1]} {c[2]}")

    io::println(f"other {other::smallest()}")
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe -fsema-agreement --interface-pch=off --cache-dir %t.d/off
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe -fsema-agreement --interface-pch=on --cache-dir %t.d/on
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: own 1 2 3
// CHECK: generic 3 2 1
// CHECK: base 3 2 1
// CHECK: other 4
