// The holes of an f-string are evaluated left to right. A record printed
// by address prints the object its place named when the hole ran, even if
// a later hole repoints the pointer it is reached through. A hole in a
// generic body is evaluated as its instance's concrete hole is: a number
// or a pointer is read, and a `repr()` is called, before a later hole's
// call runs.

import std::io::*

class Rec {
    pub var n: i32 = 0
}

class Named {
    pub var v: i32 = 0

    fn Named(self, v: i32) {
        self.v = v
    }

    @move
    fn Named(self, other: Self) {
        self.v = other.v
    }

    pub fn repr(const self) -> string {
        return f"N{self.v}"
    }
}

var R1         = Rec()
var R2         = Rec()
var GP: *Rec   = &R1
var G: i32     = 1
var NM         = Named(1)
var hits: i32  = 0

fn repoint() -> i32 {
    GP = &R2
    return 0
}

fn next_rec() -> *Rec {
    hits += 1
    return GP
}

fn set_g() -> i32 {
    G = 3
    return 0
}

fn set_nm() -> i32 {
    NM.v = 9
    return 0
}

fn <T> around(p: *T, f: fn() -> i32) -> string {
    return f"{*p}{f()}{*p}"
}

fn <T> around2(pp: **T, f: fn() -> i32) -> string {
    return f"{**pp}{f()}{**pp}"
}

fn <T> one(p: *T) -> string {
    return f"{*p}"
}

fn joined(const a: string, const b: string) -> string {
    var out = a.copy()
    out += "0"
    out += b
    return out
}

fn main() -> i32 {
    var r1 = f"{R1}"
    var r2 = f"{R2}"
    var t1 = one(&R1)
    var t2 = one(&R2)

    GP = &R1
    println(f"place {f"{*GP}{repoint()}{*GP}" == joined(r1, r2)}")

    GP = &R1
    println(f"call place {f"{*next_rec()}{repoint()}{*next_rec()}" == joined(r1, r2)} {hits}")

    println(around(&G, set_g))
    println(around(&NM, set_nm))

    // A pointer instance: the pointer is read before it is repointed.
    var **pp = &GP
    GP       = &R1
    var q1   = one(pp)
    GP       = &R2
    var q2   = one(pp)
    GP       = &R1
    println(f"generic pointer {around(pp, repoint) == joined(q1, q2)}")

    // A record instance printed by address: the place, bound in order.
    GP = &R1
    println(f"generic place {around2(pp, repoint) == joined(t1, t2)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      place true
// CHECK-NEXT: call place true 2
// CHECK-NEXT: 103
// CHECK-NEXT: N10N9
// CHECK-NEXT: generic pointer true
// CHECK-NEXT: generic place true
