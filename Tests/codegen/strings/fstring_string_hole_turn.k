// The holes of an f-string are evaluated left to right, and a string hole
// is read at its turn: a later hole whose call replaces or appends to the
// string does not change what the earlier hole printed. The string is read
// where it is, by reference, never copied.

import std::io::*

class Named {
    pub var name: string = "n1"
}

var S:    string  = "a"
var T:    string  = "x"
var U:    string  = "u"
var O             = Named()
var P:    *string = &S
var hits: i32     = 0

fn set_s() -> i32 {
    S = "bb"
    return 0
}

fn grow_s() -> i32 {
    S += "cc"
    return 0
}

fn rename() -> i32 {
    O.name = "n22"
    return 0
}

fn repoint() -> i32 {
    P = &T
    return 0
}

fn next_p() -> *string {
    hits += 1
    return P
}

fn set_u() -> i32 {
    U = "uuuu"
    return 0
}

fn twice(const s: string, f: fn() -> i32) -> string {
    return f"{s}{f()}{s}"
}

fn <V> around(p: *V, f: fn() -> i32) -> string {
    return f"{*p}{f()}{*p}"
}

fn main() -> i32 {
    S = "a"
    println(f"replace {S}{set_s()}{S}")

    S = "a"
    println(f"append {S}{grow_s()}{S}")

    S = "a"
    println(f"spec [{S:>3}]{set_s()}[{S:?}]")

    println(f"field {O.name}{rename()}{O.name}")

    S = "a"
    println(f"const param {twice(S, set_s)}")

    S = "a"
    P = &S
    println(f"pointer {*P}{set_s()}{*P}")

    S = "a"
    P = &S
    println(f"repoint {*P}{repoint()}{*P}")

    S = "a"
    P = &S
    println(f"call place {*next_p()}{repoint()}{*next_p()} {hits}")

    // A string bound after one put at its turn: the buffer grows for it.
    S = "a"
    var big = "0123456789012345678901234567890123456789012345678901234567890123456789"
    big += big.copy()
    var out = f"{S}{set_s()}{big}{U}{set_u()}{U}"
    println(
        f"grow {out.size()} {out.data()[0] as char}{out.data()[1] as char} {U}",
    )

    S = "a"
    println(f"generic {around(&S, set_s)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      replace a0bb
// CHECK-NEXT: append a0acc
// CHECK-NEXT: spec [  a]0["bb"]
// CHECK-NEXT: field n10n22
// CHECK-NEXT: const param a0bb
// CHECK-NEXT: pointer a0bb
// CHECK-NEXT: repoint a0x
// CHECK-NEXT: call place a0x 2
// CHECK-NEXT: grow 148 a0 uuuu
// CHECK-NEXT: generic a0bb
