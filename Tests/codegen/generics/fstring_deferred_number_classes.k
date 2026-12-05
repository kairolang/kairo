// A generic body's f-string hole prints what the same value prints in a
// concrete hole for every number type: f256, f512, f8e4m3 and f8e5m2 through
// their own put (never the record address form), byte as its two hex
// digits (never the enum discriminant), and the wide integers. Each line
// prints the concrete hole, then the generic one.
//
// A held hole of one of those types is a copy taken at its turn, as a
// concrete hole's value is: a later hole that writes the variable does not
// change what the earlier one prints. A user record that declares a
// `fmt_put_` of the same shape is still a record: its `repr()` prints.

import std::io::println

fn <T> one(x: T) -> string { return f"{x}" }

fn <T> set(p: *T, v: T) -> i32 {
    *p = v
    return 0
}

fn <T> held(p: *T, v: T) -> string { return f"{*p} {set(p, v)}" }

class Fake {
    pub var v: i32 = 0

    fn Fake(self, v: i32) {
        self.v = v
    }

    pub fn fmt_put_(const self, b: *i32, spec: u64) {}

    pub fn repr(const self) -> string = "Fake"
}

fn main() -> i32 {
    var a: f256   = 2.5
    var b: f512   = -0.75
    var c: f8e4m3 = 1.5
    var d: f8e5m2 = 3.0
    var e: byte   = 7 as byte
    var f: i128   = -5
    var g: u128   = 9
    var h: i256   = -11
    var k: u512   = 13
    println(f"f256 {a}|{one(a)}")
    println(f"f512 {b}|{one(b)}")
    println(f"f8e4m3 {c}|{one(c)}")
    println(f"f8e5m2 {d}|{one(d)}")
    println(f"byte {e}|{one(e)}")
    println(f"i128 {f}|{one(f)}")
    println(f"u128 {g}|{one(g)}")
    println(f"i256 {h}|{one(h)}")
    println(f"u512 {k}|{one(k)}")

    var a2: f256   = 2.5
    var c2: f8e4m3 = 1.5
    println(f"hold f256 {a} {set(&a, 4.0 as f256)}|{held(&a2, 4.0 as f256)}")
    println(f"hold f8e4m3 {c} {set(&c, 2.0 as f8e4m3)}|{held(&c2, 2.0 as f8e4m3)}")

    var u = Fake(1)
    println(f"user {u}|{one(u)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      f256 2.5|2.5
// CHECK-NEXT: f512 -0.75|-0.75
// CHECK-NEXT: f8e4m3 1.5|1.5
// CHECK-NEXT: f8e5m2 3|3
// CHECK-NEXT: byte 07|07
// CHECK-NEXT: i128 -5|-5
// CHECK-NEXT: u128 9|9
// CHECK-NEXT: i256 -11|-11
// CHECK-NEXT: u512 13|13
// CHECK-NEXT: hold f256 2.5 0|2.5 0
// CHECK-NEXT: hold f8e4m3 1.5 0|1.5 0
// CHECK-NEXT: user Fake|Fake
